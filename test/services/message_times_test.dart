// When an own message reached the mailbox and the contact, by the own clock:
// written with the change of the state, and only with a change.

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/repositories/message_repository.dart';
import 'package:redpanda/repositories/sign_repository.dart';
import 'package:redpanda/services/outbox_service.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/test_database.dart';

void main() {
  const chat = 'chat';
  const id = '00112233445566778899aabbccddeeff';
  final groupId = 'ab' * 32;
  final me = 'aa' * 32;
  final bob = 'bb' * 32;
  final carol = 'cc' * 32;

  late AppDatabase db;
  late FakeRedPandaClient client;
  late MessageRepository messages;
  late GroupRepository groups;
  late OutboxService outbox;
  var now = DateTime(2026, 12, 30, 12);

  setUp(() {
    now = DateTime(2026, 12, 30, 12);
    db = createTestDatabase();
    client = FakeRedPandaClient();
    messages = MessageRepository(db, now: () => now);
    groups = GroupRepository(db);
    outbox = OutboxService(messages, client, groups);
  });

  tearDown(() async {
    await outbox.dispose();
    await client.disconnect();
    await db.close();
  });

  void later() => now = now.add(const Duration(minutes: 1));
  DateTime minute(int m) => DateTime(2026, 12, 30, 12, m);

  Future<int> write(String conversation, {bool sent = true}) async {
    final row = await messages.insertOutgoing(
      conversationId: conversation,
      body: const MessageBody(text: 'hi'),
      messageId: id,
    );
    if (sent) await messages.markSent(row);
    return row;
  }

  Future<Message> row() => db.select(db.messages).getSingle();

  Future<(DateTime?, DateTime?)> times() async {
    final r = await row();
    return (r.routedAt, r.deliveredAt);
  }

  Future<void> routed(String conversation, [String? member]) =>
      outbox.onRoutingAck(
        RoutingAckUpdate.ack(
          channelId: conversation,
          messageIdHex: id,
          status: RoutingAck.statusStored,
          latencyMs: 1,
          memberIdHex: member,
        ),
      );

  Future<void> confirmed(String conversation, [String? member]) =>
      outbox.onChannelAck(
        ChannelAckUpdate(
          channelId: conversation,
          messageIdHex: id,
          memberIdHex: member,
        ),
      );

  test('the mailbox and the delivery get the time they are learnt, a second '
      'confirmation changes neither', () async {
    await write(chat);
    later();
    await routed(chat);
    expect(await times(), (minute(1), null));
    later();
    await routed(chat);
    expect(await times(), (minute(1), null));
    await confirmed(chat);
    expect(await times(), (minute(1), minute(2)));
    later();
    await confirmed(chat);
    await routed(chat);
    expect(await times(), (minute(1), minute(2)));
  });

  test('a delivered row without a time gets none from another '
      'confirmation', () async {
    await write(chat);
    // As a row from before the times were kept.
    await db
        .update(db.messages)
        .write(const MessagesCompanion(status: Value(MessageStatus.delivered)));
    await confirmed(chat);
    await routed(chat);
    expect(await times(), (null, null));
  });

  test('read before the confirmations: delivered when it was read, and no '
      'time for the mailbox', () async {
    await write(chat);
    later();
    // The read sign alone; the app stopped before what follows it.
    await SignRepository(db).markReadByContact(chat, [id], at: now);
    now = now.add(const Duration(hours: 1));
    await routed(chat);
    await confirmed(chat);
    expect((await row()).status, MessageStatus.delivered);
    expect((await row()).readAt, minute(1));
    expect(await times(), (null, minute(1)));
  });

  test('a message queued again loses the mailbox time', () async {
    await write(chat);
    await routed(chat);
    await messages.requeueUnconfirmed(chat);
    expect((await row()).status, MessageStatus.pending);
    expect(await times(), (null, null));
  });

  group('in a group', () {
    setUp(() async {
      await groups.insertGroup(
        groupId: groupId,
        label: 'Runde',
        isAdmin: true,
        myMemberId: me,
        mySignSeed: '11' * 32,
        myX25519Priv: '22' * 32,
        keyEpoch: 1,
        members: [
          for (final (member, name) in [
            (me, 'Me'),
            (bob, 'Bob'),
            (carol, 'Carol'),
          ])
            GroupMemberInfo(
              memberIdHex: member,
              displayName: name,
              x25519PubHex: '33' * 32,
              role: member == me
                  ? GroupMemberInfo.roleAdmin
                  : GroupMemberInfo.roleMember,
            ),
        ],
      );
    });

    test('the time is that of the last member who confirms', () async {
      await write(groupId);
      later();
      await routed(groupId, bob);
      expect(await times(), (null, null));
      later();
      await routed(groupId, carol);
      expect(await times(), (minute(2), null));
      later();
      await confirmed(groupId, bob);
      expect(await times(), (minute(2), null));
      later();
      await confirmed(groupId, carol);
      expect(await times(), (minute(2), minute(4)));
      later();
      await confirmed(groupId, bob);
      expect(await times(), (minute(2), minute(4)));
    });

    Future<void> carolLeaves() => (db.delete(
      db.groupMembers,
    )..where((m) => m.memberId.equals(carol))).go();

    test('a repeated delivery after a member left gives no time', () async {
      await write(groupId);
      await routed(groupId, bob);
      await routed(groupId, carol);
      await confirmed(groupId, bob);
      await carolLeaves();
      now = now.add(const Duration(days: 2));

      await confirmed(groupId, bob);

      expect((await row()).status, MessageStatus.delivered);
      expect(await times(), (minute(0), null));
    });

    test('a repeated mailbox confirmation after a member left gives no '
        'time', () async {
      await write(groupId);
      await routed(groupId, bob);
      await carolLeaves();
      later();

      await routed(groupId, bob);

      expect((await row()).status, MessageStatus.routed);
      expect(await times(), (null, null));
    });

    test('in the mailbox only because the last one missing left: no '
        'time', () async {
      await write(groupId, sent: false);
      await groups.noteRecipients(
        conversationId: groupId,
        messageId: id,
        ownMemberId: me,
        writtenAt: now,
      );
      await confirmed(groupId, bob);
      await carolLeaves();

      await outbox.runPass();

      expect((await row()).status, MessageStatus.routed);
      expect(await times(), (null, null));
    });
  });
}
