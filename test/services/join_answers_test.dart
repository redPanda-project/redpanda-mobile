import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/repositories/message_repository.dart';
import 'package:redpanda/repositories/outbound_handle_repository.dart';
import 'package:redpanda/services/group_service.dart';
import 'package:redpanda/services/message_sync_service.dart';
import 'package:redpanda/services/outbox_service.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/test_database.dart';

/// [changeGroup] can wait and fail.
class _Client extends FakeRedPandaClient {
  Object? changeError;
  Completer<void>? gate;

  @override
  Future<GroupChangeResult> changeGroup(
    String groupId,
    GroupIntent intent,
  ) async {
    final result = await super.changeGroup(groupId, intent);
    await gate?.future;
    if (changeError != null) throw changeError!;
    return result;
  }

  List<String> get added => [
    for (final i in intents) (i.intent as AddMemberIntent).member.memberIdHex,
  ];
}

void main() {
  late AppDatabase db;
  late GroupRepository groups;
  late _Client client;
  late MessageSyncService sync;
  late GroupService service;
  late String groupId;
  var batches = 0;

  final ann = 'a1' * 32;
  final ben = 'b2' * 32;

  /// The services of one run of the app.
  void startApp() {
    client = _Client()
      ..ohRegistrationFactory = (channelId) async => OHRegistration(
        ohId: List.filled(20, 7),
        keypair: await OHKeypair.generate(),
        expiresAtMs: DateTime.now()
            .add(const Duration(days: 7))
            .millisecondsSinceEpoch,
        channelId: channelId,
        serverEndpoint: 'localhost:59558',
      );
    final handles = OutboundHandleRepository(db);
    final messages = MessageRepository(db);
    final s = service = GroupService(client, groups, handles)..start();
    sync = MessageSyncService(
      client,
      messages,
      handles,
      db,
      groups,
      OutboxService(messages, client, groups),
      onJoinAnswer: s.onJoinAnswer,
    )..start();
  }

  Future<void> endApp() async {
    await service.stop();
    await sync.dispose();
    await client.disconnect();
  }

  setUp(() async {
    db = createTestDatabase();
    groups = GroupRepository(db);
    startApp();
    await db
        .into(db.channels)
        .insert(
          ChannelsCompanion.insert(
            conversationId: 'chat',
            label: 'Carol',
            encryptionKey: '00' * 32,
            authPublicKey: '01' * 32,
          ),
        );
    groupId = await service.createGroup('Runde', const []);
  });

  tearDown(() async {
    await endApp();
    await db.close();
  });

  GroupHandshakeEvent answer(String memberId, {String from = 'chat'}) =>
      GroupHandshakeEvent(
        channelId: from,
        isProposal: false,
        groupIdHex: groupId,
        memberIdHex: memberId,
        x25519PubHex: 'd' * 64,
        ohId: List.filled(20, 9),
        ohEndpoint: 'localhost:59560',
      );

  GroupMemberInfo member(String id) => GroupMemberInfo(
    memberIdHex: id,
    displayName: 'x',
    ohId: List.filled(20, 9),
    ohEndpoint: 'localhost:59560',
    x25519PubHex: 'd' * 64,
    role: GroupMemberInfo.roleMember,
  );

  /// A state with the own entry and [others].
  Future<GroupStateUpdate> state(List<String> others) async {
    final me = client.rotations.isEmpty
        ? (await groups.getGroup(groupId))!.myMemberId
        : client.rotations.first.members.single.memberIdHex;
    return GroupStateUpdate(
      groupId: groupId,
      label: 'Runde',
      keyEpoch: 2,
      members: [
        GroupMemberInfo(
          memberIdHex: me,
          displayName: 'Me',
          ohId: List.filled(20, 7),
          ohEndpoint: 'localhost:59558',
          x25519PubHex: 'd' * 64,
          role: GroupMemberInfo.roleAdmin,
        ),
        for (final id in others) member(id),
      ],
      cryptoStateJson: '{}',
      pendingItems: const [],
      pendingRotations: const {},
      isAdmin: true,
    );
  }

  Future<void> receive(List<StateUpdate> updates) async {
    final id = 'batch${batches++}';
    client.stateController.add(
      ReceivedBatch(id: id, channelId: 'chat', updates: updates),
    );
    await _until(() async => client.confirmed.any((c) => c.$1 == id));
  }

  Future<List<String>> waiting() async => [
    for (final row in await db.select(db.joinAnswers).get()) row.memberId,
  ];

  test('an answer survives a restart', () async {
    client.changeError = StateError('worker gone');
    await receive([answer(ann)]);
    await _until(() async => client.intents.length == 1);
    await endApp();

    startApp();
    await service.restorePersistedGroups();
    await _until(() async => client.intents.isNotEmpty);

    expect(client.added, [ann]);
    final intent = client.intents.single.intent as AddMemberIntent;
    expect(intent.member.displayName, 'Carol');
    expect(intent.member.ohEndpoint, 'localhost:59560');
    expect(intent.member.ohId, List.filled(20, 9));
    expect(intent.member.x25519PubHex, 'd' * 64);
  });

  test('a change which timed out but was made is not asked again', () async {
    client.changeError = TimeoutException('changeGroup');
    await receive([answer(ann)]);
    await _until(() async => client.intents.isNotEmpty);
    expect(await waiting(), [ann]);

    client.stateController.add(await state([ann]));
    await _until(() async => (await waiting()).isEmpty);
    await service.workOffJoinAnswers();

    expect(client.added, [ann]);
  });

  test('a change which timed out and was not made is asked again', () async {
    client.changeError = TimeoutException('changeGroup');
    await receive([answer(ann)]);
    await _until(() async => client.intents.isNotEmpty);
    await pumpEventQueue();
    expect(await waiting(), [ann]);

    client.changeError = null;
    await service.workOffJoinAnswers();

    expect(client.added, [ann, ann]);
    expect(await waiting(), [ann]);
    client.stateController.add(await state([ann]));
    await _until(() async => (await waiting()).isEmpty);
  });

  test('a refusal ends the row, else it waits for the stored state', () async {
    const kept = {
      GroupChangeResult.done,
      GroupChangeResult.queued,
      GroupChangeResult.nothingToDo,
    };
    for (final result in GroupChangeResult.values) {
      client.changeResult = result;
      final id = result.index.toRadixString(16).padLeft(2, '0') * 32;
      await service.handleHandshake(answer(id));
      expect(
        await waiting(),
        kept.contains(result) ? [id] : isEmpty,
        reason: '$result',
      );
      await db.delete(db.joinAnswers).go();
    }
  });

  test('made but never stored: asked again after a restart', () async {
    await receive([answer(ann)]);
    await _until(() async => client.intents.isNotEmpty);
    await service.workOffJoinAnswers();
    expect(client.added, [ann]);
    await endApp();

    startApp();
    await service.restorePersistedGroups();
    await _until(() async => client.intents.isNotEmpty);
    expect(client.added, [ann]);

    client.stateController.add(await state([ann]));
    await _until(() async => (await waiting()).isEmpty);
  });

  test('a new answer of the same contact replaces the waiting one', () async {
    client.changeError = StateError('later');
    await service.handleHandshake(answer(ann));
    await service.handleHandshake(answer(ben));
    expect(await waiting(), [ben]);
  });

  test('who is removed right after joining is not added again', () async {
    client.changeResult = GroupChangeResult.queued;
    await receive([answer(ann)]);
    await _until(() async => client.intents.isNotEmpty);
    expect(await waiting(), [ann]);

    client.stateController.add(await state([ann]));
    client.stateController.add(await state(const []));
    await _until(() async => (await waiting()).isEmpty);
    await service.workOffJoinAnswers();

    expect(client.added, [ann]);
  });

  test('nor if the batch holds only the state after the removal', () async {
    client.changeError = TimeoutException('changeGroup');
    await receive([answer(ann)]);
    await _until(() async => client.intents.isNotEmpty);

    await receive([
      await state([ann]),
      await state(const []),
    ]);
    client.changeError = null;
    await service.workOffJoinAnswers();

    expect(await waiting(), isEmpty);
    expect(client.added, [ann]);
  });

  test(
    'who comes back answers with a new id, only that one is added',
    () async {
      await receive([answer(ann)]);
      await _until(() async => client.intents.isNotEmpty);
      client.stateController.add(await state([ann]));
      client.stateController.add(await state(const []));
      // The batch goes into the chain behind both states.
      await receive([answer(ben)]);
      await _until(() async => client.intents.length == 2);

      expect(client.added, [ann, ben]);
    },
  );

  test('two answers in one batch are added one after the other', () async {
    client.gate = Completer();
    await receive([answer(ann), answer(ben, from: 'other')]);
    await _until(() async => client.intents.isNotEmpty);
    unawaited(service.workOffJoinAnswers());
    await pumpEventQueue();
    expect(client.added, [ann]);

    client.gate!.complete();
    await _until(() async => client.intents.length == 2);
    expect(client.added, [ann, ben]);
  });

  test('a full group drops the answer', () async {
    client.stateController.add(
      await state([for (var i = 1; i < maxNewGroupMembers; i++) '0$i' * 32]),
    );
    await _until(
      () async =>
          (await groups.getMembers(groupId)).length == maxNewGroupMembers,
    );

    await service.handleHandshake(answer(ann));

    expect(await waiting(), isEmpty);
    expect(client.intents, isEmpty);
  });

  test('the rows go with the group and with the contact', () async {
    client.changeError = StateError('later');
    await service.handleHandshake(answer(ann));
    await groups.deleteGroup(groupId);
    expect(await waiting(), isEmpty);

    groupId = await service.createGroup('Zwei', const []);
    await service.handleHandshake(answer(ann));
    expect(await waiting(), [ann]);
    await sync.removeContact('chat');
    expect(await waiting(), isEmpty);
  });

  test('a row older than seven days is dropped unasked', () async {
    client.changeError = StateError('later');
    await service.handleHandshake(answer(ann));
    client.intents.clear();
    await db
        .update(db.joinAnswers)
        .write(
          JoinAnswersCompanion(
            receivedAt: Value(DateTime.now().subtract(const Duration(days: 8))),
          ),
        );

    await service.workOffJoinAnswers();

    expect(await waiting(), isEmpty);
    expect(client.intents, isEmpty);
  });

  test('at most 5 rows per contact and 100 in all, the oldest goes', () async {
    String id(int i) => i.toRadixString(16).padLeft(2, '0') * 32;
    Future<void> store(int i, String from) => groups.storeHandshake(
      answer(id(i), from: from),
      isForgotten: (_) => false,
    );
    for (var i = 0; i < 7; i++) {
      groupId = await service.createGroup('G$i', const []);
      await store(i, 'chat');
    }
    expect(
      await waiting(),
      unorderedEquals([for (var i = 2; i < 7; i++) id(i)]),
    );

    for (var i = 7; i < 103; i++) {
      await store(i, 'contact$i');
    }
    final left = await waiting();
    expect(left, hasLength(GroupRepository.maxJoinAnswers));
    expect(left, isNot(contains(id(2))));
    expect(left, contains(id(3)));
  });

  test('an answer which cannot be read is left out of its batch', () async {
    await receive([
      answer('not hex'),
      const RatchetStateUpdate(channelId: 'chat', stateJson: 'new'),
    ]);

    expect(client.confirmed.single.$2, isTrue);
    expect((await db.select(db.channels).getSingle()).ratchetState, 'new');
    expect(await waiting(), isEmpty);
  });

  test('a dismissed invite does not come back', () async {
    final invited = 'c' * 64;
    await receive([
      GroupHandshakeEvent(
        channelId: 'chat',
        isProposal: true,
        groupIdHex: invited,
        groupName: 'Other',
        adminMemberIdHex: 'b' * 64,
      ),
    ]);
    expect((await groups.getInvite(invited))!.groupName, 'Other');

    await service.dismissInvite(invited);
    await endApp();
    startApp();
    await service.restorePersistedGroups();
    await service.workOffJoinAnswers();

    expect(await groups.getInvite(invited), isNull);
  });
}

Future<void> _until(Future<bool> Function() done) async {
  for (var i = 0; i < 2000; i++) {
    if (await done()) return;
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  fail('not reached');
}
