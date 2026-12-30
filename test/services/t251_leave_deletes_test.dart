import 'dart:async';
import 'dart:typed_data';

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

/// T251: leaving a group removes what is stored for it.
void main() {
  final groupId = 'c' * 64;
  final otherGroup = 'd' * 64;
  final chat = 'e' * 64;

  late AppDatabase db;
  late FakeRedPandaClient client;
  late GroupRepository groups;
  late MessageRepository messages;
  late OutboundHandleRepository handles;
  late GroupService service;
  late OutboxService outbox;
  late MessageSyncService sync;
  var nextOh = 0;

  Future<OHRegistration> registration(String? channelId) async =>
      OHRegistration(
        ohId: List.filled(20, ++nextOh),
        keypair: await OHKeypair.generate(),
        expiresAtMs: DateTime.now()
            .add(const Duration(days: 7))
            .millisecondsSinceEpoch,
        channelId: channelId,
        serverEndpoint: 'localhost:59558',
      );

  setUp(() {
    db = createTestDatabase();
    client = FakeRedPandaClient()..ohRegistrationFactory = registration;
    groups = GroupRepository(db);
    messages = MessageRepository(db);
    handles = OutboundHandleRepository(db);
    service = GroupService(client, groups, handles);
    outbox = OutboxService(messages, client, groups);
    sync = MessageSyncService(client, messages, handles, db, groups, outbox);
  });

  tearDown(() async {
    await outbox.dispose();
    await client.disconnect();
    await db.close();
  });

  Future<void> insertGroup(String id, {int keyEpoch = 1}) {
    client.groupIds.add(id);
    return groups.insertGroup(
      groupId: id,
      label: 'Runde',
      isAdmin: false,
      myMemberId: 'a' * 64,
      mySignSeed: 'b' * 64,
      myX25519Priv: 'c' * 64,
      keyEpoch: keyEpoch,
      members: [
        GroupMemberInfo(
          memberIdHex: 'a' * 64,
          displayName: 'Me',
          x25519PubHex: '',
          role: GroupMemberInfo.roleMember,
        ),
        GroupMemberInfo(
          memberIdHex: 'd' * 64,
          displayName: 'Other',
          x25519PubHex: '',
          role: GroupMemberInfo.roleMember,
        ),
      ],
    );
  }

  Future<void> insertChannel(String id) => db
      .into(db.channels)
      .insert(
        ChannelsCompanion.insert(
          conversationId: id,
          label: 'Bob',
          encryptionKey: '01' * 32,
          authPublicKey: '02' * 32,
        ),
      );

  Future<void> insertInvite(String id) => groups.insertInvite(
    groupId: id,
    groupName: 'Runde',
    adminMemberId: 'b' * 64,
    conversationId: chat,
  );

  Future<void> incoming(String conversationId, {String? sender}) =>
      sync.handleIncomingMessage(
        DecryptedMessage(
          id: (++nextOh).toRadixString(16).padLeft(32, '0'),
          body: const MessageBody(text: 'in'),
          receivedAtMs: 1000,
          channelId: conversationId,
          senderMemberIdHex: sender,
        ),
      );

  /// Messages in every state, a receipt, a buffered item and a mailbox.
  Future<void> fill(String id, {bool group = true}) async {
    for (final status in MessageStatus.all) {
      final row = await messages.insertOutgoing(
        conversationId: id,
        body: const MessageBody(text: 'out'),
        messageId: '$status'.padLeft(32, 'f'),
      );
      await (db.update(db.messages)..where((t) => t.id.equals(row))).write(
        MessagesCompanion(status: Value(status)),
      );
    }
    if (group) {
      await groups.markReceipt(
        conversationId: id,
        messageId: '01',
        memberId: 'b' * 64,
        routed: true,
      );
      await db
          .into(db.groupPendingItems)
          .insert(
            GroupPendingItemsCompanion.insert(
              groupId: id,
              payload: Uint8List(3),
              receivedAt: DateTime(2026),
            ),
          );
    }
    await handles.save(await registration(id));
  }

  /// Every row kept under [id].
  Future<List<Object>> rowsOf(String id) async => [
    ...await (db.select(
      db.messages,
    )..where((t) => t.conversationId.equals(id))).get(),
    ...await (db.select(
      db.messageReceipts,
    )..where((t) => t.conversationId.equals(id))).get(),
    ...await (db.select(
      db.groupPendingItems,
    )..where((t) => t.groupId.equals(id))).get(),
    ...await groups.getMembers(id),
    ...await (db.select(
      db.groupChannels,
    )..where((t) => t.groupId.equals(id))).get(),
    ...await (db.select(
      db.groupInvites,
    )..where((t) => t.groupId.equals(id))).get(),
    ...await handles.getAllByConversationId(id),
  ];

  Future<void> twoGroupsAndAChannel() async {
    await insertGroup(groupId);
    await insertGroup(otherGroup);
    await insertChannel(chat);
    await insertInvite(groupId);
    await fill(groupId);
    await fill(otherGroup);
    await fill(chat, group: false);
  }

  test('leaving removes everything of that group and nothing else', () async {
    await twoGroupsAndAChannel();
    final other = await rowsOf(otherGroup);
    final channel = await rowsOf(chat);

    await service.leaveGroup(groupId);

    expect(await rowsOf(groupId), isEmpty);
    expect(await rowsOf(otherGroup), other);
    expect(await rowsOf(chat), channel);
  });

  test('a leave that fails half way keeps everything', () async {
    await twoGroupsAndAChannel();
    final before = await rowsOf(groupId);
    await db.customStatement(
      'CREATE TRIGGER stop BEFORE DELETE ON group_channels '
      "BEGIN SELECT RAISE(ABORT, 'stop'); END",
    );

    await expectLater(service.leaveGroup(groupId), throwsA(anything));

    expect(await rowsOf(groupId), before);
    expect(client.unregisteredGroups, isEmpty);
  });

  test('what arrives late for a left group is not stored', () async {
    await insertGroup(groupId);
    await service.leaveGroup(groupId);

    await incoming(groupId, sender: 'b' * 64);
    await groups.markReceipt(
      conversationId: groupId,
      messageId: '01',
      memberId: 'b' * 64,
      delivered: true,
    );

    expect(await rowsOf(groupId), isEmpty);
  });

  test(
    'after joining again and on a 1:1 channel messages are stored',
    () async {
      await insertGroup(groupId);
      await service.leaveGroup(groupId);
      await insertGroup(groupId);
      await insertChannel(chat);

      await incoming(groupId, sender: 'b' * 64);
      await incoming(chat);
      await outbox.enqueue(
        conversationId: groupId,
        body: const MessageBody(text: 'again'),
      );
      await outbox.settled;

      expect(await db.select(db.messages).get(), hasLength(3));
      expect(client.sentGroupMessages, hasLength(1));
    },
  );

  test('dismissing an unfinished join without messages removes it', () async {
    await insertInvite(groupId);
    await insertGroup(groupId, keyEpoch: 0);
    await handles.save(await registration(groupId));

    await service.dismissInvite(groupId);

    expect(await rowsOf(groupId), isEmpty);
    expect(client.unregisteredGroups, [groupId]);
  });

  test('dismissing an invite keeps a group that has messages', () async {
    await insertGroup(groupId, keyEpoch: 0);
    await fill(groupId);
    final before = await rowsOf(groupId);
    await insertInvite(groupId);

    await service.dismissInvite(groupId);

    expect(await rowsOf(groupId), before);
    expect(client.unregisteredGroups, isEmpty);
  });

  test('dismissing an invite keeps a group that has its key', () async {
    await insertGroup(groupId);
    await handles.save(await registration(groupId));
    final before = await rowsOf(groupId);
    await insertInvite(groupId);

    await service.dismissInvite(groupId);

    expect(await rowsOf(groupId), before);
    expect(client.unregisteredGroups, isEmpty);
  });

  test('a channel added while leaving keeps what is its own', () async {
    await insertGroup(groupId);
    // A mailbox of its own instance, as if stored by the channel setup.
    final mailbox = await registration(groupId);

    final leaving = service.leaveGroup(groupId);
    final added = db.transaction(() async {
      await insertChannel(groupId);
      await messages.insertOutgoing(
        conversationId: groupId,
        body: const MessageBody(text: 'new'),
      );
      await OutboundHandleRepository(db).save(mailbox);
    });
    await Future.wait([leaving, added]);

    expect(await db.select(db.messages).get(), hasLength(1));
    expect(await handles.getAllByConversationId(groupId), hasLength(1));
  });

  test('dismissing an invite without a group removes no messages', () async {
    await messages.insertOutgoing(
      conversationId: groupId,
      body: const MessageBody(text: 'old'),
    );
    await insertInvite(groupId);

    await service.dismissInvite(groupId);

    expect(await db.select(db.messages).get(), hasLength(1));
    expect(await db.select(db.groupInvites).get(), isEmpty);
  });

  for (final keyEpoch in [1, 0]) {
    for (final replaces in [true, false]) {
      test('a mailbox ${replaces ? 'replaced' : 'saved'} while dismissing an '
          'invite keeps the group (epoch $keyEpoch) is stored', () async {
        await insertGroup(groupId, keyEpoch: keyEpoch);
        await incoming(groupId, sender: 'b' * 64);
        await insertInvite(groupId);
        final mailbox = await registration(groupId);

        final dismissing = service.dismissInvite(groupId);
        final storing = replaces
            ? handles.replaceAllForConversation(groupId, [mailbox])
            : handles.save(mailbox);
        await Future.wait([dismissing, storing]);

        expect(await handles.getAllByConversationId(groupId), hasLength(1));
      });
    }
  }

  test('a mailbox replaced while leaving a group under the id of a 1:1 channel '
      'is stored', () async {
    await insertChannel(groupId);
    await insertGroup(groupId);
    final mailbox = await registration(groupId);

    final leaving = service.leaveGroup(groupId);
    final storing = handles.replaceAllForConversation(groupId, [mailbox]);
    await Future.wait([leaving, storing]);

    expect(await handles.getAllByConversationId(groupId), hasLength(1));
  });

  for (final replaces in [true, false]) {
    test('a mailbox ${replaces ? 'replaced' : 'saved'} while leaving does not '
        'stay', () async {
      await insertGroup(groupId);
      final mailbox = await registration(groupId);

      final leaving = service.leaveGroup(groupId);
      final storing = replaces
          ? handles.replaceAllForConversation(groupId, [mailbox])
          : handles.save(mailbox);
      await Future.wait([leaving, storing]);

      expect(await handles.getAllByConversationId(groupId), isEmpty);
    });
  }

  test('a dismiss that keeps the group does not undo a leave', () async {
    await insertGroup(groupId);
    await insertInvite(groupId);

    await Future.wait([
      service.dismissInvite(groupId),
      service.leaveGroup(groupId),
    ]);
    await handles.save(await registration(groupId));

    expect(await handles.getAllByConversationId(groupId), isEmpty);
  });

  test('after a failed deletion of the mailbox saving works', () async {
    await handles.save(await registration(groupId));
    await db.customStatement(
      'CREATE TRIGGER stop BEFORE DELETE ON outbound_handles '
      "BEGIN SELECT RAISE(ABORT, 'stop'); END",
    );

    await expectLater(handles.forgetConversation(groupId), throwsA(anything));
    await handles.save(await registration(groupId));

    expect(await handles.getAllByConversationId(groupId), hasLength(2));
  });

  test('after joining again a mailbox is stored', () async {
    await insertGroup(groupId);
    await service.leaveGroup(groupId);

    await handles.ensureOwnDescriptor(client, groupId);

    expect(await handles.getAllByConversationId(groupId), hasLength(1));
  });

  test('an accept whose mailbox is given up while it is stored sends no '
      'answer', () async {
    await insertInvite(groupId);
    await insertGroup(groupId, keyEpoch: 0);
    final asked = Completer<void>();
    final registered = Completer<void>();
    client.ohRegistrationFactory = (channelId) async {
      asked.complete();
      await registered.future;
      return registration(channelId);
    };

    final accepting = expectLater(
      service.acceptInvite(groupId),
      throwsStateError,
    );
    await asked.future;
    final forgetting = handles.forgetConversation(
      groupId,
      alsoDelete: () async {
        // The mailbox arrives while this transaction is open: its save waits
        // for it to end.
        registered.complete();
        await Future<void>.delayed(const Duration(milliseconds: 50));
        return true;
      },
    );
    await Future.wait([accepting, forgetting]);

    expect(client.sentHandshakes, isEmpty);
    expect(await handles.getAllByConversationId(groupId), isEmpty);
  });

  group('at start', () {
    final orphan = 'f' * 64;

    /// A mailbox as an earlier run of the app left it.
    Future<void> stored(String? id) async =>
        OutboundHandleRepository(db).save(await registration(id));

    Future<List<String?>> mailboxes() async => [
      for (final row in await db.select(db.outboundHandles).get())
        row.conversationId,
    ];

    test('a mailbox of nothing this device has is given up', () async {
      await insertChannel(chat);
      await insertGroup(groupId);
      await insertInvite(otherGroup);
      for (final id in [chat, groupId, otherGroup, orphan, null, 'self-test']) {
        await stored(id);
      }

      await sync.restorePersistedState();

      final kept = [chat, groupId, otherGroup, null, 'self-test'];
      expect(await mailboxes(), kept);
      expect(client.restoredHandles.map((h) => h.channelId), kept);
    });

    test('a mailbox asked for in this run stays', () async {
      // A new group has its mailbox before its row.
      await handles.ensureOwnDescriptor(client, orphan);

      await sync.restorePersistedState();

      expect(await mailboxes(), [orphan]);
    });

    test('a failing clean-up does not stop the restore', () async {
      await insertChannel(chat);
      await stored(chat);
      await stored(orphan);
      await db.customStatement(
        'CREATE TRIGGER stop BEFORE DELETE ON outbound_handles '
        "BEGIN SELECT RAISE(ABORT, 'stop'); END",
      );

      await sync.restorePersistedState();

      expect(await mailboxes(), [chat, orphan]);
      expect(client.restoredHandles, hasLength(2));
      expect(client.channelKeys, contains(chat));
    });
  });
}
