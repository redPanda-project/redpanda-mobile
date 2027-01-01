import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/domain/message_way.dart';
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
    expect(asked.noReceipt(1000 + 130000), isFalse);
    expect(asked.noReceipt(1000 + 130001), isTrue);
    expect(notAsked.noReceipt(1000 + 600000), isFalse);
  });

  test('an attempt to the mailbox of the pick-up is shown before a newer '
      'one', () async {
    await ways.storeAttempt(attempt('read', at: 1000, mailboxes: ['b']));
    await ways.storeAttempt(attempt('later', at: 2000, mailboxes: ['a']));
    await ways.storeResult(result('later', RoutingAck.statusStored));
    await (db.update(db.messageWays)..where((t) => t.attemptId.equals('read')))
        .write(const MessageWaysCompanion(pickedUpAt: Value(2500)));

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

    await (db.update(
      db.messageWays,
    )..where((t) => t.attemptId.equals('new'))).write(
      MessageWaysCompanion(
        // after the handing over
        pickedUpAt: Value(DateTime.now().millisecondsSinceEpoch),
      ),
    );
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

  group('the pick-up', () {
    Future<void> pickUp(String mailbox, int at) => ways.storePickUp(
      'chat',
      'm1',
      mailbox,
      at,
      arrived: DateTime.fromMillisecondsSinceEpoch(5000),
    );

    Future<List<(int?, bool?)>> picked() async => [
      for (final way in (await shown())!.ways)
        (way.pickedUpAtMs, way.pickedUpBounded),
    ];

    test('is kept for its mailbox, between sending and arrival', () async {
      await ways.storeAttempt(attempt('x', at: 1000));

      await pickUp('b', 2000);
      expect(await picked(), [(null, null), (2000, false)]);
      await pickUp('b', 10);
      expect(await picked(), [(null, null), (1000, true)]);
      await pickUp('b', 9000);
      expect(await picked(), [(null, null), (5000, true)]);
    });

    test('stays shown when a further attempt is noted after it', () async {
      await ways.storeAttempt(attempt('one', at: 1000));
      await pickUp('a', 2000);
      // handed over before the pick-up, written after it
      await ways.storeAttempt(attempt('two', at: 1500));
      await ways.storeResult(result('two', RoutingAck.statusStored));

      expect(await picked(), [(2000, false), (null, null)]);
    });

    test('is not shown with an attempt handed over after it', () async {
      await ways.storeAttempt(attempt('one', at: 1000));
      await ways.storeAttempt(attempt('two', at: 3000));
      await ways.storeResult(result('two', RoutingAck.statusStored));
      await pickUp('a', 2000);

      expect((await shown())!.handedOverAtMs, 1000);
      expect(await picked(), [(2000, false), (null, null)]);
    });

    test('of a mailbox no way went to changes nothing', () async {
      await ways.storeAttempt(attempt('x', at: 1000));
      await pickUp('z', 2000);
      expect(await picked(), [(null, null), (null, null)]);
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

    ChannelAckUpdate confirmed([String? mailbox]) => ChannelAckUpdate(
      channelId: 'chat',
      messageIdHex: 'm1',
      mailboxIdHex: mailbox,
      timestampMs: mailbox == null ? null : 2000,
    );

    Future<List<(String, String)>> pickedUp() async => [
      for (final row in await db.select(db.messageWays).get())
        if (row.pickedUpAt != null) (row.attemptId, row.mailboxId),
    ];

    /// Returns once everything added before is stored, with what follows.
    Future<void> written() async {
      client.stateController.add(
        const RatchetStateUpdate(channelId: 'chat', stateJson: 'done'),
      );
      String? state;
      await waitFor(() {
        unawaited(
          db
              .select(db.channels)
              .getSingle()
              .then((c) => state = c.ratchetState),
        );
        return state == 'done';
      });
    }

    test(
      'the attempt to the mailbox of the first confirmation is kept',
      () async {
        client.stateController
          ..add(attempt('one', mailboxes: ['c'], at: 1000))
          ..add(attempt('two', at: 1500))
          ..add(confirmed('c'))
          ..add(confirmed('a'));
        await written();

        expect(await pickedUp(), [('one', 'c')]);
        expect(await attempts(), ['one']);
      },
    );

    test('a confirmation without a mailbox says no pick-up, also not a '
        'later one', () async {
      client.stateController
        ..add(attempt('one'))
        ..add(confirmed())
        ..add(confirmed('a'));
      await written();

      expect(await pickedUp(), isEmpty);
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
