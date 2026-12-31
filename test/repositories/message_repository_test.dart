import 'package:drift/drift.dart' as drift;
import 'package:redpanda_light_client/redpanda_light_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/repositories/message_repository.dart';

import '../helpers/test_database.dart';

void main() {
  late AppDatabase db;
  late MessageRepository repo;

  setUp(() {
    db = createTestDatabase();
    repo = MessageRepository(db);
  });

  tearDown(() async {
    await db.close();
  });

  group('MessageRepository: resends', () {
    test('nothing is written for a removed chat', () async {
      Future<String> rows() async =>
          '${await db.select(db.chainCounters).get()}';
      await repo.noteResend('gone', ['']);
      final before = await rows();
      repo.noteRemoved('gone');

      await repo.noteResend('gone', ['']);
      expect(await rows(), before);
      await repo.takeBackResend('gone', ['']);
      expect(await rows(), before);
      await db.delete(db.chainCounters).go();
      // A group, which has no channel row, is written as before.
      await repo.noteResend('group', ['ben']);
      expect(await db.select(db.chainCounters).get(), hasLength(1));
    });
  });

  group('MessageRepository: outgoing messages', () {
    test('insertOutgoing stores a pending message', () async {
      final id = await repo.insertOutgoing(
        conversationId: 'channel-1',
        body: const MessageBody(text: 'Hello'),
      );

      final pending = await repo.getPendingMessages();
      expect(pending, hasLength(1));
      expect(pending.single.id, equals(id));
      expect(pending.single.status, equals(MessageStatus.pending));
      expect(pending.single.retryCount, equals(0));
      expect(pending.single.lastRetryAt, isNull);
    });

    test(
      'updateMessageStatus moves a message out of the pending set',
      () async {
        final id = await repo.insertOutgoing(
          conversationId: 'channel-1',
          body: const MessageBody(text: 'Hello'),
        );

        await repo.updateMessageStatus(id, MessageStatus.sent);

        expect(await repo.getPendingMessages(), isEmpty);
      },
    );

    test(
      'markRetryAttempt increments retryCount and stamps lastRetryAt',
      () async {
        final id = await repo.insertOutgoing(
          conversationId: 'channel-1',
          body: const MessageBody(text: 'Hello'),
        );

        await repo.markRetryAttempt(id);
        await repo.markRetryAttempt(id);

        final msg = (await repo.getPendingMessages()).single;
        expect(msg.retryCount, equals(2));
        expect(msg.lastRetryAt, isNotNull);
      },
    );

    test('keeps a quote, of a group member too, only as an id', () async {
      final quoted = 'ab' * 16;
      await repo.insertOutgoing(
        conversationId: 'channel-1',
        body: MessageBody(text: 'mine', replyTo: quoted),
      );
      await repo.insertOutgoing(
        conversationId: 'channel-1',
        body: const MessageBody(text: 'odd', replyTo: 'not an id'),
      );
      await repo.insertIncomingIfNew(
        messageId: 'theirs',
        conversationId: 'channel-1',
        body: MessageBody(text: 'theirs', replyTo: quoted),
        timestamp: DateTime(2026),
        senderMemberId: 'ben',
      );

      final rows = await db.select(db.messages).get();
      expect(
        {for (final row in rows) row.content: messageBodyOf(row).replyTo},
        {'mine': quoted, 'odd': null, 'theirs': quoted},
      );
    });

    test('the row which carries a reaction is not in the chat', () async {
      await repo.insertOutgoing(
        conversationId: 'channel-1',
        body: const MessageBody(text: 'one'),
      );
      await db
          .into(db.messages)
          .insert(
            MessagesCompanion.insert(
              conversationId: 'channel-1',
              content: '',
              timestamp: DateTime(2100),
              status: MessageStatus.pending,
              type: MessageType.reaction,
            ),
          );

      final chat = await repo.watchConversation('channel-1').first;
      expect(chat.map((m) => m.content), ['one']);
    });

    test(
      'resetForImmediateRetry re-queues a failed message with fresh backoff',
      () async {
        final id = await repo.insertOutgoing(
          conversationId: 'channel-1',
          body: const MessageBody(text: 'Hello'),
        );
        await repo.markRetryAttempt(id);
        await repo.updateMessageStatus(id, MessageStatus.failed);

        await repo.resetForImmediateRetry(id);

        final msg = (await repo.getPendingMessages()).single;
        expect(msg.id, equals(id));
        expect(msg.status, equals(MessageStatus.pending));
        expect(msg.retryCount, equals(0));
        expect(msg.lastRetryAt, isNull);
      },
    );
    test('requeueStuckSent re-queues only sent messages', () async {
      Future<int> insertWithStatus(String content, int status) async {
        final id = await repo.insertOutgoing(
          conversationId: 'channel-1',
          body: MessageBody(text: content),
        );
        await repo.updateMessageStatus(id, status);
        return id;
      }

      final sentId = await repo.insertOutgoing(
        conversationId: 'channel-1',
        body: const MessageBody(text: 'stuck'),
      );
      await repo.markSent(sentId);
      final handedOver = (await repo.getMessage(sentId))!.lastRetryAt;
      // No attempt behind it: a group message without anyone to send it to.
      await insertWithStatus('nobody to send to', MessageStatus.sent);
      await insertWithStatus('routed', MessageStatus.routed);
      await insertWithStatus('delivered', MessageStatus.delivered);
      await insertWithStatus('failed', MessageStatus.failed);
      final pendingId = await repo.insertOutgoing(
        conversationId: 'channel-1',
        body: const MessageBody(text: 'already pending'),
      );
      await repo.insertIncomingIfNew(
        messageId: 'in-1',
        conversationId: 'channel-1',
        body: const MessageBody(text: 'incoming'),
        timestamp: DateTime.now(),
      );

      final count = await repo.requeueStuckSent();

      expect(count, equals(1));
      final pending = await repo.getPendingMessages();
      expect(pending.map((m) => m.id), unorderedEquals([sentId, pendingId]));
      // Backoff bookkeeping is untouched — the restart is not a failed
      // send attempt.
      final requeued = pending.singleWhere((m) => m.id == sentId);
      expect(requeued.retryCount, equals(0));
      expect(requeued.lastRetryAt, handedOver);
    });

    test('markSent stamps lastRetryAt so the message is a stale-sent '
        'candidate later', () async {
      final id = await repo.insertOutgoing(
        conversationId: 'channel-1',
        body: const MessageBody(text: 'Hello'),
      );

      await repo.markSent(id);

      final msg = await (db.select(
        db.messages,
      )..where((t) => t.id.equals(id))).getSingle();
      expect(msg.status, equals(MessageStatus.sent));
      expect(msg.lastRetryAt, isNotNull);
      expect(
        DateTime.now().difference(msg.lastRetryAt!),
        lessThan(const Duration(seconds: 5)),
      );
    });

    group('requeueStaleSent (TD002/T51 safety net)', () {
      test('re-queues a sent message stuck past the threshold', () async {
        final id = await repo.insertOutgoing(
          conversationId: 'channel-1',
          body: const MessageBody(text: 'stuck without an ack tag'),
        );
        await repo.markSent(id);
        // Backdate lastRetryAt as if the send happened 5 minutes ago — well
        // past both the R-ACK timeout (90s) and the default 3 min threshold.
        final backdated = DateTime.now().subtract(const Duration(minutes: 5));
        await (db.update(db.messages)..where((t) => t.id.equals(id))).write(
          MessagesCompanion(lastRetryAt: drift.Value(backdated)),
        );

        final count = await repo.requeueStaleSent();

        expect(count, equals(1));
        final pending = await repo.getPendingMessages();
        expect(pending.map((m) => m.id), contains(id));
      });

      test('increments retryCount but leaves lastRetryAt untouched, so a '
          'permanently ack-less send eventually falls into the normal '
          'backoff tail instead of resending every 3 min forever', () async {
        final id = await repo.insertOutgoing(
          conversationId: 'channel-1',
          body: const MessageBody(text: 'stuck without an ack tag'),
        );
        await repo.markSent(id);
        // Drift persists DateTime as a whole-second unix timestamp for
        // sqlite, so round the expectation to seconds too.
        final backdated = DateTime.fromMillisecondsSinceEpoch(
          DateTime.now()
                  .subtract(const Duration(minutes: 5))
                  .millisecondsSinceEpoch ~/
              1000 *
              1000,
        );
        await (db.update(db.messages)..where((t) => t.id.equals(id))).write(
          MessagesCompanion(lastRetryAt: drift.Value(backdated)),
        );

        await repo.requeueStaleSent();

        final msg = await (db.select(
          db.messages,
        )..where((t) => t.id.equals(id))).getSingle();
        expect(msg.status, equals(MessageStatus.pending));
        expect(msg.retryCount, equals(1));
        expect(
          msg.lastRetryAt,
          equals(backdated),
          reason:
              'lastRetryAt must stay at its old value — OutboxService'
              '.isDue() reads it against the new retryCount to decide '
              'whether the backoff window has elapsed',
        );
      });

      test('leaves a recently sent message alone (still within its R-ACK '
          'window)', () async {
        final id = await repo.insertOutgoing(
          conversationId: 'channel-1',
          body: const MessageBody(text: 'freshly sent'),
        );
        await repo.markSent(id);

        final count = await repo.requeueStaleSent();

        expect(count, equals(0));
        expect(await repo.getPendingMessages(), isEmpty);
      });

      test('never touches pending/routed/delivered/failed messages', () async {
        Future<int> insertWithStatus(String content, int status) async {
          final id = await repo.insertOutgoing(
            conversationId: 'channel-1',
            body: MessageBody(text: content),
          );
          await (db.update(db.messages)..where((t) => t.id.equals(id))).write(
            MessagesCompanion(
              status: drift.Value(status),
              lastRetryAt: drift.Value(
                DateTime.now().subtract(const Duration(minutes: 5)),
              ),
            ),
          );
          return id;
        }

        await insertWithStatus('routed', MessageStatus.routed);
        await insertWithStatus('delivered', MessageStatus.delivered);
        await insertWithStatus('failed', MessageStatus.failed);
        final pendingId = await repo.insertOutgoing(
          conversationId: 'channel-1',
          body: const MessageBody(text: 'already pending'),
        );

        final count = await repo.requeueStaleSent();

        expect(count, equals(0));
        final pending = await repo.getPendingMessages();
        expect(pending.map((m) => m.id), equals([pendingId]));
      });

      test('a stale sent message with no lastRetryAt is not touched '
          '(pre-fix rows / defensive)', () async {
        final id = await repo.insertOutgoing(
          conversationId: 'channel-1',
          body: const MessageBody(text: 'sent without a stamp'),
        );
        // Simulates a row written before this fix via the generic
        // updateMessageStatus (no lastRetryAt stamp).
        await repo.updateMessageStatus(id, MessageStatus.sent);

        final count = await repo.requeueStaleSent(olderThan: Duration.zero);

        expect(count, equals(0));
        expect(await repo.getPendingMessages(), isEmpty);
      });

      test('respects a custom olderThan threshold', () async {
        final id = await repo.insertOutgoing(
          conversationId: 'channel-1',
          body: const MessageBody(text: 'sent 2 minutes ago'),
        );
        await repo.markSent(id);
        await (db.update(db.messages)..where((t) => t.id.equals(id))).write(
          MessagesCompanion(
            lastRetryAt: drift.Value(
              DateTime.now().subtract(const Duration(minutes: 2)),
            ),
          ),
        );

        // Still within a 3 min threshold.
        expect(await repo.requeueStaleSent(), equals(0));
        // But past a 1 min threshold.
        expect(
          await repo.requeueStaleSent(olderThan: const Duration(minutes: 1)),
          equals(1),
        );
      });
    });
  });

  group('MessageRepository: dedup of fetched messages', () {
    test('insertIncomingIfNew inserts an unseen message', () async {
      final inserted = await repo.insertIncomingIfNew(
        messageId: 'abc123',
        conversationId: 'channel-1',
        body: const MessageBody(text: 'Hi there'),
        timestamp: DateTime(2026, 6, 11),
      );

      expect(inserted, isTrue);
      expect(await repo.messageExists('abc123'), isTrue);
    });

    test('insertIncomingIfNew ignores a duplicate message id', () async {
      await repo.insertIncomingIfNew(
        messageId: 'abc123',
        conversationId: 'channel-1',
        body: const MessageBody(text: 'Hi there'),
        timestamp: DateTime(2026, 6, 11),
      );

      final insertedAgain = await repo.insertIncomingIfNew(
        messageId: 'abc123',
        conversationId: 'channel-1',
        body: const MessageBody(text: 'Hi there (duplicate)'),
        timestamp: DateTime(2026, 6, 11),
      );

      expect(insertedAgain, isFalse);
      final all = await db.select(db.messages).get();
      expect(all, hasLength(1));
      expect(all.single.content, equals('Hi there'));
    });

    test(
      'unique index rejects duplicate (conversation, message id) at DB level',
      () async {
        await repo.insertIncomingIfNew(
          messageId: 'dup',
          conversationId: 'channel-1',
          body: const MessageBody(text: 'first'),
          timestamp: DateTime(2026, 6, 11),
        );

        // Bypasses the repository check; insertOrIgnore + unique index must
        // still prevent a second row in the same conversation.
        await repo.insertIncomingIfNew(
          messageId: 'dup',
          conversationId: 'channel-1',
          body: const MessageBody(text: 'second'),
          timestamp: DateTime(2026, 6, 11),
        );

        final all = await db.select(db.messages).get();
        expect(all, hasLength(1));
      },
    );

    test('messages without a network id are not affected by dedup', () async {
      await repo.insertOutgoing(
        conversationId: 'channel-1',
        body: const MessageBody(text: 'local one'),
      );
      await repo.insertOutgoing(
        conversationId: 'channel-1',
        body: const MessageBody(text: 'local two'),
      );

      final all = await db.select(db.messages).get();
      expect(all, hasLength(2));
    });

    // --- C1 contract: receiver must keep EVERY message after the first ---

    test('two DIFFERENT messages both persist (regression for C1)', () async {
      final a = await repo.insertIncomingIfNew(
        messageId: 'id-aaa',
        conversationId: 'channel-1',
        body: const MessageBody(text: 'first message'),
        timestamp: DateTime(2026, 6, 11, 10),
      );
      final b = await repo.insertIncomingIfNew(
        messageId: 'id-bbb',
        conversationId: 'channel-1',
        body: const MessageBody(text: 'second message'),
        timestamp: DateTime(2026, 6, 11, 11),
      );

      expect(a, isTrue);
      expect(b, isTrue);
      final all = await db.select(db.messages).get();
      expect(all, hasLength(2));
      expect(
        all.map((m) => m.content),
        containsAll(['first message', 'second message']),
      );
    });

    test('the same message delivered twice is stored once', () async {
      final first = await repo.insertIncomingIfNew(
        messageId: 'same-id',
        conversationId: 'channel-1',
        body: const MessageBody(text: 'hello'),
        timestamp: DateTime(2026, 6, 11),
      );
      final again = await repo.insertIncomingIfNew(
        messageId: 'same-id',
        conversationId: 'channel-1',
        body: const MessageBody(text: 'hello'),
        timestamp: DateTime(2026, 6, 11),
      );

      expect(first, isTrue);
      expect(again, isFalse);
      expect(await db.select(db.messages).get(), hasLength(1));
    });

    test(
      'same message id in two channels both persist (per-conversation scope)',
      () async {
        final a = await repo.insertIncomingIfNew(
          messageId: 'shared-id',
          conversationId: 'channel-1',
          body: const MessageBody(text: 'in c1'),
          timestamp: DateTime(2026, 6, 11),
        );
        final b = await repo.insertIncomingIfNew(
          messageId: 'shared-id',
          conversationId: 'channel-2',
          body: const MessageBody(text: 'in c2'),
          timestamp: DateTime(2026, 6, 11),
        );

        expect(a, isTrue);
        expect(b, isTrue);
        expect(await db.select(db.messages).get(), hasLength(2));
      },
    );

    test('empty message ids never black-hole a channel', () async {
      // A malformed item whose decrypted id is empty must always insert,
      // never match a previous empty-id item.
      final a = await repo.insertIncomingIfNew(
        messageId: '',
        conversationId: 'channel-1',
        body: const MessageBody(text: 'first malformed'),
        timestamp: DateTime(2026, 6, 11, 10),
      );
      final b = await repo.insertIncomingIfNew(
        messageId: '',
        conversationId: 'channel-1',
        body: const MessageBody(text: 'second malformed'),
        timestamp: DateTime(2026, 6, 11, 11),
      );

      expect(a, isTrue);
      expect(b, isTrue);
      final all = await db.select(db.messages).get();
      expect(all, hasLength(2));
      // Empty ids are stored as NULL so the unique index does not group them.
      expect(all.every((m) => m.messageId == null), isTrue);
    });
  });

  // T114: the two insert paths ARE the two directions, so each stamps its own.
  // Nothing downstream may re-derive it from the sender or status.
  group('MessageRepository: direction', () {
    test('insertOutgoing stamps outgoing', () async {
      await repo.insertOutgoing(
        conversationId: 'channel-1',
        body: const MessageBody(text: 'Hello'),
      );

      final row = await db.select(db.messages).getSingle();
      expect(row.direction, equals(MessageDirection.outgoing));
    });

    test('insertIncomingIfNew stamps incoming', () async {
      await repo.insertIncomingIfNew(
        messageId: 'aa' * 8,
        conversationId: 'channel-1',
        body: const MessageBody(text: 'Hi'),
        timestamp: DateTime.now(),
      );

      final row = await db.select(db.messages).getSingle();
      expect(row.direction, equals(MessageDirection.incoming));
    });

    test(
      'a group message keeps its direction independent of the sender',
      () async {
        await repo.insertIncomingIfNew(
          messageId: 'bb' * 8,
          conversationId: 'group-1',
          body: const MessageBody(text: 'from a member'),
          timestamp: DateTime.now(),
          senderMemberId: 'ee' * 32,
        );

        final row = await db.select(db.messages).getSingle();
        expect(row.direction, equals(MessageDirection.incoming));
        expect(row.senderMemberId, equals('ee' * 32));
      },
    );
  });
}
