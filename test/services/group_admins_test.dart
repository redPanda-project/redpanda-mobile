/// Several admins at service level: each device is a database, the services of
/// the app and a client which runs the real group ledger. Boxes and
/// handshakes travel through [_World], which can hold them back.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/repositories/message_repository.dart';
import 'package:redpanda/repositories/outbound_handle_repository.dart';
import 'package:redpanda/services/group_service.dart';
import 'package:redpanda/services/message_sync_service.dart';
import 'package:redpanda/services/outbox_service.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';
// The real ledger stands in for the network client.
// ignore: implementation_imports
import 'package:redpanda_light_client/src/crypto/group_ledger.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/test_database.dart';

GroupBudgets _budgets() => (plain: 100000, acked: 100000);

int _now() => DateTime.now().millisecondsSinceEpoch;

class _World {
  final Map<String, _Device> devices = {};

  /// While set, no box arrives anywhere.
  bool held = false;

  Future<_Device> device(String name) async {
    final device = _Device(this, name);
    devices[name] = device;
    for (final other in devices.values) {
      if (other == device) continue;
      await device.knows(other);
      await other.knows(device);
    }
    return device;
  }

  /// Retry passes and pauses until [done].
  Future<void> until(Future<bool> Function() done) async {
    final watch = Stopwatch()..start();
    while (!await done()) {
      if (watch.elapsed > const Duration(seconds: 10)) fail('not reached');
      for (final d in devices.values) {
        await d.service.retryPendingRotations();
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  Future<void> dispose() async {
    for (final d in devices.values) {
      await d.service.stop();
      await d.sync.stop();
      await d.client.disconnect();
      await d.db.close();
    }
  }
}

/// The conversation id of the 1:1 chat between two devices.
String _chat(String a, String b) => ([a, b]..sort()).join('-');

class _Device {
  final _World world;
  final String name;
  final AppDatabase db = createTestDatabase();
  late final _LedgerClient client = _LedgerClient(world, this);
  late final GroupRepository groups = GroupRepository(db);
  late final MessageRepository messages = MessageRepository(db);
  late final OutboxService outbox = OutboxService(messages, client, groups);
  late final MessageSyncService sync;
  late final GroupService service;

  _Device(this.world, this.name) {
    var mailbox = 0;
    client.ohRegistrationFactory = (channelId) async => OHRegistration(
      ohId: List.filled(20, name.codeUnitAt(0) + mailbox++),
      keypair: await OHKeypair.generate(),
      expiresAtMs: _now() + const Duration(days: 7).inMilliseconds,
      channelId: channelId,
      serverEndpoint: 'localhost:59558',
    );
    final handles = OutboundHandleRepository(db);
    sync = MessageSyncService(client, messages, handles, db, groups, outbox)
      ..start();
    service = GroupService(client, groups, handles)..start();
  }

  Future<void> knows(_Device other) => db
      .into(db.channels)
      .insert(
        ChannelsCompanion.insert(
          conversationId: _chat(name, other.name),
          label: other.name,
          encryptionKey: '01' * 32,
          authPublicKey: '02' * 32,
        ),
      );

  Future<GroupChannelRow?> group(String id) => groups.getGroup(id);

  Future<String> me(String id) async => (await group(id))!.myMemberId;

  /// Member ids in the stored list.
  Future<Set<String>> list(String id) async => {
    for (final m in await groups.getMembers(id)) m.memberId,
  };

  Future<List<Message>> lines(String id) async => [
    for (final m in await db.select(db.messages).get())
      if (m.conversationId == id && m.type == MessageType.groupChange) m,
  ];

  Future<List<String>> texts(String id) async {
    final row = (await group(id))!;
    final names = GroupNames(
      myMemberId: row.myMemberId,
      inviterId: row.inviterId,
      inviterLabel: row.inviterChannel?.split('-').firstWhere((n) => n != name),
    );
    return [for (final m in await lines(id)) groupLineText(m.content, names)];
  }
}

class _LedgerClient extends FakeRedPandaClient {
  final _World world;
  final _Device device;
  final Map<String, GroupLedger> ledgers = {};

  _LedgerClient(this.world, this.device);

  void _emit(GroupLedger l) {
    l.revision += 1;
    stateController.add(
      GroupStateUpdate(
        groupId: l.groupId,
        label: l.label,
        keyEpoch: l.session.epoch,
        members: l.members,
        cryptoStateJson: l.toJson(),
        pendingItems: const [],
        pendingRotations: l.pendingRotations,
        isAdmin: l.isAdmin,
        isOut: l.isOut,
        hasQueued: l.intents.queued.isNotEmpty,
        lines: l.changes(),
        lostIds: l.lostIds(),
        leftDone: l.leftDone,
        behind: l.behind,
        revision: l.revision,
      ),
    );
  }

  @override
  void registerGroup(GroupRegistration registration) {
    ledgers.putIfAbsent(
      registration.groupId,
      () => GroupLedger.open(registration, nowMs: _now()),
    );
  }

  @override
  void unregisterGroup(String groupId) => ledgers.remove(groupId);

  @override
  Future<void> rotateGroupKey(
    String groupId, {
    required List<GroupMemberInfo> members,
    String? label,
  }) async {
    final ledger = ledgers[groupId]!;
    await ledger.change(members, label!, budgets: _budgets, nowMs: _now());
    _emit(ledger);
  }

  @override
  Future<GroupChangeResult> changeGroup(
    String groupId,
    GroupIntent intent,
  ) async {
    final ledger = ledgers[groupId]!;
    if (!ledger.isAdmin) return GroupChangeResult.notAdmin;
    ledger.request(intent);
    final results = await ledger.workIntents(budgets: _budgets, nowMs: _now());
    _emit(ledger);
    return switch (results.where((r) => r.$1 == intent).firstOrNull?.$2) {
      GroupIntentOutcome.made => GroupChangeResult.done,
      GroupIntentOutcome.nothingToDo => GroupChangeResult.nothingToDo,
      GroupIntentOutcome.lastAdmin => GroupChangeResult.lastAdmin,
      GroupIntentOutcome.tooLarge => GroupChangeResult.tooLarge,
      null => GroupChangeResult.queued,
    };
  }

  @override
  Future<void> retryPendingRotations(
    String groupId, {
    int? storedEpoch,
    int? storedRevision,
  }) async {
    final ledger = ledgers[groupId];
    if (ledger == null) return;
    final queued = ledger.intents.queued.length;
    await ledger.workIntents(budgets: _budgets, nowMs: _now());
    if (queued != ledger.intents.queued.length) return _emit(ledger);
    await _deliver(
      ledger,
      ledger.sendable(storedEpoch: storedEpoch, storedRevision: storedRevision),
    );
  }

  Future<void> _deliver(GroupLedger ledger, List<GroupBox> boxes) async {
    if (world.held) return;
    var confirmed = false;
    for (final box in boxes) {
      for (final other in world.devices.values) {
        final target = other.client.ledgers[ledger.groupId];
        if (target?.myMemberIdHex != box.memberIdHex) continue;
        final receipt = await target!.receive(box.box, nowMs: _now());
        if (receipt == GroupReceipt.applied) other.client._emit(target);
        confirmed |= ledger.confirmed(box.recordId, box.memberIdHex);
      }
    }
    if (ledger.fetched() || confirmed) {
      ledger.fetched();
      _emit(ledger);
    }
  }

  @override
  Future<void> sendGroupHandshake(String channelId, List<int> bytes) async {
    final to = channelId.split('-').firstWhere((n) => n != device.name);
    final h = GroupHandshake.decode(bytes);
    world.devices[to]!.client.stateController.add(
      h.isProposal
          ? GroupHandshakeEvent(
              channelId: channelId,
              isProposal: true,
              groupIdHex: h.proposalGroupIdHex!,
              groupName: h.proposalGroupName,
              adminMemberIdHex: h.proposalAdminMemberIdHex,
            )
          : GroupHandshakeEvent(
              channelId: channelId,
              isProposal: false,
              groupIdHex: h.acceptGroupIdHex!,
              memberIdHex: h.acceptMemberIdHex,
              x25519PubHex: h.acceptX25519PubHex,
              ohId: h.acceptOhId,
              ohEndpoint: h.acceptOhEndpoint,
            ),
    );
  }

  /// A rename by message, which only groups with one admin use.
  @override
  Future<void> sendGroupInfoUpdate(String groupId, String label) async {
    final from = ledgers[groupId]!.myMemberIdHex;
    for (final other in world.devices.values) {
      final ledger = other.client.ledgers[groupId];
      if (ledger != null && ledger.applyRename(from, label)) {
        other.client._emit(ledger);
      }
    }
  }
}

void main() {
  late _World world;
  late _Device alice, bob, carol;
  late String id;

  Future<void> join(_Device who, _Device inviter) async {
    await inviter.service.sendInvite(id, _chat(inviter.name, who.name));
    await world.until(() async => await who.groups.getInvite(id) != null);
    await who.service.acceptInvite(id);
    final me = await who.me(id);
    await world.until(
      () async =>
          (await who.group(id))!.keyEpoch > 0 &&
          (await inviter.list(id)).contains(me),
    );
  }

  /// Alice's group with bob and carol.
  setUp(() async {
    world = _World();
    alice = await world.device('alice');
    bob = await world.device('bob');
    carol = await world.device('carol');
    id = await alice.service.createGroup('Runde', const []);
    await world.until(() async => (await alice.group(id))!.keyEpoch > 0);
    await join(bob, alice);
    await join(carol, alice);
    final all = await alice.list(id);
    await world.until(() async => (await bob.list(id)).length == all.length);
  });

  tearDown(() => world.dispose());

  Future<void> makeBobAdmin() async {
    await alice.service.setAdmin(id, await bob.me(id), true);
    await world.until(
      () async =>
          (await bob.group(id))!.isAdmin &&
          (await carol.group(id))!.keyEpoch == (await bob.group(id))!.keyEpoch,
    );
  }

  Future<bool> agree(_Device a, _Device b) async {
    final one = (await a.group(id))!, two = (await b.group(id))!;
    final ids = await a.list(id);
    return one.keyEpoch == two.keyEpoch &&
        one.label == two.label &&
        ids.length == (await b.list(id)).length &&
        ids.containsAll(await b.list(id));
  }

  test('two admins change at once: everybody ends up with both changes and '
      'the same lines', () async {
    await makeBobAdmin();
    final carolId = await carol.me(id);
    world.held = true;
    await alice.service.renameGroup(id, 'Neu');
    await bob.service.removeMember(id, carolId);
    world.held = false;

    await world.until(
      () async =>
          await agree(alice, bob) &&
          (await alice.group(id))!.label == 'Neu' &&
          !(await alice.list(id)).contains(carolId),
    );
    Future<Set<String?>> ids(_Device d) async => {
      for (final line in await d.lines(id)) line.messageId,
    };
    // Bob joined before carol, so he has all of alice's lines but his own
    // joining; the lines of a change that lost are gone on both.
    await world.until(
      () async => (await ids(alice)).containsAll(await ids(bob)),
    );
    expect(await bob.texts(id), contains('alice made you an admin'));
    expect(await alice.texts(id), contains('You made bob an admin'));
    expect(
      (await alice.texts(id)).where((t) => t.contains('removed carol')),
      hasLength(1),
    );
    expect((await carol.group(id))!.isOut, isTrue);
  });

  test('two admins remove each other: one of them stays, the same one for '
      'everybody', () async {
    await makeBobAdmin();
    final aliceId = await alice.me(id), bobId = await bob.me(id);
    world.held = true;
    await alice.service.removeMember(id, bobId);
    await bob.service.removeMember(id, aliceId);
    world.held = false;

    Future<bool> out(_Device d) async => (await d.group(id))!.isOut;
    await world.until(
      () async =>
          (await out(alice)) != (await out(bob)) &&
          (await carol.list(id)).length == 2,
    );
    final winner = await out(alice) ? bob : alice;
    final loser = winner == alice ? bob : alice;
    expect(await agree(winner, carol), isTrue);
    expect(await carol.list(id), isNot(contains(await loser.me(id))));
    expect((await loser.group(id))!.isAdmin, isFalse);

    // Out of the group nothing is sent.
    await loser.outbox.enqueue(conversationId: id, content: 'still there?');
    await world.until(
      () async => (await loser.messages.getPendingMessages()).isEmpty,
    );
    expect(loser.client.sentGroupMessages, isEmpty);

    // Invited again, it joins with a new identity and keeps the chat.
    final before = await loser.me(id);
    final history = (await loser.lines(id)).length;
    await join(loser, winner);
    expect(await loser.me(id), isNot(before));
    expect((await loser.group(id))!.isOut, isFalse);
    expect((await loser.lines(id)).length, greaterThanOrEqualTo(history));
  });

  test('the last admin cannot leave; with a second one the group goes once '
      'the others have the change', () async {
    final aliceId = await alice.me(id);
    expect(await alice.service.leaveGroup(id), GroupChangeResult.lastAdmin);
    expect(await alice.group(id), isNotNull);

    await makeBobAdmin();
    world.held = true; // offline
    expect(await alice.service.leaveGroup(id), GroupChangeResult.done);
    await world.until(() async => (await alice.group(id))!.isOut);
    // Asked again while under way: nothing is deleted.
    expect(await alice.service.leaveGroup(id), GroupChangeResult.queued);
    expect(await alice.group(id), isNotNull);
    world.held = false;

    await world.until(() async => await alice.group(id) == null);
    await world.until(() async => !(await carol.list(id)).contains(aliceId));
    expect((await bob.group(id))!.isAdmin, isTrue);
    expect(await carol.texts(id), contains('alice left the group'));
  });

  test(
    'a second admin is suggested once, to the only admin of three',
    () async {
      expect(await alice.groups.suggestSecondAdmin(id), isTrue);
      expect(await bob.groups.suggestSecondAdmin(id), isFalse);
      await alice.groups.noteSecondAdminSuggested(id);
      expect(await alice.groups.suggestSecondAdmin(id), isFalse);
    },
  );

  test('a rename by message is a line which stays after a restart', () async {
    await alice.service.renameGroup(id, 'Neu');
    await world.until(() async => (await bob.group(id))!.label == 'Neu');
    const line = 'alice renamed the group to "Neu"';
    await world.until(() async => (await bob.texts(id)).contains(line));
    final rows = (await bob.lines(id)).length;

    bob.client.ledgers.clear();
    await bob.service.restorePersistedGroups();
    bob.client._emit(bob.client.ledgers[id]!);
    await pumpEventQueue();

    expect(await bob.lines(id), hasLength(rows));
    // No line is a message to send, to wait for or to count.
    expect(await bob.messages.getPendingMessages(), isEmpty);
    expect(await bob.messages.requeueStuckSent(), 0);
  });
}
