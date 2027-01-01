import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/database/counterpart_oh.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/domain/message_way.dart';
import 'package:redpanda/domain/resend_plan.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/repositories/message_repository.dart';
import 'package:redpanda/repositories/message_way_repository.dart';
import 'package:redpanda/repositories/outbound_handle_repository.dart';
import 'package:redpanda/services/message_sync_service.dart';
import 'package:redpanda/services/outbox_service.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/test_database.dart';
import '../helpers/wait_for.dart';

void main() {
  late AppDatabase db;
  late MessageWayRepository ways;

  Future<void> message(
    String id, {
    int type = MessageType.text,
    int direction = MessageDirection.outgoing,
    String chat = 'chat',
    int status = MessageStatus.sent,
  }) => db
      .into(db.messages)
      .insert(
        MessagesCompanion.insert(
          conversationId: chat,
          content: 'secret words',
          timestamp: DateTime.now(),
          status: status,
          type: type,
          direction: Value(direction),
          messageId: Value(id),
        ),
      );

  setUp(() async {
    db = createTestDatabase();
    ways = MessageWayRepository(db);
    await db
        .into(db.channels)
        .insert(
          ChannelsCompanion.insert(
            conversationId: 'chat',
            label: 'Test',
            encryptionKey: '00' * 32,
            authPublicKey: '01' * 32,
          ),
        );
    await message('m1');
  });

  tearDown(() => db.close());

  MessageWay way(
    int index, {
    required String mailbox,
    List<String> stations = const ['s1', 's2'],
  }) => MessageWay(
    index: index,
    entryId: 'entry',
    stationIds: stations,
    mailboxId: mailbox,
    hostId: null,
    endsAtHost: null,
    asksReceipt: index == 0,
    viaReplyPath: false,
  );

  MessageWaysUpdate attempt(
    String id, {
    String messageId = 'm1',
    String chat = 'chat',
    List<String> mailboxes = const ['a', 'b'],
    int? at,
  }) => MessageWaysUpdate(
    channelId: chat,
    messageIdHex: messageId,
    attemptId: id,
    handedOverAtMs: at ?? DateTime.now().millisecondsSinceEpoch,
    ways: [
      for (final (i, mailbox) in mailboxes.indexed) way(i, mailbox: mailbox),
    ],
  );

  MessageWayResult result(String attemptId, int? status, {int index = 0}) =>
      MessageWayResult(
        channelId: 'chat',
        messageIdHex: 'm1',
        attemptId: attemptId,
        index: index,
        status: status,
        serverTimeMs: status == null ? null : 70,
        atMs: 80,
      );

  Future<MessageAttempt?> shown() => ways.watch('chat', 'm1').first;

  Future<List<String>> attempts() async => [
    for (final row in await db.select(db.messageWays).get()) row.attemptId,
  ];

  test('what is stored of an attempt comes back', () async {
    await ways.storeAttempt(attempt('x'));
    await ways.storeResult(result('x', RoutingAck.statusStored));

    final shownAttempt = (await shown())!;
    final [first, second] = shownAttempt.ways;
    expect(first.way.stationIds, ['s1', 's2']);
    expect((first.way.mailboxId, first.way.entryId), ('a', 'entry'));
    expect(first.way.endsAtHost, isNull);
    expect(
      (first.stored, first.serverTimeMs, first.answeredAtMs),
      (true, 70, 80),
    );
    expect(second.stored, isFalse);
    expect(first.severalAttempts, isFalse);
  });

  test('a receipt which did not come is kept as such', () async {
    await ways.storeAttempt(attempt('x'));
    await ways.storeResult(result('x', null));

    expect((await shown())!.ways.first.noReceipt(0), isTrue);
  });

  test('a receipt which nobody waits for any more counts as missing', () async {
    await ways.storeAttempt(attempt('x', at: 1000));

    final [asked, notAsked] = (await shown())!.ways;
    expect(asked.noReceipt(1000 + 100000), isFalse);
    expect(asked.noReceipt(1000 + 100001), isTrue);
    expect(notAsked.noReceipt(1000 + 600000), isFalse);
  });

  test('an attempt to the mailbox of the pick-up is shown before a newer '
      'one', () async {
    await ways.storeAttempt(attempt('read', at: 1000, mailboxes: ['b']));
    await ways.storeAttempt(attempt('later', at: 2000, mailboxes: ['a']));
    await ways.storeResult(result('later', RoutingAck.statusStored));
    await (db.update(db.messageWays)..where((t) => t.attemptId.equals('read')))
        .write(const MessageWaysCompanion(pickedUpAt: Value(1)));

    expect((await shown())!.handedOverAtMs, 1000);
  });

  test('only own texts and photos of a 1:1 chat have ways', () async {
    await message('reaction', type: MessageType.reaction);
    await message('theirs', direction: MessageDirection.incoming);
    await message('group', chat: 'g');
    await message('photo', type: MessageType.picture);

    for (final id in ['reaction', 'theirs', 'gone']) {
      await ways.storeAttempt(attempt('x', messageId: id));
    }
    await ways.storeAttempt(attempt('x', messageId: 'group', chat: 'g'));
    expect(await attempts(), isEmpty);
    await ways.storeAttempt(attempt('x', messageId: 'photo'));
    expect(await attempts(), ['x', 'x']);
  });

  test('the newest stored attempt is shown, else the newest', () async {
    // the order of storing counts, not the clock
    await ways.storeAttempt(attempt('one', at: 3000));
    await ways.storeAttempt(attempt('two', at: 2000, mailboxes: ['a']));
    expect((await shown())!.handedOverAtMs, 2000);

    await ways.storeResult(result('one', RoutingAck.statusStored));
    final one = (await shown())!;
    expect(one.handedOverAtMs, 3000);
    expect([for (final w in one.ways) w.severalAttempts], [true, false]);

    await ways.storeResult(result('two', RoutingAck.statusMailboxFull));
    expect((await shown())!.handedOverAtMs, 3000);
  });

  test('after delivery the shown attempt and those to the mailbox of the '
      'pick-up stay', () async {
    await ways.storeAttempt(attempt('old', mailboxes: ['c']));
    await ways.storeAttempt(attempt('toB', mailboxes: ['b']));
    await ways.storeAttempt(attempt('new', mailboxes: ['b']));
    await ways.storeAttempt(attempt('last', mailboxes: ['a']));

    await ways.dropOldAttempts('chat', 'm1');
    expect(await attempts(), ['old', 'toB', 'new', 'last']);

    await (db.update(db.messageWays)..where((t) => t.attemptId.equals('new')))
        .write(const MessageWaysCompanion(pickedUpAt: Value(1)));
    await db
        .update(db.messages)
        .write(const MessagesCompanion(status: Value(MessageStatus.delivered)));
    await ways.dropOldAttempts('chat', 'm1');
    // 'new' is the one shown now
    expect(await attempts(), ['toB', 'new']);
  });

  test('ways older than thirty days are purged, at most once a day', () async {
    final now = DateTime(2027, 3, 1);
    int daysAgo(int days) =>
        now.subtract(Duration(days: days)).millisecondsSinceEpoch;
    await message('m2');
    await message('m3');
    await ways.storeAttempt(attempt('old', messageId: 'm2', at: daysAgo(31)));
    await ways.storeAttempt(attempt('young', at: daysAgo(29)));

    await ways.purgeIfDue(now);
    expect(await attempts(), ['young', 'young']);

    await ways.purgeIfDue(now.add(const Duration(hours: 23)));
    await ways.storeAttempt(attempt('older', messageId: 'm3', at: daysAgo(40)));
    await ways.purgeIfDue(now.add(const Duration(hours: 23)));
    expect(await attempts(), contains('older'));
    await ways.purgeIfDue(now.add(const Duration(days: 2)));
    expect(await attempts(), isEmpty);
  });

  test('the ways of a message stay together until the newest is old', () async {
    final now = DateTime(2027, 3, 1);
    int daysAgo(int days) =>
        now.subtract(Duration(days: days)).millisecondsSinceEpoch;
    await ways.storeAttempt(attempt('first', at: daysAgo(35)));
    await ways.storeAttempt(attempt('again', at: daysAgo(28)));

    await ways.purgeIfDue(now);
    expect(await attempts(), ['first', 'first', 'again', 'again']);

    await ways.purgeIfDue(now.add(const Duration(days: 3)));
    expect(await attempts(), isEmpty);
  });

  group('a mailbox the contact no longer names', () {
    Future<void> stored(List<String> mailboxes, List<int?> statuses) async {
      await ways.storeAttempt(attempt('x', mailboxes: mailboxes));
      for (final (i, status) in statuses.indexed) {
        await ways.storeResult(result('x', status, index: i));
      }
    }

    Future<Message> row() => db.select(db.messages).getSingle();

    Future<void> setStatus(int status, {DateTime? readAt}) => db
        .update(db.messages)
        .write(
          MessagesCompanion(
            status: Value(status),
            retryCount: const Value(2),
            lastRetryAt: Value(DateTime(2027)),
            routedAt: Value(DateTime(2027)),
            readAt: Value(readAt),
          ),
        );

    test('queues a routed message again, once', () async {
      // the first copy expired, a side copy is in the abandoned mailbox
      await stored(
        ['a', 'b'],
        [RoutingAck.statusHandleExpired, RoutingAck.statusStored],
      );
      await setStatus(MessageStatus.routed);

      await ways.requeueAbandoned('chat', {'a', 'c'}, now: DateTime.now());

      final queued = await row();
      expect(
        (queued.status, queued.retryCount, queued.lastRetryAt, queued.routedAt),
        (MessageStatus.pending, 1, null, null),
      );
      await setStatus(MessageStatus.sent);
      await ways.requeueAbandoned('chat', {'c'}, now: DateTime.now());
      expect((await row()).status, MessageStatus.sent);
    });

    test('is none for a message which would be given up instead', () async {
      await stored(['a'], [RoutingAck.statusStored]);
      await setStatus(MessageStatus.routed);

      await ways.requeueAbandoned('chat', {
        'c',
      }, now: DateTime.now().add(const Duration(days: 31)));

      expect((await row()).status, MessageStatus.routed);
    });

    test('is none while one stored mailbox is still named', () async {
      await stored(
        ['a', 'b'],
        [RoutingAck.statusStored, RoutingAck.statusStored],
      );
      await setStatus(MessageStatus.routed);

      await ways.requeueAbandoned('chat', {'b'}, now: DateTime.now());

      expect((await row()).status, MessageStatus.routed);
    });

    test('leaves a delivered or read message alone', () async {
      await stored(['a'], [RoutingAck.statusStored]);
      await setStatus(MessageStatus.delivered);
      await ways.requeueAbandoned('chat', {'c'}, now: DateTime.now());
      expect((await row()).status, MessageStatus.delivered);

      await setStatus(MessageStatus.routed, readAt: DateTime(2027));
      await ways.requeueAbandoned('chat', {'c'}, now: DateTime.now());
      expect((await row()).status, MessageStatus.routed);
    });
  });

  group('through the app', () {
    late FakeRedPandaClient client;
    late MessageSyncService sync;
    late OutboxService outbox;

    setUp(() {
      client = FakeRedPandaClient();
      final messages = MessageRepository(db);
      final groups = GroupRepository(db);
      outbox = OutboxService(messages, client, groups);
      sync = MessageSyncService(
        client,
        messages,
        OutboundHandleRepository(db),
        db,
        groups,
        outbox,
      )..start();
    });

    tearDown(() async {
      await sync.dispose();
      await outbox.dispose();
      await client.disconnect();
    });

    ReceivedBatch batch(List<StateUpdate> updates) =>
        ReceivedBatch(id: 'b', channelId: 'chat', updates: updates);

    test('ways and results are stored, old attempts go with the delivery of '
        'the message', () async {
      client.stateController
        ..add(attempt('one'))
        ..add(attempt('two'))
        ..add(batch([result('one', RoutingAck.statusStored)]));
      await waitFor(() => client.confirmed.isNotEmpty);
      expect(await attempts(), ['one', 'one', 'two', 'two']);
      expect((await shown())!.ways.first.stored, isTrue);

      client.stateController.add(
        const ChannelAckUpdate(channelId: 'chat', messageIdHex: 'm1'),
      );
      await sync.stop();
      expect(await attempts(), ['one', 'one']);
    });

    CounterpartOhUpdate names(int byte) => CounterpartOhUpdate(
      channelId: 'chat',
      descriptors: [
        OHDescriptor(
          serverEndpoint: 'node:1',
          handleId: List<int>.filled(20, byte),
          authPublicKey: List<int>.filled(32, 0),
        ),
      ],
    );

    Future<void> storedIn(String messageId, String mailbox) async {
      await ways.storeAttempt(
        attempt(messageId, messageId: messageId, mailboxes: [mailbox]),
      );
      await ways.storeResult(
        MessageWayResult(
          channelId: 'chat',
          messageIdHex: messageId,
          attemptId: messageId,
          index: 0,
          status: RoutingAck.statusStored,
          serverTimeMs: 70,
          atMs: 80,
        ),
      );
    }

    Future<void> allRouted() => db
        .update(db.messages)
        .write(const MessagesCompanion(status: Value(MessageStatus.routed)));

    RoutingAckUpdate ack() => const RoutingAckUpdate.ack(
      channelId: 'chat',
      messageIdHex: 'm1',
      status: RoutingAck.statusStored,
      latencyMs: 1,
    );

    test('a new set of mailboxes sends what only an old one stored', () async {
      await storedIn('m1', 'aa' * 20);
      await allRouted();

      client.stateController.add(names(0xaa));
      await sync.stop();
      await outbox.settled;
      expect(client.sentBodies, isEmpty);
      sync.start();
      client.stateController.add(names(0xbb));
      await waitFor(() => client.sentBodies.isNotEmpty);
    });

    test('at the resend bound one of them goes, and is counted', () async {
      for (final id in ['m2', 'm3']) {
        await message(id);
      }
      for (final id in ['m1', 'm2', 'm3']) {
        await storedIn(id, 'aa' * 20);
      }
      await allRouted();
      final messages = MessageRepository(db);
      for (var i = 0; i < maxUnconfirmedResends - 1; i++) {
        await messages.noteResend('chat', ['']);
      }

      client.stateController.add(names(0xbb));
      await waitFor(() => client.sentBodies.isNotEmpty);
      await sync.stop();
      await outbox.settled;

      expect(client.sentBodies, hasLength(1));
      expect((await messages.resendBound('chat', [''])).isOver(''), isTrue);
    });

    test('a "stored" which comes after the set changed sends again', () async {
      await db
          .update(db.channels)
          .write(counterpartOhColumns(names(0xbb).descriptors));
      await storedIn('m1', 'aa' * 20);

      client.stateController.add(ack());

      await waitFor(() => client.sentBodies.isNotEmpty);
    });

    Future<void> lateStored(List<MessageWaysUpdate> attempts) async {
      await db
          .update(db.channels)
          .write(counterpartOhColumns(names(0xbb).descriptors));
      for (final update in attempts) {
        await ways.storeAttempt(update);
        await ways.storeResult(
          result(update.attemptId, RoutingAck.statusStored),
        );
      }
      await outbox.onRoutingAck(ack());
      await outbox.settled;
    }

    test('a late "stored" over the reply path sends nothing', () async {
      await lateStored([
        MessageWaysUpdate(
          channelId: 'chat',
          messageIdHex: 'm1',
          attemptId: 'x',
          handedOverAtMs: DateTime.now().millisecondsSinceEpoch,
          ways: [
            MessageWay(
              index: 0,
              entryId: 'entry',
              stationIds: const [],
              mailboxId: 'aa' * 20,
              hostId: null,
              endsAtHost: null,
              asksReceipt: true,
              viaReplyPath: true,
            ),
          ],
        ),
      ]);

      expect(client.sentBodies, isEmpty);
    });

    test('a late "stored" of a second attempt outside sends nothing', () async {
      await lateStored([
        attempt('one', mailboxes: ['aa' * 20]),
        attempt('two', mailboxes: ['aa' * 20]),
      ]);

      expect(client.sentBodies, isEmpty);
    });

    test('a timeout after "stored" sends nothing', () async {
      await outbox.onRoutingAck(ack());
      await outbox.onRoutingAck(
        const RoutingAckUpdate.timeout(channelId: 'chat', messageIdHex: 'm1'),
      );
      await outbox.settled;

      final row = await db.select(db.messages).getSingle();
      expect(row.status, MessageStatus.routed);
      expect(client.sentBodies, isEmpty);
    });

    test('a way which cannot be written does not block the batch, and nothing '
        'of it is printed', () async {
      await ways.storeAttempt(attempt('zero'));
      await db.customStatement(
        'CREATE TRIGGER bad BEFORE INSERT ON message_ways '
        "BEGIN SELECT RAISE(ABORT, 'no'); END",
      );
      await db.customStatement(
        'CREATE TRIGGER bad2 BEFORE UPDATE ON message_ways '
        "BEGIN SELECT RAISE(ABORT, 'no'); END",
      );
      final printed = <String>[];
      final before = debugPrint;
      debugPrint = (String? line, {int? wrapWidth}) => printed.add('$line');
      addTearDown(() => debugPrint = before);

      client.stateController.add(
        batch([
          attempt('one', mailboxes: ['mailbox-id']),
          result('zero', RoutingAck.statusStored),
          const RatchetStateUpdate(channelId: 'chat', stateJson: 'new'),
        ]),
      );
      await waitFor(() => client.confirmed.isNotEmpty);

      expect(client.confirmed.single.$2, isTrue);
      expect((await db.select(db.channels).getSingle()).ratchetState, 'new');
      expect(printed, isNotEmpty);
      for (final secret in ['mailbox-id', 'entry', 's1', 'secret', 'INSERT']) {
        expect(printed.join('\n'), isNot(contains(secret)));
      }
    });
  });

  test('the outbox purges when it starts', () async {
    await ways.storeAttempt(attempt('old', at: 1));
    final client = FakeRedPandaClient();
    final outbox = OutboxService(
      MessageRepository(db),
      client,
      GroupRepository(db),
    )..start();
    addTearDown(() async {
      await outbox.dispose();
      await client.disconnect();
    });

    var left = await attempts();
    await waitFor(() {
      unawaited(attempts().then((now) => left = now));
      return left.isEmpty;
    });
  });
}
