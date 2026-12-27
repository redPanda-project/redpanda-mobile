import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hex/hex.dart';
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

void main() {
  late AppDatabase db;
  late FakeRedPandaClient client;
  late GroupRepository groups;
  late GroupService service;

  setUp(() {
    db = createTestDatabase();
    client = FakeRedPandaClient();
    client.ohRegistrationFactory = (channelId) async => OHRegistration(
      ohId: List.filled(20, 7),
      keypair: await OHKeypair.generate(),
      expiresAtMs: DateTime.now()
          .add(const Duration(days: 7))
          .millisecondsSinceEpoch,
      channelId: channelId,
      serverEndpoint: 'localhost:59558',
    );
    groups = GroupRepository(db);
    service = GroupService(
      client,
      groups,
      OutboundHandleRepository(db),
      storeWait: const Duration(milliseconds: 100),
    );
    service.start();
  });

  tearDown(() async {
    await service.stop();
    await client.disconnect();
    await db.close();
  });

  Future<Channel> insertCounterpartChannel(String label) async {
    final channel = Channel(
      label: label,
      channelSecret: List.filled(32, 3),
      encryptionKey: List.filled(32, 1),
      authPublicKey: List.filled(32, 2),
      counterpartOhDescriptor: OHDescriptor(
        serverEndpoint: 'localhost:59559',
        handleId: List.filled(20, 3),
        authPublicKey: List.filled(32, 4),
      ),
    );
    await db
        .into(db.channels)
        .insert(
          ChannelsCompanion.insert(
            conversationId: channel.id,
            label: label,
            encryptionKey: HEX.encode(channel.encryptionKey),
            authPublicKey: HEX.encode(channel.authPublicKey),
          ),
        );
    return channel;
  }

  test('createGroup registers the group, rotates to epoch 1 and sends '
      'invites over the 1:1 channels', () async {
    final channel = await insertCounterpartChannel('Bob');
    final groupId = await service.createGroup('Runde', [channel]);

    // Group row persisted with own identity.
    final row = await groups.getGroup(groupId);
    expect(row, isNotNull);
    expect(row!.isAdmin, isTrue);
    expect(row.myMemberId.length, 64);

    // Registered in the client and immediately keyed (epoch 1, admin only).
    expect(client.registeredGroups, hasLength(1));
    expect(client.rotations, hasLength(1));
    expect(client.rotations.single.members, hasLength(1));
    expect(
      client.rotations.single.members.single.role,
      GroupMemberInfo.roleAdmin,
    );

    // The invite proposal went out over the 1:1 channel and pins the admin.
    expect(client.sentHandshakes, hasLength(1));
    expect(client.sentHandshakes.single.channelId, channel.id);
    final handshake = GroupHandshake.decode(
      client.sentHandshakes.single.handshake,
    );
    expect(handshake.isProposal, isTrue);
    expect(handshake.proposalGroupIdHex, groupId);
    expect(handshake.proposalAdminMemberIdHex, row.myMemberId);
  });

  test('an invite that cannot be sent does not fail the creation and is '
      'sent later', () async {
    final channel = await insertCounterpartChannel('Bob');
    client.handshakeError = StateError('no route');

    final groupId = await service.createGroup('Runde', [channel]);
    await service.retryUnsentInvites(); // still failing: kept
    expect(client.sentHandshakes, isEmpty);

    client.handshakeError = null;
    await service.retryUnsentInvites();
    await service.retryUnsentInvites();

    expect(client.sentHandshakes, hasLength(1));
    expect(client.sentHandshakes.single.channelId, channel.id);
    expect(
      GroupHandshake.decode(
        client.sentHandshakes.single.handshake,
      ).proposalGroupIdHex,
      groupId,
    );
  });

  test('an accept that cannot be sent keeps the invite, and accepting again '
      'sends the same identity', () async {
    await groups.insertInvite(
      groupId: 'c' * 64,
      groupName: 'Runde',
      adminMemberId: 'b' * 64,
      conversationId: 'chan-1',
    );
    client.handshakeError = StateError('no route');

    await expectLater(service.acceptInvite('c' * 64), throwsStateError);
    expect(await groups.getInvite('c' * 64), isNotNull);
    final first = (await groups.getGroup('c' * 64))!;

    client.handshakeError = null;
    await service.acceptInvite('c' * 64);

    final accept = GroupHandshake.decode(
      client.sentHandshakes.single.handshake,
    );
    expect(accept.acceptMemberIdHex, first.myMemberId);
    expect((await groups.getGroup('c' * 64))!.myX25519Priv, first.myX25519Priv);
    expect(client.registeredGroups, hasLength(1));
    expect(await groups.getMembers('c' * 64), hasLength(2));
    expect(await groups.getInvite('c' * 64), isNull);
  });

  test(
    'accepting again after an app restart sends the same identity',
    () async {
      await groups.insertInvite(
        groupId: 'c' * 64,
        groupName: 'Runde',
        adminMemberId: 'b' * 64,
        conversationId: 'chan-1',
      );
      client.handshakeError = StateError('no route');
      await expectLater(service.acceptInvite('c' * 64), throwsStateError);
      final first = (await groups.getGroup('c' * 64))!;

      final restarted = FakeRedPandaClient()
        ..ohRegistrationFactory = client.ohRegistrationFactory;
      addTearDown(restarted.disconnect);
      final again = GroupService(
        restarted,
        groups,
        OutboundHandleRepository(db),
      );
      await again.restorePersistedGroups();
      await again.acceptInvite('c' * 64);

      final accept = GroupHandshake.decode(
        restarted.sentHandshakes.single.handshake,
      );
      expect(accept.acceptMemberIdHex, first.myMemberId);
      expect(restarted.registeredGroups, hasLength(1));
      expect(await groups.getInvite('c' * 64), isNull);
    },
  );

  test(
    'dismissing an invite after a failed accept removes the group',
    () async {
      await groups.insertInvite(
        groupId: 'c' * 64,
        groupName: 'Runde',
        adminMemberId: 'b' * 64,
        conversationId: 'chan-1',
      );
      client.handshakeError = StateError('no route');
      await expectLater(service.acceptInvite('c' * 64), throwsStateError);

      await service.dismissInvite('c' * 64);

      expect(await groups.getGroup('c' * 64), isNull);
      expect(await groups.getInvite('c' * 64), isNull);
    },
  );

  test('a received proposal becomes a pending invite; accepting it answers '
      'with a JoinAccept and stores the group waiting for keys', () async {
    client.stateController.add(
      const GroupHandshakeEvent(
        channelId: 'chan-1',
        isProposal: true,
        groupIdHex:
            'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
        groupName: 'Runde',
        adminMemberIdHex:
            'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
      ),
    );
    await pumpEventQueue();

    final invite = await groups.getInvite('a' * 64);
    expect(invite, isNotNull);
    expect(invite!.groupName, 'Runde');
    expect(invite.adminMemberId, 'b' * 64);

    await service.acceptInvite('a' * 64);

    // Group stored (epoch 0 = waiting) with the pinned admin.
    final row = await groups.getGroup('a' * 64);
    expect(row, isNotNull);
    expect(row!.isAdmin, isFalse);
    expect(row.keyEpoch, 0);
    final members = await groups.getMembers('a' * 64);
    expect(members, hasLength(2));
    expect(members.map((m) => m.memberId), contains('b' * 64));

    // JoinAccept went back over the invite channel with our fresh identity.
    expect(client.sentHandshakes, hasLength(1));
    final accept = GroupHandshake.decode(
      client.sentHandshakes.single.handshake,
    );
    expect(accept.isProposal, isFalse);
    expect(accept.acceptGroupIdHex, 'a' * 64);
    expect(accept.acceptMemberIdHex, row.myMemberId);
    expect(accept.acceptOhEndpoint, 'localhost:59558');

    // Invite consumed.
    expect(await groups.getInvite('a' * 64), isNull);
  });

  test(
    'a JoinAccept on the admin device rotates with the grown member list',
    () async {
      final channel = await insertCounterpartChannel('Carol');
      final groupId = await service.createGroup('Runde', const []);
      client.rotations.clear();

      client.stateController.add(
        GroupHandshakeEvent(
          channelId: channel.id,
          isProposal: false,
          groupIdHex: groupId,
          memberIdHex: 'c' * 64,
          x25519PubHex: 'd' * 64,
          ohId: List.filled(20, 9),
          ohEndpoint: 'localhost:59560',
        ),
      );
      await pumpEventQueue();

      expect(client.rotations, hasLength(1));
      final rotation = client.rotations.single;
      expect(rotation.groupId, groupId);
      expect(rotation.members, hasLength(2));
      final newcomer = rotation.members
          .where((m) => m.memberIdHex == 'c' * 64)
          .single;
      expect(newcomer.role, GroupMemberInfo.roleMember);
      expect(newcomer.displayName, 'Carol');
      expect(newcomer.ohEndpoint, 'localhost:59560');

      // Simulate the state persistence that follows a rotation in production
      // (GroupStateUpdate → applyStateUpdate), then verify a duplicate accept
      // does not rotate again.
      await groups.applyStateUpdate(
        GroupStateUpdate(
          groupId: groupId,
          label: 'Runde',
          keyEpoch: 2,
          members: rotation.members,
          cryptoStateJson: '{"v":1}',
          pendingItems: const [],
          pendingRotations: const {},
        ),
      );
      client.stateController.add(
        GroupHandshakeEvent(
          channelId: channel.id,
          isProposal: false,
          groupIdHex: groupId,
          memberIdHex: 'c' * 64,
          x25519PubHex: 'd' * 64,
          ohId: List.filled(20, 9),
          ohEndpoint: 'localhost:59560',
        ),
      );
      await pumpEventQueue();
      expect(client.rotations, hasLength(1));
    },
  );

  /// A 1:1 channel that only exists in memory (the size checks run before
  /// any channel is looked up).
  Channel inMemoryChannel(int index) => Channel(
    label: 'Contact $index',
    channelSecret: List.filled(32, 100 + index),
    encryptionKey: List.filled(32, 1),
    authPublicKey: List.filled(32, 100 + index),
  );

  /// [inMemoryChannel], also in the database: a stored invite is retried only
  /// over a channel that is still there.
  Future<Channel> insertContact(int index) async {
    final channel = inMemoryChannel(index);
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

  /// Creates a group with this device as admin and persists a member list
  /// of [count] members (admin included), as the state update after earlier
  /// rotations would. Returns the group id; the recorded calls are cleared.
  Future<String> adminGroupWithMembers(int count) async {
    final groupId = await service.createGroup('Runde', const []);
    final admin = client.rotations.single.members.single;
    await groups.applyStateUpdate(
      GroupStateUpdate(
        groupId: groupId,
        label: 'Runde',
        keyEpoch: count,
        members: [
          admin,
          for (var i = 1; i < count; i++)
            GroupMemberInfo(
              memberIdHex: i.toRadixString(16).padLeft(2, '0') * 32,
              displayName: 'Member $i',
              ohId: List.filled(20, i),
              ohEndpoint: 'localhost:${59600 + i}',
              x25519PubHex: 'd' * 64,
              role: GroupMemberInfo.roleMember,
            ),
        ],
        cryptoStateJson: '{"v":1}',
        pendingItems: const [],
        pendingRotations: const {},
      ),
    );
    expect(await groups.getMembers(groupId), hasLength(count));
    client.rotations.clear();
    client.registeredGroups.clear();
    client.sentHandshakes.clear();
    return groupId;
  }

  GroupHandshakeEvent joinAccept(String groupId) => GroupHandshakeEvent(
    channelId: 'chan-newcomer',
    isProposal: false,
    groupIdHex: groupId,
    memberIdHex: 'e' * 64,
    x25519PubHex: 'f' * 64,
    ohId: List.filled(20, 0xee),
    ohEndpoint: 'localhost:59700',
  );

  test('createGroup admits at most maxNewGroupMembers members', () async {
    await expectLater(
      service.createGroup('Runde', [
        for (var i = 0; i < maxNewGroupMembers; i++) inMemoryChannel(i),
      ]),
      throwsArgumentError,
    );
    expect(client.registeredGroups, isEmpty);
    expect(client.rotations, isEmpty);
    expect(client.sentHandshakes, isEmpty);

    // Admin plus maxNewGroupMembers - 1 invitees is still accepted.
    await service.createGroup('Runde', [
      for (var i = 0; i < maxNewGroupMembers - 1; i++) inMemoryChannel(i),
    ]);
    expect(client.registeredGroups, hasLength(1));
    expect(client.sentHandshakes, hasLength(maxNewGroupMembers - 1));
  });

  test('a JoinAccept is rejected once the group has maxNewGroupMembers '
      'members', () async {
    final groupId = await adminGroupWithMembers(maxNewGroupMembers);

    client.stateController.add(joinAccept(groupId));
    await pumpEventQueue();

    expect(client.rotations, isEmpty);
    expect(await groups.getMembers(groupId), hasLength(maxNewGroupMembers));
  });

  test('a JoinAccept that grows the group to maxNewGroupMembers members '
      'rotates', () async {
    final groupId = await adminGroupWithMembers(maxNewGroupMembers - 1);

    client.stateController.add(joinAccept(groupId));
    await pumpEventQueue();

    expect(client.rotations, hasLength(1));
    expect(client.rotations.single.members, hasLength(maxNewGroupMembers));
    expect(
      client.rotations.single.members.map((m) => m.memberIdHex),
      contains('e' * 64),
    );
  });

  test(
    'a persisted group with maxGroupMembers members is restored, joins '
    'stay closed and a removal hands the shrunken list to rotateGroupKey',
    () async {
      final groupId = await adminGroupWithMembers(maxGroupMembers);

      await service.restorePersistedGroups();
      final registration = client.registeredGroups
          .where((r) => r.groupId == groupId)
          .single;
      expect(registration.members, hasLength(maxGroupMembers));

      // Joins stay closed for it …
      client.stateController.add(joinAccept(groupId));
      await pumpEventQueue();
      expect(client.rotations, isEmpty);

      // … and removing a member asks the client to rotate with the shrunken
      // list. This only checks the hand-over: in groups above about 15
      // members the real client refuses the rotation (see
      // group_rotation_size_test.dart in the light client).
      await service.removeMember(groupId, '01' * 32);
      expect(client.rotations, hasLength(1));
      expect(client.rotations.single.members, hasLength(maxGroupMembers - 1));
    },
  );

  test('a removal the client refuses as too large leaves the database as it '
      'was', () async {
    final groupId = await adminGroupWithMembers(maxGroupMembers);
    Future<List<Object>> stored() async => [
      (await groups.getGroup(groupId))!,
      ...await groups.getMembers(groupId),
    ];
    final before = await stored();
    client.rotateError = GroupTooLargeException(maxGroupMembers - 1);

    await expectLater(
      service.removeMember(groupId, '01' * 32),
      throwsA(isA<GroupTooLargeException>()),
    );

    expect(await stored(), before);
  });

  group('a rotation is sent once the database has it', () {
    setUp(() async {
      // Roomy, so that a busy machine does not outrun the timings below.
      await service.stop();
      service = GroupService(
        client,
        groups,
        OutboundHandleRepository(db),
        storeWait: const Duration(milliseconds: 500),
      )..start();
    });

    const doubled =
        '0101010101010101010101010101010101010101010101010101010101'
        '010101';

    /// The state a rotation to [members] leaves in the database.
    Future<void> store(
      String groupId,
      int epoch,
      List<GroupMemberInfo> members, {
      Map<String, List<int>> pending = const {},
    }) => groups.applyStateUpdate(
      GroupStateUpdate(
        groupId: groupId,
        label: 'Runde',
        keyEpoch: epoch,
        members: members,
        cryptoStateJson: '{"v":1}',
        pendingItems: const [],
        pendingRotations: pending,
      ),
    );

    Future<List<GroupMemberInfo>> without(String groupId, String id) async => [
      for (final row in await groups.getMembers(groupId))
        if (row.memberId != id) GroupRepository.memberToInfo(row),
    ];

    test('nothing is sent before the epoch is stored, then it is', () async {
      final groupId = await adminGroupWithMembers(3);
      final remaining = await without(groupId, '01' * 32);

      var done = false;
      final removal = service.removeMember(groupId, '01' * 32).then((_) {
        done = true;
      });
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(client.rotationDeliver.last, isFalse);
      expect(client.retriedRotations, isEmpty);
      expect(done, isFalse);

      await store(groupId, 4, remaining);
      await removal;
      expect(client.retriedRotations, [groupId]);
      expect(client.retriedEpochs, [4]);
    });

    test('an epoch stored late is not sent and not an error; the periodic '
        'retry sends it', () async {
      final groupId = await adminGroupWithMembers(3);
      final remaining = await without(groupId, '01' * 32);

      await service.removeMember(groupId, '01' * 32); // storeWait runs out
      // Only the stored epoch is named, so the client sends nothing.
      expect(client.retriedEpochs, [3]);

      await store(
        groupId,
        4,
        remaining,
        pending: {
          doubled: [1],
        },
      );
      await service.retryPendingRotations();
      expect(client.retriedEpochs, [3, 4]);
    });

    test('a dropped update is asked for again until it is stored, then '
        'delivered once', () async {
      final groupId = await adminGroupWithMembers(3);
      final remaining = await without(groupId, '01' * 32);

      await service.removeMember(groupId, '01' * 32);
      // The row shows no boxes, yet the pass asks the client again.
      await service.retryPendingRotations();
      expect(client.retriedEpochs, [3, 3]);

      await store(groupId, 4, remaining);
      await service.retryPendingRotations();
      expect(client.retriedEpochs, [3, 3, 4]);

      // Delivered: nothing more happens for the group.
      await service.retryPendingRotations();
      expect(client.retriedEpochs, [3, 3, 4]);
    });

    test('a rotation stored late without boxes does not hide the next one '
        'that was lost', () async {
      final groupId = await adminGroupWithMembers(3);
      await service.removeMember(groupId, '01' * 32); // not stored in time
      // Stored late, and without boxes: only the admin side changed.
      await store(groupId, 4, await without(groupId, '01' * 32));

      client.stateController.add(joinAccept(groupId)); // its state is lost
      while (client.retriedEpochs.length < 2) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      client.retriedEpochs.clear();

      // Still lost: the group stays on the list.
      await service.retryPendingRotations();
      await service.retryPendingRotations();
      expect(client.retriedEpochs, [4, 4]);
    });

    test('the state of an earlier rotation does not let a later one go out '
        'early', () async {
      final groupId = await adminGroupWithMembers(3);
      await service.removeMember(groupId, '01' * 32); // not stored yet
      client.retriedEpochs.clear();
      final rotations = client.rotations.length;

      // The next rotation waits for the first one, then starts.
      client.stateController.add(joinAccept(groupId));
      while (client.rotations.length == rotations) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await store(groupId, 4, await without(groupId, '01' * 32));
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(client.retriedEpochs, isEmpty);
    });

    test('a list that was stored before does not let a rotation go out '
        'early', () async {
      final groupId = await adminGroupWithMembers(3);
      await service.removeMember(groupId, '01' * 32); // not stored yet
      client.retriedEpochs.clear();
      final rotations = client.rotations.length;

      // Adds `01` again: the list of the row now, but not its epoch.
      client.stateController.add(
        GroupHandshakeEvent(
          channelId: 'chan-01',
          isProposal: false,
          groupIdHex: groupId,
          memberIdHex: '01' * 32,
          x25519PubHex: 'f' * 64,
          ohId: List.filled(20, 1),
          ohEndpoint: 'localhost:59601',
        ),
      );
      while (client.rotations.length == rotations) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(client.retriedEpochs, isEmpty);
    });

    test(
      'a failing delivery leaves the rotation counted as installed',
      () async {
        final groupId = await adminGroupWithMembers(4);
        final all = await without(groupId, 'none');
        final remaining = await without(groupId, '01' * 32);
        client.retryError = GroupSendException(['02' * 32], 'no peer');

        final removal = service.removeMember(groupId, '01' * 32);
        await Future<void>.delayed(const Duration(milliseconds: 60));
        await store(groupId, 5, remaining);
        await expectLater(removal, throwsA(isA<GroupSendException>()));

        // The database shows `01` again: only the installed rotation keeps
        // it out of the next list.
        await store(groupId, 4, all);
        client.retryError = null;
        await service.removeMember(groupId, '02' * 32);
        expect(client.rotations.last.members.map((m) => m.memberIdHex), [
          for (final m in remaining)
            if (m.memberIdHex != '02' * 32) m.memberIdHex,
        ]);
      },
    );

    test(
      'a timeout in the delivery does not make the outcome unknown',
      () async {
        final groupId = await adminGroupWithMembers(4);
        final all = await without(groupId, 'none');
        final remaining = await without(groupId, '01' * 32);
        client.retryError = TimeoutException('slow');

        final removal = service.removeMember(groupId, '01' * 32);
        await Future<void>.delayed(const Duration(milliseconds: 60));
        await store(groupId, 5, remaining);
        await expectLater(removal, throwsA(isA<TimeoutException>()));

        // The database shows `01` again: only the installed rotation keeps
        // it out of the next list.
        await store(groupId, 4, all);
        client.retryError = null;
        await service.removeMember(groupId, '02' * 32);
        expect(
          client.rotations.last.members.map((m) => m.memberIdHex),
          isNot(contains('01' * 32)),
        );
      },
    );

    test('a group left while waiting is dropped quietly', () async {
      final groupId = await adminGroupWithMembers(3);

      final removal = service.removeMember(groupId, '01' * 32);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await service.leaveGroup(groupId);
      await removal;

      expect(client.retriedRotations, isEmpty);
    });

    test('a restart retry names the stored epoch', () async {
      final groupId = await adminGroupWithMembers(3);
      final members = await without(groupId, '');
      await store(
        groupId,
        7,
        members,
        pending: {
          doubled: [1],
        },
      );

      await service.restorePersistedGroups();
      await pumpEventQueue();

      expect(client.retriedEpochs, [7]);
    });
  });

  group('member changes of one group at the same time', () {
    late _StoringClient storing;
    late MessageSyncService sync;

    setUp(() async {
      await service.stop();
      storing = _StoringClient()
        ..ohRegistrationFactory = client.ohRegistrationFactory;
      final messages = MessageRepository(db);
      final handles = OutboundHandleRepository(db);
      sync = MessageSyncService(
        storing,
        messages,
        handles,
        db,
        groups,
        OutboxService(messages, storing, groups),
      )..start();
      service = GroupService(
        storing,
        groups,
        handles,
        storeWait: const Duration(milliseconds: 100),
      )..start();
    });

    tearDown(() async {
      await sync.stop();
      await storing.disconnect();
    });

    GroupHandshakeEvent accept(String groupId, String id) =>
        GroupHandshakeEvent(
          channelId: 'chan-$id',
          isProposal: false,
          groupIdHex: groupId,
          memberIdHex: id * 64,
          x25519PubHex: 'f' * 64,
          ohId: List.filled(20, 9),
          ohEndpoint: 'localhost:59700',
        );

    Future<Set<String>> storedIds(String groupId) async => {
      for (final m in await groups.getMembers(groupId)) m.memberId[0],
    };

    test('two accepts both end up in the group', () async {
      final groupId = await service.createGroup('Runde', const []);
      final me = (await groups.getGroup(groupId))!.myMemberId[0];

      storing.stateController
        ..add(accept(groupId, 'x'))
        ..add(accept(groupId, 'y'));
      await Future<void>.delayed(const Duration(milliseconds: 500));

      expect(await storedIds(groupId), {me, 'x', 'y'});

      // A removal right after an accept keeps the newcomer.
      storing.stateController.add(accept(groupId, 'z'));
      await service.removeMember(groupId, 'x' * 64);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(await storedIds(groupId), {me, 'y', 'z'});
    });

    /// A group of this device and `x`, stored; later states arrive late.
    Future<(String, String)> groupWithLateStorage() async {
      final groupId = await service.createGroup('Runde', const []);
      final me = (await groups.getGroup(groupId))!.myMemberId[0];
      storing.stateController.add(accept(groupId, 'x'));
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(await storedIds(groupId), {me, 'x'});
      storing.storeDelay = const Duration(milliseconds: 600);
      return (groupId, me);
    }

    test('two accepts keep both when storing takes long', () async {
      final (groupId, me) = await groupWithLateStorage();

      storing.stateController
        ..add(accept(groupId, 'y'))
        ..add(accept(groupId, 'z'));
      await Future<void>.delayed(const Duration(seconds: 1));

      expect(await storedIds(groupId), {me, 'x', 'y', 'z'});
    });

    test('a removal holds when storing takes long', () async {
      final (groupId, me) = await groupWithLateStorage();

      final removal = service.removeMember(groupId, 'x' * 64);
      storing.stateController.add(accept(groupId, 'y'));
      await removal;
      await Future<void>.delayed(const Duration(seconds: 1));

      expect(await storedIds(groupId), {me, 'y'});
    });

    test('a failed rotation does not hold up the next one', () async {
      await service.stop();
      service = GroupService(
        storing,
        groups,
        OutboundHandleRepository(db),
        storeWait: const Duration(minutes: 1),
      )..start();
      final groupId = await service.createGroup('Runde', const []);
      final me = (await groups.getGroup(groupId))!.myMemberId[0];
      storing.failWith = StateError('refused');

      storing.stateController
        ..add(accept(groupId, 'x'))
        ..add(accept(groupId, 'y'));
      await Future<void>.delayed(const Duration(milliseconds: 500));

      expect(await storedIds(groupId), {me, 'y'});
    });

    test('a rotation with unknown outcome brings back no older list', () async {
      final (groupId, me) = await groupWithLateStorage();

      storing.stateController.add(accept(groupId, 'y'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      storing.failWith = WorkerRestartedError();
      storing.stateController
        ..add(accept(groupId, 'z'))
        ..add(accept(groupId, 'w'));
      await Future<void>.delayed(const Duration(seconds: 1));

      expect(await storedIds(groupId), {me, 'x', 'y', 'w'});
    });

    /// A group of this device, `x` and `y`, stored; later states arrive late.
    Future<(String, String)> threeWithLateStorage() async {
      final groupId = await service.createGroup('Runde', const []);
      final me = (await groups.getGroup(groupId))!.myMemberId[0];
      storing.stateController
        ..add(accept(groupId, 'x'))
        ..add(accept(groupId, 'y'));
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(await storedIds(groupId), {me, 'x', 'y'});
      storing.storeDelay = const Duration(milliseconds: 600);
      return (groupId, me);
    }

    /// Lets the duplicate accept of `y` find the late state still missing,
    /// then admits `w` once it is stored.
    Future<void> duplicateThenAccept(String groupId) async {
      storing.stateController.add(accept(groupId, 'y'));
      await Future<void>.delayed(const Duration(seconds: 1));
      storing.stateController.add(accept(groupId, 'w'));
      await Future<void>.delayed(const Duration(seconds: 1));
    }

    test('a removal with unknown outcome holds when stored late', () async {
      final (groupId, me) = await threeWithLateStorage();
      storing.failAfter = TimeoutException('lost');

      await expectLater(
        service.removeMember(groupId, 'x' * 64),
        throwsA(isA<TimeoutException>()),
      );
      await duplicateThenAccept(groupId);

      expect(await storedIds(groupId), {me, 'y', 'w'});
    });

    test('a removal with unknown outcome holds through an early duplicate '
        'accept on a fresh start', () async {
      final (groupId, me) = await threeWithLateStorage();
      // A fresh service knows no certain list yet, as after an app start.
      await service.stop();
      service = GroupService(
        storing,
        groups,
        OutboundHandleRepository(db),
        storeWait: const Duration(milliseconds: 100),
      )..start();
      storing.holdStore = Completer<void>();
      storing.failAfter = TimeoutException('lost');

      await expectLater(
        service.removeMember(groupId, 'x' * 64),
        throwsA(isA<TimeoutException>()),
      );
      // The duplicate waits for the late state in vain and gives up.
      storing.stateController.add(accept(groupId, 'y'));
      await Future<void>.delayed(const Duration(milliseconds: 400));
      storing.stateController.add(accept(groupId, 'w'));
      await Future<void>.delayed(const Duration(milliseconds: 30));
      storing.holdStore!.complete();
      await Future<void>.delayed(const Duration(milliseconds: 700));

      expect(await storedIds(groupId), {me, 'y', 'w'});
    });

    test('an accept with unknown outcome holds when stored late', () async {
      final (groupId, me) = await threeWithLateStorage();
      storing.failAfter = TimeoutException('lost');

      storing.stateController.add(accept(groupId, 'z'));
      await duplicateThenAccept(groupId);

      expect(await storedIds(groupId), {me, 'x', 'y', 'z', 'w'});
    });

    test('the first of two unknown outcomes holds when stored late', () async {
      final (groupId, me) = await threeWithLateStorage();
      storing.failAfter = TimeoutException('lost');

      await expectLater(
        service.removeMember(groupId, 'x' * 64),
        throwsA(isA<TimeoutException>()),
      );
      storing.failWith = TimeoutException('lost');
      storing.stateController.add(accept(groupId, 'z'));
      await Future<void>.delayed(const Duration(seconds: 1));
      storing.stateController.add(accept(groupId, 'w'));
      await Future<void>.delayed(const Duration(seconds: 1));

      expect(await storedIds(groupId), {me, 'y', 'w'});
    });

    test(
      'after a rotation with unknown outcome the stored list counts',
      () async {
        for (final error in [
          TimeoutException('lost'),
          WorkerRestartedError(),
        ]) {
          final groupId = await service.createGroup('Runde', const []);
          final me = (await groups.getGroup(groupId))!.myMemberId[0];
          storing.failWith = error;

          storing.stateController
            ..add(accept(groupId, 'x'))
            ..add(accept(groupId, 'y'));
          await Future<void>.delayed(const Duration(milliseconds: 500));

          expect(await storedIds(groupId), {me, 'y'}, reason: '$error');
        }
      },
    );
  });

  test('group state updates from the client are persisted wholesale', () async {
    final groupId = await service.createGroup('Runde', const []);

    // GroupStateUpdates are consumed by the MessageSyncService.
    final messages = MessageRepository(db);
    final sync = MessageSyncService(
      client,
      messages,
      OutboundHandleRepository(db),
      db,
      groups,
      OutboxService(messages, client, groups),
    );
    sync.start();
    client.stateController.add(
      GroupStateUpdate(
        groupId: groupId,
        label: 'Neuer Name',
        keyEpoch: 3,
        members: const [],
        cryptoStateJson: '{"v":1}',
        pendingItems: const [],
        pendingRotations: const {},
      ),
    );
    await pumpEventQueue();

    final row = await groups.getGroup(groupId);
    expect(row!.label, 'Neuer Name');
    expect(row.keyEpoch, 3);
    expect(row.cryptoState, '{"v":1}');

    // Restore rebuilds the registration from the persisted rows.
    final registration = await groups.toRegistration(row);
    expect(registration.keyEpoch, 3);
    expect(registration.cryptoStateJson, '{"v":1}');
    await sync.stop();
  });

  group('invites that do not go out', () {
    test('are each named to the caller and all sent later', () async {
      final bob = await insertCounterpartChannel('Bob');
      final carol = await insertContact(1);
      client.handshakeError = StateError('no route');
      final notSent = <(String, bool)>[];

      await service.createGroup(
        'Runde',
        [bob, carol],
        onInviteNotSent: (channel, {required retried}) =>
            notSent.add((channel.id, retried)),
      );
      expect(notSent, [(bob.id, true), (carol.id, true)]);

      client.handshakeError = null;
      await service.retryUnsentInvites();
      expect(client.sentHandshakes.map((h) => h.channelId), [bob.id, carol.id]);
      expect(await groups.getUnsentInvites(), isEmpty);
    });

    test('are not retried when too large', () async {
      client.handshakeError = DepositException(DepositStatus.badRequest);
      final notSent = <bool>[];

      await service.createGroup(
        'Runde',
        [await insertContact(1)],
        onInviteNotSent: (channel, {required retried}) => notSent.add(retried),
      );

      expect(notSent, [false]);
      expect(await groups.getUnsentInvites(), isEmpty);
    });

    test('are sent again by the running timer', () async {
      final timed = GroupService(
        client,
        groups,
        OutboundHandleRepository(db),
        retryInterval: const Duration(milliseconds: 20),
      );
      addTearDown(timed.stop);
      client.handshakeError = StateError('no route');
      await timed.createGroup('Runde', [await insertContact(1)]);
      client.handshakeError = null;

      timed.start();
      await Future<void>.delayed(const Duration(milliseconds: 200));

      expect(client.sentHandshakes, hasLength(1));
    });

    test('are dropped with their group', () async {
      client.handshakeError = StateError('no route');
      final groupId = await service.createGroup('Runde', [
        await insertContact(1),
      ]);
      expect(await groups.getUnsentInvites(), hasLength(1));

      await service.leaveGroup(groupId);
      await service.retryUnsentInvites();

      expect(await groups.getUnsentInvites(), isEmpty);
    });
  });

  test('a member change that waited while the group was left rotates '
      'nothing', () async {
    await service.stop();
    service = GroupService(
      client,
      groups,
      OutboundHandleRepository(db),
      storeWait: const Duration(seconds: 1),
    )..start();
    final groupId = await adminGroupWithMembers(3);
    // The removal is never stored, so the next change waits for its list.
    await service.removeMember(groupId, '01' * 32);
    client.rotations.clear();

    client.stateController.add(joinAccept(groupId));
    await Future<void>.delayed(const Duration(milliseconds: 400));
    await service.leaveGroup(groupId);
    // Queued behind the join: done when the join is.
    await expectLater(
      service.removeMember(groupId, '02' * 32),
      throwsA(isA<StateError>()),
    );

    expect(client.rotations, isEmpty);
  });

  test('leaving unregisters the group, gives up its mailbox and a new invite '
      'works', () async {
    final handles = OutboundHandleRepository(db);
    final leaving = GroupService(client, groups, handles);
    final groupId = 'c' * 64;
    Future<void> invitedAndAccepted() async {
      await groups.insertInvite(
        groupId: groupId,
        groupName: 'Runde',
        adminMemberId: 'b' * 64,
        conversationId: 'chan-1',
      );
      await leaving.acceptInvite(groupId);
    }

    await invitedAndAccepted();
    final first = client.registeredGroups.single.myMemberIdHex;
    final mailbox = await handles.toRegistration(
      (await handles.getAllByConversationId(groupId)).single,
    );

    await leaving.leaveGroup(groupId);

    expect(client.unregisteredGroups, [groupId]);
    expect(await handles.getValidAndRecentlyExpired(), isEmpty);
    // An update that was still on its way stores nothing.
    await handles.replaceAllForConversation(groupId, [mailbox]);
    expect(await handles.getValidAndRecentlyExpired(), isEmpty);

    await invitedAndAccepted();
    expect(client.registeredGroups.last.myMemberIdHex, isNot(first));
    expect(await handles.getAllByConversationId(groupId), hasLength(1));
  });

  for (final admission in [true, false]) {
    test('${admission ? 'an admission' : 'a removal'} that waited while the '
        'group was left and joined again rotates nothing', () async {
      await service.stop();
      service = GroupService(
        client,
        groups,
        OutboundHandleRepository(db),
        storeWait: const Duration(seconds: 1),
      )..start();
      final groupId = await adminGroupWithMembers(3);
      // The removal is never stored, so the next change waits for its list.
      await service.removeMember(groupId, '01' * 32);
      client.rotations.clear();

      Future<void>? removal;
      if (admission) {
        client.stateController.add(joinAccept(groupId));
      } else {
        removal = service.removeMember(groupId, '02' * 32);
      }
      await Future<void>.delayed(const Duration(milliseconds: 400));
      await service.leaveGroup(groupId);
      await groups.insertGroup(
        groupId: groupId,
        label: 'Runde',
        isAdmin: false,
        myMemberId: 'a' * 64,
        mySignSeed: 'b' * 64,
        myX25519Priv: 'c' * 64,
        keyEpoch: 0,
        members: const [],
      );
      // An admission is queued ahead of this one.
      removal ??= expectLater(
        service.removeMember(groupId, '02' * 32),
        throwsStateError,
      );
      await removal;

      expect(client.rotations, isEmpty);
    });
  }

  test('a rename waits for the rotation that is running', () async {
    await service.stop();
    service = GroupService(
      client,
      groups,
      OutboundHandleRepository(db),
      storeWait: const Duration(seconds: 10),
    )..start();
    final groupId = await adminGroupWithMembers(3);
    final remaining = [
      for (final row in await groups.getMembers(groupId))
        if (row.memberId != '01' * 32) GroupRepository.memberToInfo(row),
    ];

    final removal = service.removeMember(groupId, '01' * 32);
    while (client.rotations.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    final rename = service.renameGroup(groupId, 'Neu');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(client.sentInfoUpdates, isEmpty);

    await groups.applyStateUpdate(
      GroupStateUpdate(
        groupId: groupId,
        label: 'Runde',
        keyEpoch: 4,
        members: remaining,
        cryptoStateJson: '{"v":1}',
        pendingItems: const [],
        pendingRotations: const {},
      ),
    );
    await removal;
    await rename;

    expect(client.sentInfoUpdates, [(groupId: groupId, label: 'Neu')]);
  });

  test('a rename that waited while the group was left sends nothing', () async {
    await service.stop();
    service = GroupService(
      client,
      groups,
      OutboundHandleRepository(db),
      storeWait: const Duration(seconds: 2),
    )..start();
    final groupId = await adminGroupWithMembers(3);

    // The removal is never stored, so it runs for the whole storeWait.
    final removal = service.removeMember(groupId, '01' * 32);
    while (client.rotations.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    final rename = service.renameGroup(groupId, 'Neu');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await service.leaveGroup(groupId);
    await removal;
    await rename;

    expect(client.sentInfoUpdates, isEmpty);
  });

  test('group names are limited to 64 characters', () async {
    await expectLater(
      service.createGroup('x' * 65, const []),
      throwsArgumentError,
    );
    expect(client.registeredGroups, isEmpty);

    final groupId = await service.createGroup('x' * 64, const []);
    await expectLater(
      service.renameGroup(groupId, 'y' * 65),
      throwsArgumentError,
    );
    expect(client.sentInfoUpdates, isEmpty);
  });

  test('group names are limited to 128 bytes', () async {
    // 33 emoji are 132 bytes, 32 are 128.
    await expectLater(
      service.createGroup('\u{1F600}' * 33, const []),
      throwsArgumentError,
    );
    expect(client.registeredGroups, isEmpty);

    final groupId = await service.createGroup('\u{1F600}' * 32, const []);
    await expectLater(
      service.renameGroup(groupId, '\u{6F22}' * 43),
      throwsArgumentError,
    );
    expect(client.sentInfoUpdates, isEmpty);
  });

  Future<void> insertInvite() => groups.insertInvite(
    groupId: 'c' * 64,
    groupName: 'Runde',
    adminMemberId: 'b' * 64,
    conversationId: 'chan-1',
  );

  test('accepting again uses the mailbox that is valid now', () async {
    await insertInvite();
    client.handshakeError = StateError('no route');
    await expectLater(service.acceptInvite('c' * 64), throwsStateError);

    // The first mailbox is gone, the next registration gives another one.
    await db.delete(db.outboundHandles).go();
    client.ohRegistrationFactory = (channelId) async => OHRegistration(
      ohId: List.filled(20, 8),
      keypair: await OHKeypair.generate(),
      expiresAtMs: DateTime.now()
          .add(const Duration(days: 7))
          .millisecondsSinceEpoch,
      channelId: channelId,
      serverEndpoint: 'localhost:59561',
    );
    client.handshakeError = null;
    await service.acceptInvite('c' * 64);

    final accept = GroupHandshake.decode(
      client.sentHandshakes.single.handshake,
    );
    expect(accept.acceptOhEndpoint, 'localhost:59561');
    final row = (await groups.getGroup('c' * 64))!;
    final me = (await groups.getMembers(
      'c' * 64,
    )).singleWhere((m) => m.memberId == row.myMemberId);
    expect(me.ohId, '08' * 20);
    expect(me.ohEndpoint, 'localhost:59561');
  });

  test('a second accept while one is running is ignored', () async {
    await insertInvite();

    await Future.wait([
      service.acceptInvite('c' * 64),
      service.acceptInvite('c' * 64),
    ]);

    expect(client.sentHandshakes, hasLength(1));
  });

  test('dismissing an invite leaves an own or keyed group alone', () async {
    final own = await service.createGroup('Runde', const []);
    await service.dismissInvite(own);
    expect(await groups.getGroup(own), isNotNull);

    await insertInvite();
    client.handshakeError = StateError('no route');
    await expectLater(service.acceptInvite('c' * 64), throwsStateError);
    await groups.applyStateUpdate(
      GroupStateUpdate(
        groupId: 'c' * 64,
        label: 'Runde',
        keyEpoch: 1,
        members: const [],
        cryptoStateJson: '{}',
        pendingItems: const [],
        pendingRotations: const {},
      ),
    );
    await service.dismissInvite('c' * 64);
    expect(await groups.getGroup('c' * 64), isNotNull);
  });
}

/// Publishes the state of every rotation, as the real client does.
class _StoringClient extends FakeRedPandaClient {
  /// Thrown by the next rotation that adds someone.
  Object? failWith;

  /// Thrown by the next rotation, which still takes place.
  Object? failAfter;
  Duration storeDelay = Duration.zero;

  /// When set, the state of a rotation is published once this completes.
  Completer<void>? holdStore;
  int _epoch = 0;

  @override
  Future<void> rotateGroupKey(
    String groupId, {
    required List<GroupMemberInfo> members,
    String? label,
  }) async {
    final error = failWith;
    if (error != null && members.length > 1) {
      failWith = null;
      throw error;
    }
    await super.rotateGroupKey(groupId, members: members, label: label);
    final update = GroupStateUpdate(
      groupId: groupId,
      label: label ?? 'Runde',
      keyEpoch: ++_epoch,
      members: members,
      cryptoStateJson: '{"v":1}',
      pendingItems: const [],
      pendingRotations: const {},
    );
    final hold = holdStore;
    if (hold != null) {
      unawaited(hold.future.then((_) => stateController.add(update)));
    } else if (storeDelay == Duration.zero) {
      stateController.add(update);
    } else {
      Timer(storeDelay, () => stateController.add(update));
    }
    final late = failAfter;
    if (late != null) {
      failAfter = null;
      throw late;
    }
  }
}
