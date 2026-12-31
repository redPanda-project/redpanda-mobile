import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/message_direction.dart';
import 'package:redpanda/domain/message_lifecycle.dart';
import 'package:redpanda/repositories/conversation_preview_repository.dart';

import '../helpers/test_database.dart';

void main() {
  late AppDatabase db;
  late ConversationPreviewRepository repository;

  setUp(() async {
    db = createTestDatabase();
    repository = ConversationPreviewRepository(db);
    for (final id in ['chan-a', 'chan-b']) {
      await db
          .into(db.channels)
          .insert(
            ChannelsCompanion.insert(
              conversationId: id,
              label: id,
              encryptionKey: '00' * 32,
              authPublicKey: '00' * 32,
            ),
          );
    }
    await db
        .into(db.groupChannels)
        .insert(
          GroupChannelsCompanion.insert(
            groupId: 'group-1',
            label: 'Hikers',
            myMemberId: 'me',
            mySignSeed: '00' * 32,
            myX25519Priv: '00' * 32,
          ),
        );
    await db
        .into(db.groupMembers)
        .insert(
          GroupMembersCompanion.insert(
            groupId: 'group-1',
            memberId: 'ben',
            displayName: 'Ben',
            x25519Pub: '00' * 32,
            role: 1,
          ),
        );
  });

  tearDown(() => db.close());

  Future<void> add(
    String conversation,
    String content,
    int minute, {
    bool mine = false,
    String? from,
  }) => db
      .into(db.messages)
      .insert(
        MessagesCompanion.insert(
          conversationId: conversation,
          content: content,
          timestamp: DateTime(2026, 1, 1, 12, minute),
          status: mine ? MessageStatus.sent : MessageStatus.received,
          type: 0,
          senderMemberId: Value(from),
          direction: Value(
            mine ? MessageDirection.outgoing : MessageDirection.incoming,
          ),
        ),
      );

  test(
    'a picture message is a message: its line, waiting and failed',
    () async {
      Future<int> picture(String caption, int status, int minute) => db
          .into(db.messages)
          .insert(
            MessagesCompanion.insert(
              conversationId: 'chan-a',
              content: caption,
              timestamp: DateTime(2026, 1, 1, 12, minute),
              status: status,
              type: MessageType.picture,
            ),
          );

      await picture('', MessageStatus.failed, 1);
      expect(await repository.watchFailed().first, hasLength(1));
      expect(await repository.watchWaiting().first, hasLength(1));
      var last = await repository.watchLastMessages().first;
      expect(last['chan-a']!.content, 'Photo');

      // One which got through ends the "not sent".
      await picture('lake', MessageStatus.delivered, 2);
      expect(await repository.watchFailed().first, isEmpty);
      last = await repository.watchLastMessages().first;
      expect(last['chan-a']!.content, 'Photo: lake');
    },
  );

  test('gives the newest message of every conversation in one go', () async {
    await add('chan-a', 'old', 1);
    await add('chan-a', 'newest by time', 9);
    // Inserted last but older: the chat sorts by time, so does the preview.
    await add('chan-a', 'inserted late, older', 5);
    await add('chan-b', 'mine', 3, mine: true);
    await add('group-1', 'towel', 4, from: 'ben');

    final last = await repository.watchLastMessages().first;

    expect(last.keys, {'chan-a', 'chan-b', 'group-1'});
    expect(last['chan-a']!.content, 'newest by time');
    expect(last['chan-a']!.outgoing, isFalse);
    expect(last['chan-a']!.fromGroupMember, isFalse);
    expect(last['chan-b']!.outgoing, isTrue);
    expect(last['group-1']!.senderName, 'Ben');
    expect(last['group-1']!.fromGroupMember, isTrue);
  });

  test('the row which carries a reaction is not the last message', () async {
    await add('chan-a', 'hello', 1);
    await db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            conversationId: 'chan-a',
            content: '',
            timestamp: DateTime(2026, 1, 1, 12, 9),
            status: MessageStatus.pending,
            type: MessageType.reaction,
          ),
        );

    final last = await repository.watchLastMessages().first;
    expect(last['chan-a']!.content, 'hello');
  });

  test('the row id breaks a tie in time', () async {
    await add('chan-a', 'first', 1);
    await add('chan-a', 'second', 1);

    final last = await repository.watchLastMessages().first;

    expect(last['chan-a']!.content, 'second');
  });

  test('a sender who is no member has no name', () async {
    await add('group-1', 'hello', 1, from: 'stranger');

    final last = await repository.watchLastMessages().first;

    expect(last['group-1']!.fromGroupMember, isTrue);
    expect(last['group-1']!.senderName, isNull);
  });

  test('a conversation without messages is missing', () async {
    final last = await repository.watchLastMessages().first;

    expect(last, isEmpty);
  });

  test('updates when a message arrives', () async {
    await add('chan-a', 'one', 1);
    final seen = repository.watchLastMessages().map(
      (m) => m['chan-a']?.content,
    );
    final expectation = expectLater(seen, emitsInOrder(['one', 'two']));

    await add('chan-a', 'two', 2);
    await expectation;
  });

  test('names a channel, a group and a member', () async {
    expect((await repository.labelOf('chan-a'))!.title, 'chan-a');
    expect((await repository.labelOf('chan-a'))!.isGroup, isFalse);
    expect((await repository.labelOf('group-1'))!.title, 'Hikers');
    expect((await repository.labelOf('group-1'))!.isGroup, isTrue);
    expect(await repository.labelOf('gone'), isNull);
    expect(await repository.memberName('group-1', 'ben'), 'Ben');
    expect(await repository.memberName('group-1', 'x'), 'Unknown member');
  });

  test('stays fast with long chats', () async {
    await db.batch((batch) {
      for (final id in ['chan-a', 'chan-b', 'group-1']) {
        batch.insertAll(db.messages, [
          for (var i = 0; i < 5000; i++)
            MessagesCompanion.insert(
              conversationId: id,
              content: 'm$i',
              timestamp: DateTime(2026, 1, 1).add(Duration(seconds: i)),
              status: MessageStatus.received,
              type: 0,
              direction: const Value(MessageDirection.incoming),
            ),
        ]);
      }
    });

    final clock = Stopwatch()..start();
    final last = await repository.watchLastMessages().first;
    clock.stop();

    expect(last['chan-a']!.content, 'm4999');
    expect(clock.elapsedMilliseconds, lessThan(500));
  });

  test('watchWaiting: what is not handed over or tried again', () async {
    Future<void> own(String content, int status, {int tries = 0}) => db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            conversationId: 'chan-a',
            content: content,
            timestamp: DateTime(2026),
            status: status,
            type: 0,
            retryCount: Value(tries),
            lastRetryAt: Value(tries > 0 ? DateTime(2026) : null),
          ),
        );
    final seen = <List<String>>[];
    final subscription = repository.watchWaiting().listen(
      (rows) => seen.add([for (final row in rows) row.content]..sort()),
    );
    await own('sent first', MessageStatus.sent);
    await own('pending', MessageStatus.pending, tries: 1);
    await own('sent again', MessageStatus.sent, tries: 1);
    await own('routed', MessageStatus.routed, tries: 1);
    await pumpEventQueue();

    expect(seen.last, ['pending', 'sent again']);
    await subscription.cancel();
  });

  test('watchFailed: given up, with nothing got through since', () async {
    Future<void> own(
      String conversation,
      String content,
      int status,
      int minute,
    ) => db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            conversationId: conversation,
            content: content,
            timestamp: DateTime(2026, 1, 1, 12, minute),
            status: status,
            type: 0,
            direction: const Value(MessageDirection.outgoing),
          ),
        );

    await own('chan-a', 'got through before', MessageStatus.delivered, 1);
    await own('chan-a', 'lost', MessageStatus.failed, 2);
    await own('chan-a', 'still waiting', MessageStatus.pending, 3);
    await add('chan-a', 'incoming', 4);
    await own('chan-b', 'lost too', MessageStatus.failed, 2);
    await own('chan-b', 'went through', MessageStatus.routed, 2);

    Future<List<String>> failed() async => [
      for (final row in await repository.watchFailed().first) row.content,
    ];
    expect(await failed(), ['lost']);

    await own('chan-a', 'sent later', MessageStatus.sent, 5);
    expect(await failed(), isEmpty);
  });

  test('an inviter not named yet is not "New contact" in the group', () async {
    await (db.update(
      db.channels,
    )..where((t) => t.conversationId.equals('chan-a'))).write(
      const ChannelsCompanion(
        label: Value('New contact'),
        openCode: Value(true),
      ),
    );
    await db
        .update(db.groupChannels)
        .write(
          const GroupChannelsCompanion(
            inviterChannel: Value('chan-a'),
            inviterId: Value('them'),
          ),
        );
    expect(
      await repository.memberName('group-1', 'them'),
      isNot('New contact'),
    );
  });
}
