import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/repositories/message_repository.dart';
import 'package:redpanda/repositories/outbound_handle_repository.dart';
import 'package:redpanda/services/group_service.dart';
import 'package:redpanda/services/outbox_service.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/test_database.dart';

/// T250: what leaving a group does to the rows of that group.
void main() {
  final groupId = 'c' * 64;

  late AppDatabase db;
  late FakeRedPandaClient client;
  late GroupRepository groups;
  late MessageRepository messages;
  late OutboundHandleRepository handles;
  late GroupService service;
  late OutboxService outbox;

  Future<OHRegistration> registration(String? channelId) async =>
      OHRegistration(
        ohId: List.filled(20, 7),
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
  });

  tearDown(() async {
    await outbox.dispose();
    await client.disconnect();
    await db.close();
  });

  Future<void> insertGroup(String id) => groups.insertGroup(
    groupId: id,
    label: 'Runde',
    isAdmin: false,
    myMemberId: 'a' * 64,
    mySignSeed: 'b' * 64,
    myX25519Priv: 'c' * 64,
    keyEpoch: 1,
    members: [
      for (final id in ['a' * 64, 'd' * 64])
        GroupMemberInfo(
          memberIdHex: id,
          displayName: id[0],
          x25519PubHex: 'e' * 64,
          role: GroupMemberInfo.roleMember,
        ),
    ],
  );

  Future<int> outgoing(int status, {String? messageId}) async {
    final id = await messages.insertOutgoing(
      conversationId: groupId,
      content: 'x',
      messageId: messageId,
    );
    await (db.update(db.messages)..where((t) => t.id.equals(id))).write(
      MessagesCompanion(status: Value(status)),
    );
    return id;
  }

  Future<int> statusOf(int id) async => (await messages.getMessage(id))!.status;

  test('after leaving nothing is left to send when joining again', () async {
    await insertGroup(groupId);
    await outgoing(MessageStatus.pending);
    await outgoing(MessageStatus.sent);

    await service.leaveGroup(groupId);
    await insertGroup(groupId);
    await outbox.runPass(ignoreBackoff: true);

    expect(await db.select(db.messages).get(), isEmpty);
    expect(client.sentGroupMessages, isEmpty);
  });

  for (final succeeds in [true, false]) {
    test('a send under way that ${succeeds ? 'succeeds' : 'fails'} after '
        'leaving does not bring the message back', () async {
      await insertGroup(groupId);
      await outgoing(MessageStatus.pending);
      final started = Completer<void>();
      final release = Completer<void>();
      client.beforeSend = () {
        started.complete();
        return release.future;
      };
      if (!succeeds) client.groupSendError = StateError('left');

      final pass = outbox.runPass();
      await started.future;
      await service.leaveGroup(groupId);
      release.complete();
      await pass;

      expect(await db.select(db.messages).get(), isEmpty);
    });
  }

  test('a failed leave keeps the mailbox and stores again', () async {
    final oh = await registration(groupId);
    await handles.save(oh);

    await expectLater(
      handles.forgetConversation(
        groupId,
        alsoDelete: () async => throw StateError('no'),
      ),
      throwsStateError,
    );
    expect(await handles.getAllByConversationId(groupId), hasLength(1));

    await handles.replaceAllForConversation(groupId, []);
    expect(await handles.getAllByConversationId(groupId), isEmpty);
  });

  test('a mailbox asked for before leaving is not handed out', () async {
    final answer = Completer<OHRegistration>();
    client.ohRegistrationFactory = (_) => answer.future;

    final descriptor = handles.ensureOwnDescriptor(client, groupId);
    await pumpEventQueue();
    await handles.forgetConversation(groupId);
    answer.complete(await registration(groupId));

    expect(await descriptor, isNull);
    expect(await handles.getAllByConversationId(groupId), isEmpty);
  });

  Future<void> insertInvite() => groups.insertInvite(
    groupId: groupId,
    groupName: 'Runde',
    adminMemberId: 'b' * 64,
    conversationId: 'chan-1',
  );

  test(
    'dismissing an invite gives up a mailbox left without a group',
    () async {
      await insertInvite();
      await handles.save(await registration(groupId));

      await service.dismissInvite(groupId);

      expect(await handles.getAllByConversationId(groupId), isEmpty);
      expect(client.unregisteredGroups, [groupId]);
    },
  );

  Future<void> insertChannel() => db
      .into(db.channels)
      .insert(
        ChannelsCompanion.insert(
          conversationId: groupId,
          label: 'Bob',
          encryptionKey: '01' * 32,
          authPublicKey: '02' * 32,
        ),
      );

  test('dismissing an invite never touches a 1:1 channel', () async {
    await insertChannel();
    await insertInvite();
    await handles.save(await registration(groupId));

    await service.dismissInvite(groupId);

    expect(await handles.getAllByConversationId(groupId), hasLength(1));
    expect(client.unregisteredGroups, isEmpty);
  });

  test('an invite naming a 1:1 channel as its group is not stored', () async {
    await insertChannel();
    // the 1:1 chat the proposals arrive over
    await db
        .into(db.channels)
        .insert(
          ChannelsCompanion.insert(
            conversationId: 'chan-1',
            label: 'Ben',
            encryptionKey: '01' * 32,
            authPublicKey: '02' * 32,
          ),
        );
    service.start();
    addTearDown(service.stop);

    for (final id in [groupId, 'd' * 64]) {
      client.stateController.add(
        GroupHandshakeEvent(
          channelId: 'chan-1',
          isProposal: true,
          groupIdHex: id,
          adminMemberIdHex: 'b' * 64,
        ),
      );
    }
    await pumpEventQueue();

    expect((await db.select(db.groupInvites).get()).map((i) => i.groupId), [
      'd' * 64,
    ]);
  });

  test('an invite naming a 1:1 channel as its group is not accepted', () async {
    await insertChannel();
    await insertInvite();

    await expectLater(service.acceptInvite(groupId), throwsStateError);

    expect(await groups.getGroup(groupId), isNull);
    expect(client.registeredGroups, isEmpty);
    expect(client.sentHandshakes, isEmpty);
  });

  for (final dismiss in [true, false]) {
    test('${dismiss ? 'dismissing' : 'leaving'} a group stored under the id of '
        'a 1:1 channel removes only the group', () async {
      await insertChannel();
      await insertInvite();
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
      await handles.save(await registration(groupId));
      final id = await outgoing(MessageStatus.sent);

      await (dismiss
          ? service.dismissInvite(groupId)
          : service.leaveGroup(groupId));

      expect(await groups.getGroup(groupId), isNull);
      expect(client.unregisteredGroups, [groupId]);
      expect(await handles.getAllByConversationId(groupId), hasLength(1));
      expect(await statusOf(id), MessageStatus.sent);
    });
  }

  test('a failed second leave keeps what the first one gave up', () async {
    await handles.forgetConversation(groupId);
    await expectLater(
      handles.forgetConversation(
        groupId,
        alsoDelete: () async => throw StateError('no'),
      ),
      throwsStateError,
    );

    await handles.save(await registration(groupId));

    expect(await handles.getAllByConversationId(groupId), isEmpty);
  });

  test('a group joined anew while the groups are restored is not registered '
      'with its old identity', () async {
    final other = 'd' * 64;
    await insertGroup(groupId);
    await insertGroup(other);
    final leaving = _LeaveWhileRestoring(db);
    service = GroupService(client, leaving, handles);
    leaving.leave = () async {
      await service.leaveGroup(other);
      await groups.insertGroup(
        groupId: other,
        label: 'Runde',
        isAdmin: false,
        myMemberId: 'e' * 64,
        mySignSeed: 'b' * 64,
        myX25519Priv: 'c' * 64,
        keyEpoch: 0,
        members: const [],
      );
    };

    await service.restorePersistedGroups();

    expect(client.registeredGroups.map((g) => g.groupId), [groupId]);
  });

  test(
    'a group left while the groups are restored is not registered',
    () async {
      final other = 'd' * 64;
      await insertGroup(groupId);
      await insertGroup(other);
      final leaving = _LeaveWhileRestoring(db);
      service = GroupService(client, leaving, handles);
      leaving.leave = () => service.leaveGroup(other);

      await service.restorePersistedGroups();

      expect(client.registeredGroups.map((g) => g.groupId), [groupId]);
    },
  );

  test('an ack for a left group stores no receipt', () async {
    await outbox.onChannelAck(
      ChannelAckUpdate(
        channelId: groupId,
        messageIdHex: '01',
        memberIdHex: 'b' * 64,
      ),
    );
    await outbox.onRoutingAck(
      RoutingAckUpdate.ack(
        channelId: groupId,
        messageIdHex: '01',
        status: RoutingAck.statusStored,
        latencyMs: 1,
        memberIdHex: 'b' * 64,
      ),
    );

    expect(await db.select(db.messageReceipts).get(), isEmpty);
  });
}

/// Runs [leave] while the first group is read for the restore.
class _LeaveWhileRestoring extends GroupRepository {
  _LeaveWhileRestoring(super.db);

  Future<void> Function()? leave;

  @override
  Future<GroupRegistration> toRegistration(GroupChannelRow row) async {
    final run = leave;
    leave = null;
    await run?.call();
    return super.toRegistration(row);
  }
}
