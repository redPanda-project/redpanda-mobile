import 'package:drift/drift.dart' as drift;
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/repositories/message_repository.dart';
import 'package:redpanda/repositories/outbound_handle_repository.dart';
import 'package:redpanda/services/message_sync_service.dart';
import 'package:redpanda/services/outbox_service.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/test_database.dart';

var _now = DateTime(2030, 6, 1, 12);

/// One side of a chat: its database, outbox and persistence.
class _App {
  final db = createTestDatabase();
  final client = FakeRedPandaClient();
  late final repo = MessageRepository(db, now: () => _now);
  late OutboxService outbox = OutboxService(repo, client, GroupRepository(db));
  late final sync = MessageSyncService(
    client,
    repo,
    OutboundHandleRepository(db),
    db,
    GroupRepository(db),
    outbox,
  );

  /// Every try, whether the network took it or not: at most this many
  /// ratchet counters are used.
  var tries = 0;
  var down = false;

  _App() {
    client.beforeSend = () async {
      tries++;
      if (down) throw DepositException('no route');
    };
  }

  Future<List<Message>> rows() => (db.select(
    db.messages,
  )..orderBy([(t) => drift.OrderingTerm.asc(t.timestamp)])).get();

  Future<void> write(String text) async {
    await outbox.enqueue(conversationId: 'c', content: text);
    await outbox.settled;
  }

  /// Passes over [time], one every [step].
  Future<void> wait(Duration time, Duration step) async {
    final end = _now.add(time);
    while (_now.isBefore(end)) {
      _now = _now.add(step);
      await outbox.runPass();
    }
  }

  Future<void> receive(DecryptedMessage message) async {
    await sync.handleIncomingMessage(message);
    await outbox.settled;
  }

  Future<void> close() async {
    await outbox.dispose();
    await db.close();
  }
}

DecryptedMessage _incoming(String id, {DateTime? sent}) => DecryptedMessage(
  id: id,
  content: id,
  receivedAtMs: _now.millisecondsSinceEpoch,
  sentAtMs: sent?.millisecondsSinceEpoch,
  channelId: 'c',
);

void main() {
  late _App a;

  setUp(() {
    _now = DateTime(2030, 6, 1, 12);
    a = _App();
  });

  tearDown(() => a.close());

  Future<int> old(
    String text,
    int tries, {
    int status = MessageStatus.failed,
  }) => a.db
      .into(a.db.messages)
      .insert(
        MessagesCompanion.insert(
          conversationId: 'c',
          content: text,
          timestamp: _now,
          status: status,
          type: 0,
          retryCount: drift.Value(tries),
        ),
      );

  test('five days away, 60 waiting, one sign of life: each goes once, in '
      'order, with its time', () async {
    a.down = true;
    await old('given up', 12);
    await old('too large', -1);
    for (var i = 0; i < 60; i++) {
      _now = _now.add(const Duration(seconds: 2));
      await a.write('m$i');
    }
    await a.wait(const Duration(days: 5), const Duration(minutes: 30));
    final whileAway = a.tries;
    a.down = false;

    await a.receive(_incoming('hello'));

    expect(a.client.sentMessages.map((m) => m.content), [
      'given up',
      for (var i = 0; i < 60; i++) 'm$i',
    ]);
    final rows = await a.rows();
    expect(a.client.sentTimes, [
      for (final row in rows)
        if (row.content == 'given up' || row.content.startsWith('m'))
          row.timestamp.millisecondsSinceEpoch,
    ]);
    // 60 first tries, the probes of the oldest, 61 that got through.
    expect(whileAway, inInclusiveRange(75, 90));
    expect(a.tries, whileAway + 61);
    expect(a.tries, lessThan(160));
  });

  test('the probe getting through takes the others along, after a restart '
      'too', () async {
    a.down = true;
    for (var i = 0; i < 5; i++) {
      _now = _now.add(const Duration(seconds: 2));
      await a.write('m$i');
    }
    // Not yet at their own times: only the probe brings them along.
    await (a.db.update(a.db.messages)
          ..where((t) => t.content.equals('m0').not()))
        .write(const MessagesCompanion(retryCount: drift.Value(8)));
    await a.outbox.dispose();
    a.outbox = OutboxService(a.repo, a.client, GroupRepository(a.db));
    a.down = false;
    _now = _now.add(const Duration(minutes: 1));

    await a.outbox.runPass();
    await a.outbox.settled;

    expect(a.client.sentMessages.map((m) => m.content), [
      'm0',
      'm1',
      'm2',
      'm3',
      'm4',
    ]);
  });

  test('a run stops at the first failure', () async {
    a.down = true;
    for (var i = 0; i < 5; i++) {
      await a.write('m$i');
    }
    a.tries = 0;

    await a.receive(_incoming('hello'));

    expect(a.tries, 1);
  });

  test('clock forward and back: what was given up is taken up again', () async {
    a.down = true;
    await a.write('m');
    final start = _now;
    _now = start.add(const Duration(days: 400));
    await a.outbox.runPass();
    expect((await a.rows()).single.status, MessageStatus.failed);

    _now = start.subtract(const Duration(days: 1));
    a.down = false;
    await a.receive(_incoming('hello'));

    expect(a.client.sentMessages, hasLength(1));
  });

  test('a confirmation arriving during a run is not sent again', () async {
    a.down = true;
    await a.write('m0');
    await old('m1', 1, status: MessageStatus.pending);
    final second = (await a.rows()).last;
    await (a.db.update(a.db.messages)..where((t) => t.id.equals(second.id)))
        .write(const MessagesCompanion(messageId: drift.Value('bb')));
    a.down = false;
    a.client.beforeSend = () async {
      a.client.beforeSend = null;
      await a.outbox.onChannelAck(
        const ChannelAckUpdate(channelId: 'c', messageIdHex: 'bb'),
      );
    };

    await a.receive(_incoming('hello'));

    expect(a.client.sentMessages.map((m) => m.content), ['m0']);
    expect(
      (await a.rows()).map((m) => m.status),
      contains(MessageStatus.delivered),
    );
  });

  test('a confirmation seen before is no sign of life', () async {
    await a.write('confirmed');
    final id = (await a.rows()).single.messageId!;
    a.down = true;
    await a.write('waiting');
    a.tries = 0;
    final ack = ChannelAckUpdate(channelId: 'c', messageIdHex: id);

    await a.outbox.onChannelAck(ack);
    await a.outbox.settled;
    await a.outbox.onChannelAck(ack);
    await a.outbox.settled;

    expect(a.tries, 1);
  });

  test('a routed one is sent again only after the mailbox period and a sign '
      'of life', () async {
    await a.write('m');
    final id = (await a.rows()).single.messageId!;
    await a.outbox.onRoutingAck(
      RoutingAckUpdate.ack(
        channelId: 'c',
        messageIdHex: id,
        status: RoutingAck.statusStored,
        latencyMs: 1,
      ),
    );

    _now = _now.add(const Duration(days: 6));
    await a.receive(_incoming('one'));
    expect(a.client.sentMessages, hasLength(1));

    _now = _now.add(const Duration(days: 2));
    await a.receive(_incoming('two'));
    await a.receive(_incoming('three'));
    expect(a.client.sentMessages, hasLength(2));
    expect(a.client.sentMessages.last.messageId, id);
    expect((await a.rows()).first.status, MessageStatus.routed);
  });

  test('two apps do not wake each other for ever', () async {
    final b = _App();
    addTearDown(b.close);
    a.down = b.down = true;
    for (var i = 0; i < 5; i++) {
      await a.write('a$i');
      await b.write('b$i');
    }
    for (final app in [a, b]) {
      for (final row in await app.rows()) {
        await app.repo.setNetworkMessageId(row.id, 'id-${row.content}');
      }
    }
    a.down = b.down = false;

    // Carries what one side sent to the other until nothing moves; the other
    // stores it and confirms it, a second copy too.
    var carried = 0;
    Future<bool> carry(_App from, _App to, int done) async {
      if (from.client.sentMessages.length <= done) return false;
      final sent = from.client.sentMessages[done];
      final id =
          sent.messageId ??
          (await from.rows())
              .firstWhere((r) => r.content == sent.content)
              .messageId!;
      await to.receive(
        DecryptedMessage(
          id: id,
          content: sent.content,
          receivedAtMs: _now.millisecondsSinceEpoch,
          channelId: 'c',
        ),
      );
      await from.outbox.onChannelAck(
        ChannelAckUpdate(channelId: 'c', messageIdHex: id),
      );
      await from.outbox.settled;
      carried++;
      return true;
    }

    var fromA = 0, fromB = 0;
    await a.receive(_incoming('wake'));
    while (carried < 100) {
      if (await carry(a, b, fromA)) {
        fromA++;
      } else if (await carry(b, a, fromB)) {
        fromB++;
      } else {
        break;
      }
    }

    expect(carried, 10);
    expect(a.tries + b.tries, 20);
    for (final app in [a, b]) {
      expect(
        (await app.rows()).where((r) => r.status == MessageStatus.delivered),
        hasLength(5),
      );
    }
  });

  test('a late copy lands in its old place and is announced once', () async {
    final announced = <String>[];
    final sub = a.sync.newMessages.listen((m) => announced.add(m.content));
    addTearDown(sub.cancel);
    final sent = _now.subtract(const Duration(days: 2));

    await a.receive(_incoming('late', sent: sent));
    await a.receive(_incoming('late', sent: sent));
    await Future<void>.delayed(Duration.zero);

    expect((await a.rows()).single.timestamp, sent);
    expect(announced, ['late']);
  });

  test('a member heard from gets what it has not confirmed, alone', () async {
    final me = 'a' * 64, one = 'b' * 64, two = 'c' * 64;
    final groups = GroupRepository(a.db);
    await groups.insertGroup(
      groupId: 'c',
      label: 'group',
      isAdmin: false,
      myMemberId: me,
      mySignSeed: '00' * 32,
      myX25519Priv: '00' * 32,
      keyEpoch: 1,
      members: [
        for (final id in [me, one, two])
          GroupMemberInfo(
            memberIdHex: id,
            displayName: id[0],
            x25519PubHex: '00' * 32,
            role: GroupMemberInfo.roleMember,
          ),
      ],
    );
    a.down = true;
    await a.write('m');
    await a.repo.setNetworkMessageId((await a.rows()).single.id, 'dd');
    a.down = false;

    await a.receive(
      DecryptedMessage(
        id: 'ee',
        content: 'hi',
        receivedAtMs: _now.millisecondsSinceEpoch,
        channelId: 'c',
        senderMemberIdHex: one,
      ),
    );

    expect(a.client.groupTargets, [
      {one},
    ]);
    // The other member has no copy yet.
    final row = (await a.rows()).firstWhere((r) => r.content == 'm');
    expect(row.status, MessageStatus.pending);

    // Once in their mailboxes, only those who got it then are asked again,
    // not whoever has no receipt: they joined later.
    await a.repo.markRoutedByNetworkId('c', 'dd');
    await groups.markReceipt(
      conversationId: 'c',
      messageId: 'dd',
      memberId: one,
      routed: true,
    );
    _now = _now.add(const Duration(days: 8));
    await a.outbox.runPass();

    expect(a.client.groupTargets.last, {one});
  });
}
