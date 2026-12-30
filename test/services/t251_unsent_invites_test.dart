/// T251: group invites that have not gone out are kept in the database.
library;

import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:hex/hex.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/repositories/outbound_handle_repository.dart';
import 'package:redpanda/services/group_service.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/test_database.dart';

/// Invites to the channels in [failing] fail, the ones in [held] wait for
/// their completer. With [rotationHangs] a key rotation never returns, with
/// [rotationHeld] it waits for that.
class _Client extends FakeRedPandaClient {
  final Map<String, Object> failing = {};
  final Map<String, Completer<void>> held = {};
  bool rotationHangs = false;
  Completer<void>? rotationHeld;

  @override
  Future<void> sendGroupHandshake(String channelId, List<int> handshake) async {
    await held[channelId]?.future;
    final error = failing[channelId];
    if (error != null) throw error;
    await super.sendGroupHandshake(channelId, handshake);
  }

  @override
  Future<void> rotateGroupKey(
    String groupId, {
    required List<GroupMemberInfo> members,
    String? label,
  }) async {
    if (rotationHangs) await Completer<void>().future;
    await rotationHeld?.future;
    await super.rotateGroupKey(groupId, members: members, label: label);
  }
}

void main() {
  late AppDatabase db;
  late GroupRepository groups;
  late _Client client;
  late GroupService service;
  final services = <GroupService>[];

  _Client newClient() {
    final client = _Client()
      ..ohRegistrationFactory = (channelId) async => OHRegistration(
        ohId: List.filled(20, 7),
        keypair: await OHKeypair.generate(),
        expiresAtMs: DateTime.now()
            .add(const Duration(days: 7))
            .millisecondsSinceEpoch,
        channelId: channelId,
        serverEndpoint: 'localhost:59558',
      );
    addTearDown(client.disconnect);
    return client;
  }

  GroupService newService(_Client client, {Duration? retryInterval}) {
    final service = GroupService(
      client,
      groups,
      OutboundHandleRepository(db),
      retryInterval: retryInterval ?? GroupService.rotationRetryInterval,
    );
    services.add(service);
    return service;
  }

  /// The 1:1 chat 'chan-1', over which proposals arrive.
  Future<void> insertProposalChannel() => db
      .into(db.channels)
      .insert(
        ChannelsCompanion.insert(
          conversationId: 'chan-1',
          label: 'Ben',
          encryptionKey: '01' * 32,
          authPublicKey: '02' * 32,
        ),
      );

  setUp(() async {
    db = createTestDatabase();
    groups = GroupRepository(db);
    client = newClient();
    service = newService(client);
    await insertProposalChannel();
  });

  tearDown(() async {
    for (final service in services) {
      await service.stop();
    }
    services.clear();
    await db.close();
  });

  Future<Channel> contact(int index) async {
    final channel = Channel(
      label: 'Contact $index',
      channelSecret: List.filled(32, index),
      encryptionKey: List.filled(32, 1),
      authPublicKey: List.filled(32, index),
    );
    await db
        .into(db.channels)
        .insert(
          ChannelsCompanion.insert(
            conversationId: channel.id,
            label: channel.label,
            encryptionKey: HEX.encode(channel.encryptionKey),
            authPublicKey: HEX.encode(channel.authPublicKey),
          ),
        );
    return channel;
  }

  Future<List<(String, String)>> stored() async => [
    for (final row
        in await db
            .customSelect('SELECT * FROM unsent_invites ORDER BY rowid')
            .get())
      (row.read<String>('group_id'), row.read<String>('conversation_id')),
  ];

  Future<List<String>> retryAfterRestart() async {
    final restarted = newClient();
    final again = newService(restarted);
    await again.restorePersistedGroups();
    await again.retryUnsentInvites();
    await again.retryUnsentInvites();
    return [for (final sent in restarted.sentHandshakes) sent.channelId];
  }

  test('an unsent invite is sent after a restart, once', () async {
    final bob = await contact(1);
    client.failing[bob.id] = StateError('no route');
    final groupId = await service.createGroup('Runde', [bob]);

    expect(await retryAfterRestart(), [bob.id]);
    expect(await stored(), isEmpty);
    expect((await groups.getGroup(groupId))!.isAdmin, isTrue);
  });

  test('a retry during a slow one sends nothing twice', () async {
    final bob = await contact(1);
    client.failing[bob.id] = StateError('no route');
    await service.createGroup('Runde', [bob]);
    client.failing.clear();
    final gate = client.held[bob.id] = Completer<void>();

    final first = service.retryUnsentInvites();
    await pumpEventQueue(times: 200);
    final second = service.retryUnsentInvites();
    await pumpEventQueue(times: 200);
    gate.complete();
    await Future.wait([first, second]);

    expect(client.sentHandshakes, hasLength(1));
    expect(await stored(), isEmpty);
  });

  test('a pass that failed does not hold back the next one', () async {
    final bob = await contact(1);
    client.failing[bob.id] = StateError('no route');
    await service.createGroup('Runde', [bob]);
    client.failing.clear();
    await db.customStatement('ALTER TABLE unsent_invites RENAME TO away');
    await expectLater(service.retryUnsentInvites(), throwsA(anything));
    await db.customStatement('ALTER TABLE away RENAME TO unsent_invites');

    await service.retryUnsentInvites();

    expect(client.sentHandshakes, hasLength(1));
  });

  test('a sent invite leaves nothing to send', () async {
    final bob = await contact(1);
    await service.createGroup('Runde', [bob]);

    expect(client.sentHandshakes, hasLength(1));
    expect(await stored(), isEmpty);
    expect(await retryAfterRestart(), isEmpty);
  });

  test('invites of a creation the app did not live through are sent', () async {
    final bob = await contact(1);
    final carol = await contact(2);
    client.rotationHangs = true;
    unawaited(service.createGroup('Runde', [bob, carol]));
    await pumpEventQueue(times: 200);
    expect(await groups.getAllGroups(), hasLength(1));
    expect(client.sentHandshakes, isEmpty);

    expect(await retryAfterRestart(), [bob.id, carol.id]);
  });

  for (final deletes in [true, false]) {
    test('a creation that fails sends no invite later'
        '${deletes ? '' : ', even if the rows stay'}', () async {
      final bob = await contact(1);
      if (!deletes) {
        await db.customStatement(
          'CREATE TRIGGER stop BEFORE DELETE ON unsent_invites '
          "BEGIN SELECT RAISE(ABORT, 'stop'); END",
        );
      }
      final error = TimeoutException('rotation');
      client.rotateError = error;

      await expectLater(
        service.createGroup('Runde', [bob]),
        throwsA(same(error)),
      );
      await service.retryUnsentInvites();

      expect(client.sentHandshakes, isEmpty);
      expect(await stored(), hasLength(deletes ? 0 : 1));
      expect(await groups.getAllGroups(), hasLength(1));
    });
  }

  test('no invite goes out before the first rotation is through', () async {
    final bob = await contact(1);
    final gate = client.rotationHeld = Completer<void>();

    final created = service.createGroup('Runde', [bob]);
    await pumpEventQueue(times: 200);
    expect(await stored(), hasLength(1));
    await service.retryUnsentInvites();
    expect(client.sentHandshakes, isEmpty);
    gate.complete();
    await created;

    expect(client.sentHandshakes, hasLength(1));
    expect(await stored(), isEmpty);
  });

  test('leaving drops the invites of that group only', () async {
    final bob = await contact(1);
    client.failing[bob.id] = StateError('no route');
    final left = await service.createGroup('Eins', [bob]);
    final kept = await service.createGroup('Zwei', [bob]);

    await service.leaveGroup(left);

    expect(await stored(), [(kept, bob.id)]);
  });

  test('the invites go even where the messages stay', () async {
    final bob = await contact(1);
    client.failing[bob.id] = StateError('no route');
    final groupId = await service.createGroup('Runde', [bob]);

    await groups.deleteGroup(groupId, keepMessages: true);

    expect(await stored(), isEmpty);
  });

  for (final fails in [true, false]) {
    test('a group left while its invite is being sent stays without one '
        '(send ${fails ? 'fails' : 'succeeds'})', () async {
      final bob = await contact(1);
      client.failing[bob.id] = StateError('no route');
      final groupId = await service.createGroup('Runde', [bob]);
      if (!fails) client.failing.clear();
      final gate = client.held[bob.id] = Completer<void>();

      final retry = service.retryUnsentInvites();
      await pumpEventQueue();
      await service.leaveGroup(groupId);
      expect(await stored(), isEmpty);
      gate.complete();
      await retry;

      expect(await stored(), isEmpty);
    });
  }

  test('an invite over a channel that is gone is dropped', () async {
    final bob = await contact(1);
    client.failing[bob.id] = StateError('no route');
    await service.createGroup('Runde', [bob]);
    await (db.delete(
      db.channels,
    )..where((t) => t.conversationId.equals(bob.id))).go();
    client.failing.clear();

    await service.retryUnsentInvites();

    expect(client.sentHandshakes, isEmpty);
    expect(await stored(), isEmpty);
  });

  test('a sent invite whose row cannot be deleted is not sent again', () async {
    final bob = await contact(1);
    final carol = await contact(2);
    client.failing[bob.id] = StateError('no route');
    await db.customStatement(
      'CREATE TRIGGER stop BEFORE DELETE ON unsent_invites '
      "BEGIN SELECT RAISE(ABORT, 'stop'); END",
    );

    final groupId = await service.createGroup('Runde', [carol, bob]);
    client.failing.clear();
    await service.retryUnsentInvites();
    await service.retryUnsentInvites();

    expect(
      [for (final sent in client.sentHandshakes) sent.channelId],
      [carol.id, bob.id],
    );
    expect(await stored(), [(groupId, carol.id), (groupId, bob.id)]);

    await db.customStatement('DROP TRIGGER stop');
    await service.retryUnsentInvites();

    expect(client.sentHandshakes, hasLength(2));
    expect(await stored(), isEmpty);
  });

  test('an invite to a group that is gone is dropped', () async {
    final bob = await contact(1);
    await db.customStatement(
      "INSERT INTO unsent_invites VALUES ('${'d' * 64}', '${bob.id}')",
    );

    await service.retryUnsentInvites();

    expect(client.sentHandshakes, isEmpty);
    expect(await stored(), isEmpty);
  });

  test('an invite that can never be sent is dropped', () async {
    final bob = await contact(1);
    final carol = await contact(2);
    client.failing[bob.id] = DepositException(DepositStatus.badRequest);
    client.failing[carol.id] = StateError('no route');
    final groupId = await service.createGroup('Runde', [bob, carol]);
    expect(await stored(), [(groupId, carol.id)]);

    client.failing[carol.id] = DepositException(DepositStatus.badRequest);
    await service.retryUnsentInvites();

    expect(await stored(), isEmpty);
  });

  test('an invite that keeps failing does not hold back the others', () async {
    final bob = await contact(1);
    final carol = await contact(2);
    client.failing[bob.id] = StateError('no route');
    client.failing[carol.id] = StateError('no route');
    final groupId = await service.createGroup('Runde', [bob, carol]);
    client.failing.remove(carol.id);

    await service.retryUnsentInvites();

    expect(client.sentHandshakes.single.channelId, carol.id);
    expect(await stored(), [(groupId, bob.id)]);
  });

  test('the running timer retries rotations while an invite hangs', () async {
    final bob = await contact(1);
    client.failing[bob.id] = StateError('no route');
    final groupId = await service.createGroup('Runde', [bob]);
    await (db.update(
      db.groupChannels,
    )).write(const GroupChannelsCompanion(pendingRotations: Value('{"a":""}')));
    client.held[bob.id] = Completer<void>();

    newService(client, retryInterval: const Duration(milliseconds: 20)).start();
    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(client.retriedRotations, contains(groupId));
  });

  test('a proposal that arrives again leaves one invite, and none once '
      'joined', () async {
    service.start();
    final proposal = GroupHandshakeEvent(
      channelId: 'chan-1',
      isProposal: true,
      groupIdHex: 'c' * 64,
      groupName: 'Runde',
      adminMemberIdHex: 'b' * 64,
    );
    client.stateController
      ..add(proposal)
      ..add(proposal);
    await pumpEventQueue(times: 50);
    expect(await db.select(db.groupInvites).get(), hasLength(1));

    await service.acceptInvite('c' * 64);
    client.stateController.add(proposal);
    await pumpEventQueue(times: 50);
    expect(await db.select(db.groupInvites).get(), isEmpty);
  });
}
