/// Several admins at service level: each device is a database, the services of
/// the app and a client which runs the real group ledger. Boxes and
/// handshakes travel through [_World], which can hold them back.
library;

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:hex/hex.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/repositories/message_repository.dart';
import 'package:redpanda/repositories/outbound_handle_repository.dart';
import 'package:redpanda/services/group_service.dart';
import 'package:redpanda/services/message_sync_service.dart';
import 'package:redpanda/services/outbox_service.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/test_database.dart';

/// While set, no change of a group fits its box.
bool _tight = false;

GroupBudgets _budgets() =>
    _tight ? (plain: 10, acked: 10) : (plain: 100000, acked: 100000);

int _now() => DateTime.now().millisecondsSinceEpoch;

class _World {
  final Map<String, _Device> devices = {};

  /// While set, no box arrives anywhere.
  bool held = false;

  /// While set, nobody reaches a mailbox: nothing arrives, and a change of
  /// several admins waits.
  bool offline = false;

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
  late final GroupRepository groups = GroupRepository(db, budgets: _budgets);
  late final MessageRepository messages = MessageRepository(db);
  late final OutboxService outbox = OutboxService(messages, client, groups);
  late final MessageSyncService sync;
  late final GroupService service;
  late final OutboundHandleRepository handles = OutboundHandleRepository(db);

  _Device(this.world, this.name) {
    var mailbox = 0;
    client.ohRegistrationFactory = (channelId) async => OHRegistration(
      ohId: List.filled(20, name.codeUnitAt(0) + mailbox++),
      keypair: await OHKeypair.generate(),
      expiresAtMs: _now() + const Duration(days: 7).inMilliseconds,
      channelId: channelId,
      serverEndpoint: 'localhost:59558',
    );
    sync = MessageSyncService(
      client,
      messages,
      handles,
      db,
      groups,
      outbox,
      onJoinAnswer: (id) => service.onJoinAnswer(id),
    )..start();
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

  /// Its own mailbox is not fetched: a change of several admins waits.
  bool unfetched = false;

  /// What [changeGroup] answers instead of asking the ledger.
  GroupChangeResult? answer;

  _LedgerClient(this.world, this.device);

  bool _waits(GroupLedger l) => l.severalAdmins && (unfetched || world.offline);

  void _emit(GroupLedger l) {
    l.revision += 1;
    stateController.add(
      GroupStateUpdate(
        groupId: l.groupId,
        myMemberIdHex: l.myMemberIdHex,
        label: l.label,
        keyEpoch: l.session.epoch,
        members: l.members,
        cryptoStateJson: l.toJson(),
        pendingItems: const [],
        pendingRotations: l.pendingRotations,
        isAdmin: l.isAdmin,
        isOut: l.isOut,
        leaving: l.leaving,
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
    if (answer case final fixed?) return fixed;
    final ledger = ledgers[groupId];
    if (ledger == null) {
      throw GroupNotRegisteredException(
        groupId,
        'changeGroup: group $groupId is not registered',
      );
    }
    if (!ledger.isAdmin) return GroupChangeResult.notAdmin;
    ledger.request(intent);
    _emit(ledger);
    if (_waits(ledger)) return GroupChangeResult.queued;
    final results = await ledger.workIntents(budgets: _budgets, nowMs: _now());
    if (results.isNotEmpty) _emit(ledger);
    return switch (results.where((r) => r.$1 == intent).lastOrNull?.$2) {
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
    if (!_waits(ledger)) {
      await ledger.workIntents(budgets: _budgets, nowMs: _now());
    }
    if (queued != ledger.intents.queued.length) return _emit(ledger);
    await _deliver(
      ledger,
      ledger.sendable(storedEpoch: storedEpoch, storedRevision: storedRevision),
    );
  }

  Future<void> _deliver(GroupLedger ledger, List<GroupBox> boxes) async {
    if (world.held || world.offline) return;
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
    final messageId = HEX.encode(crypto.random.bytes(16));
    for (final other in world.devices.values) {
      final ledger = other.client.ledgers[groupId];
      if (ledger != null &&
          ledger.applyRename(from, label, messageId: messageId)) {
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

    // Out of the group nothing is sent, but the removal may still lose: what
    // was written waits, until it can no longer.
    await loser.outbox.enqueue(
      conversationId: id,
      body: const MessageBody(text: 'still there?'),
    );
    await loser.outbox.enqueue(
      conversationId: id,
      body: const MessageBody(text: 'long ago'),
    );
    await (loser.db.update(loser.db.messages)
          ..where((t) => t.content.equals('long ago')))
        .write(MessagesCompanion(timestamp: Value(DateTime(2000))));
    await loser.outbox.runPass();
    await loser.outbox.settled;
    Future<List<String>> waiting() async => [
      for (final m in await loser.messages.getPendingMessages()) m.content,
    ];
    await world.until(() async => (await waiting()).length == 1);
    expect(await waiting(), ['still there?']);
    expect(loser.client.sentGroupMessages, isEmpty);

    // Invited again, it joins with a new identity and keeps the chat.
    final before = await loser.me(id);
    final history = (await loser.lines(id)).length;
    await join(loser, winner);
    expect(await loser.me(id), isNot(before));
    expect((await loser.group(id))!.isOut, isFalse);
    expect((await loser.lines(id)).length, greaterThanOrEqualTo(history));
    // What waited was written for the membership which ended.
    expect(await waiting(), isEmpty);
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

  test('a rename by message is one line each and survives the next '
      'change', () async {
    // With a second admin in the past the client's stored state holds the
    // older name in its list.
    await makeBobAdmin();
    await alice.service.setAdmin(id, await bob.me(id), false);
    await world.until(() async => !(await bob.group(id))!.isAdmin);
    await alice.service.renameGroup(id, 'Neu');
    await world.until(() async => (await bob.group(id))!.label == 'Neu');
    // The client forgets such a rename with a restart; the change after it
    // carries the name again.
    for (final device in [alice, bob]) {
      device.client.ledgers.clear();
      await device.service.restorePersistedGroups();
    }
    await alice.service.removeMember(id, await carol.me(id));
    await world.until(() async => (await bob.list(id)).length == 2);

    for (final device in [alice, bob]) {
      expect((await device.group(id))!.label, 'Neu');
      expect(
        (await device.texts(id)).join('\n').split('renamed the group'),
        hasLength(2),
      );
    }
  });

  test('asking again to leave deletes nothing before the others were '
      'told', () async {
    await makeBobAdmin();
    final aliceId = await alice.me(id);
    world.offline = true;
    expect(await alice.service.leaveGroup(id), GroupChangeResult.queued);
    await world.until(() async => (await alice.group(id))!.hasQueued);
    world.offline = false;
    world.held = true;

    expect(await alice.service.leaveGroup(id), GroupChangeResult.queued);
    // As after a restart, when only the stored state knows of it.
    final later = GroupService(alice.client, alice.groups, alice.handles);
    expect(await later.leaveGroup(id), GroupChangeResult.queued);
    expect(await alice.group(id), isNotNull);

    world.held = false;
    await world.until(() async => await alice.group(id) == null);
    await world.until(() async => !(await bob.list(id)).contains(aliceId));
  });

  test('leaving a group again with an unconfirmed leave deletes nothing, '
      'deleting it does', () async {
    await makeBobAdmin();
    world.held = true;
    expect(
      await alice.service.leaveGroup(id),
      isNot(GroupChangeResult.tooLarge),
    );
    await world.until(() async => (await alice.group(id))!.isOut);
    expect(await alice.groups.isLeaving((await alice.group(id))!), isTrue);

    expect(await alice.service.leaveGroup(id), GroupChangeResult.queued);
    expect(await alice.group(id), isNotNull);

    expect(await alice.service.deleteGroup(id), isTrue);
    expect(await alice.group(id), isNull);
  });

  test('deleting leaves a group this device is in', () async {
    expect(await alice.service.deleteGroup(id), isFalse);
    expect(await alice.group(id), isNotNull);
    expect(alice.client.ledgers, contains(id));
  });

  test(
    'a delete which keeps the group keeps the note of an own leave',
    () async {
      await makeBobAdmin();
      alice.client.answer = GroupChangeResult.queued;
      expect(await alice.service.leaveGroup(id), GroupChangeResult.queued);
      await alice.service.deleteGroup(id);
      // Not asked a second time.
      alice.client.answer = GroupChangeResult.tooLarge;
      expect(await alice.service.leaveGroup(id), GroupChangeResult.queued);
    },
  );

  test('the size of a change is measured once per change of the members or '
      'the name', () async {
    await alice.groups.suggestSecondAdmin(id);
    await alice.service.mustNameAdminFirst(id);
    final measured = alice.groups.handOverMeasured;
    await alice.service.mustNameAdminFirst(id);
    await alice.groups.suggestSecondAdmin(id);
    expect(alice.groups.handOverMeasured, measured);

    await alice.service.renameGroup(id, 'Neu');
    await world.until(() async => (await alice.group(id))!.label == 'Neu');
    await alice.service.mustNameAdminFirst(id);
    await alice.service.mustNameAdminFirst(id);
    expect(alice.groups.handOverMeasured, measured + 1);
  });

  test('a changed member mailbox is measured anew', () async {
    await alice.service.mustNameAdminFirst(id);
    final measured = alice.groups.handOverMeasured;
    await alice.groups.updateMemberMailbox(
      id,
      await bob.me(id),
      ohId: List.filled(20, 7),
      ohEndpoint: 'localhost:59558',
    );
    await alice.service.mustNameAdminFirst(id);
    expect(alice.groups.handOverMeasured, measured + 1);
  });

  test('a new invite accepted offline keeps the old chat', () async {
    await alice.service.removeMember(id, await carol.me(id));
    await world.until(() async => (await carol.group(id))!.isOut);
    final before = await carol.me(id);
    await alice.service.sendInvite(id, _chat('alice', 'carol'));
    await world.until(() async => await carol.groups.getInvite(id) != null);
    final online = carol.client.ohRegistrationFactory;
    carol.client.ohRegistrationFactory = (_) async =>
        throw StateError('offline');

    await expectLater(carol.service.acceptInvite(id), throwsStateError);
    expect(await carol.me(id), before);
    expect((await carol.group(id))!.isOut, isTrue);
    expect(await carol.lines(id), isNotEmpty);
    expect(await carol.groups.getInvite(id), isNotNull);

    carol.client.ohRegistrationFactory = online;
    await carol.service.acceptInvite(id);
    expect(await carol.me(id), isNot(before));
    // The client has the new mailbox, as has the database.
    expect([
      for (final oh in carol.client.restoredHandles) oh.channelId,
    ], contains(id));
    expect(await carol.handles.getAllByConversationId(id), hasLength(1));
    await world.until(() async => (await carol.group(id))!.keyEpoch > 0);
  });

  test('the only admin of a group too large for any change is not asked for '
      'a successor and leaves on this device', () async {
    expect(await alice.service.mustNameAdminFirst(id), isTrue);
    _tight = true;
    addTearDown(() => _tight = false);

    expect(
      await alice.service.setAdmin(id, await bob.me(id), true),
      GroupChangeResult.tooLarge,
    );
    expect(await alice.service.mustNameAdminFirst(id), isFalse);
    expect(await alice.service.leavesNoAdmin(id), isTrue);
    // Nobody can be told: nothing happens without the user's consent.
    expect(await alice.service.leaveGroup(id), GroupChangeResult.tooLarge);
    expect(await alice.group(id), isNotNull);
    expect(alice.client.ledgers, contains(id));
    expect(
      await alice.service.leaveGroup(id, untold: true),
      GroupChangeResult.done,
    );

    expect(await alice.group(id), isNull);
    expect(alice.client.ledgers, isNot(contains(id)));
  });

  test(
    'no second admin is suggested where the change cannot be made',
    () async {
      _tight = true;
      addTearDown(() => _tight = false);
      expect(await alice.groups.suggestSecondAdmin(id), isFalse);
      _tight = false;
      expect(await alice.groups.suggestSecondAdmin(id), isTrue);

      // Stuck: a box of the last change is too large to ever go out.
      await alice.db
          .update(alice.db.groupChannels)
          .write(
            GroupChannelsCompanion(
              pendingRotations: Value('{"x":"${'00' * 4000}"}'),
            ),
          );
      expect(await alice.groups.suggestSecondAdmin(id), isFalse);
    },
  );

  test('a removal which loses while the new mailbox is registered keeps the '
      'membership', () async {
    await alice.service.removeMember(id, await carol.me(id));
    await world.until(() async => (await carol.group(id))!.isOut);
    final before = await carol.me(id);
    await alice.service.sendInvite(id, _chat('alice', 'carol'));
    await world.until(() async => await carol.groups.getInvite(id) != null);
    final online = carol.client.ohRegistrationFactory!;
    OHRegistration? fresh;
    carol.client.ohRegistrationFactory = (channelId) async {
      await carol.db
          .update(carol.db.groupChannels)
          .write(const GroupChannelsCompanion(isOut: Value(false)));
      return fresh = await online(channelId);
    };

    await carol.service.acceptInvite(id);

    expect(await carol.me(id), before);
    expect(await carol.lines(id), isNotEmpty);
    expect(await carol.groups.getInvite(id), isNull);
    expect(carol.client.releasedHandles, [fresh]);
  });

  test('a new mailbox is given back where the join cannot be stored', () async {
    await alice.service.removeMember(id, await carol.me(id));
    await world.until(() async => (await carol.group(id))!.isOut);
    final before = await carol.me(id);
    await alice.service.sendInvite(id, _chat('alice', 'carol'));
    await world.until(() async => await carol.groups.getInvite(id) != null);
    final online = carol.client.ohRegistrationFactory!;
    OHRegistration? fresh;
    carol.client.ohRegistrationFactory = (channelId) async =>
        fresh = await online(channelId);
    await carol.db.customStatement(
      'CREATE TRIGGER stop BEFORE DELETE ON group_channels '
      "BEGIN SELECT RAISE(ABORT, 'stop'); END",
    );

    await expectLater(carol.service.acceptInvite(id), throwsA(anything));

    expect(await carol.me(id), before);
    expect(carol.client.releasedHandles, [fresh]);
  });

  test(
    'a state of an earlier membership does not overwrite a new join',
    () async {
      final row = (await carol.group(id))!;
      await carol.groups.applyStateUpdate(
        GroupStateUpdate(
          groupId: id,
          myMemberIdHex: '11' * 32,
          label: 'Old',
          keyEpoch: 9,
          members: const [],
          cryptoStateJson: '{}',
          pendingItems: const [],
          pendingRotations: const {},
          isOut: true,
        ),
      );
      expect((await carol.group(id))!.toJson(), row.toJson());
    },
  );

  test('a group the client does not know is left on this device', () async {
    alice.client.ledgers.remove(id);

    expect(await alice.service.leaveGroup(id), GroupChangeResult.done);

    expect(await alice.group(id), isNull);
  });

  test('an invite of a removed admin waits for the removal to lose', () async {
    await makeBobAdmin();
    await alice.service.removeMember(id, await bob.me(id));
    await world.until(() async => (await bob.group(id))!.isOut);
    await bob.db
        .into(bob.db.unsentInvites)
        .insert(
          UnsentInvitesCompanion.insert(
            groupId: id,
            conversationId: _chat('bob', 'carol'),
          ),
        );

    await bob.service.retryUnsentInvites();

    expect(await bob.groups.getUnsentInvites(), hasLength(1));
  });

  test('of two changes delivered in turn the earlier one wins', () async {
    await makeBobAdmin();
    final aliceId = await alice.me(id), bobId = await bob.me(id);
    bob.client.unfetched = true;
    expect(
      await bob.service.removeMember(id, aliceId),
      GroupChangeResult.queued,
    );
    await alice.service.removeMember(id, bobId);
    await world.until(() async => (await bob.group(id))!.isOut);
    bob.client.unfetched = false;
    await world.until(() async => !(await bob.group(id))!.hasQueued);

    expect((await alice.group(id))!.isOut, isFalse);
    expect(await carol.list(id), contains(aliceId));
    expect(await carol.list(id), isNot(contains(bobId)));
  });
}
