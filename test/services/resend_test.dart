import 'dart:async';

import 'package:drift/drift.dart' as drift;
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/repositories/chat_state_repository.dart';
import 'package:redpanda/repositories/conversation_preview_repository.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/domain/resend_plan.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/repositories/message_repository.dart';
import 'package:redpanda/repositories/outbound_handle_repository.dart';
import 'package:redpanda/services/channel_health.dart';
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

  /// The 1:1 chat 'c'; without its row nothing from it is stored.
  Future<void> addChat() => db
      .into(db.channels)
      .insert(
        ChannelsCompanion.insert(
          conversationId: 'c',
          label: 'Ben',
          encryptionKey: '01' * 32,
          authPublicKey: '02' * 32,
        ),
      );

  Future<List<Message>> rows() => (db.select(
    db.messages,
  )..orderBy([(t) => drift.OrderingTerm.asc(t.timestamp)])).get();

  Future<void> write(String text) async {
    await outbox.enqueue(
      conversationId: 'c',
      body: MessageBody(text: text),
    );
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
  body: MessageBody(text: id),
  sentAtMs: sent?.millisecondsSinceEpoch,
  channelId: 'c',
);

RoutingAckUpdate _rAck(String id, int status) => RoutingAckUpdate.ack(
  channelId: 'c',
  messageIdHex: id,
  status: status,
  latencyMs: 1,
);

final _me = 'a' * 64, _one = 'b' * 64, _two = 'c' * 64, _late = 'd' * 64;

void main() {
  late _App a;

  setUp(() async {
    _now = DateTime(2030, 6, 1, 12);
    a = _App();
    await a.addChat();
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
    // The network took it: that says nothing yet.
    expect(a.client.sentMessages.map((m) => m.content), ['m0']);
    await a.outbox.onRoutingAck(
      _rAck((await a.rows()).first.messageId!, RoutingAck.statusStored),
    );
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
    await b.addChat();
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
          body: MessageBody(text: sent.content),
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
    final sub = a.sync.newMessages.listen((m) => announced.add(m.body.text));
    addTearDown(sub.cancel);
    final sent = _now.subtract(const Duration(days: 2));

    await a.receive(_incoming('late', sent: sent));
    await a.receive(_incoming('late', sent: sent));
    await Future<void>.delayed(Duration.zero);

    expect((await a.rows()).single.timestamp, sent);
    expect(announced, ['late']);
  });

  test('when a message arrived is kept beside the time it names', () async {
    final sent = _now.subtract(const Duration(days: 40));

    await a.receive(_incoming('old', sent: sent));
    await a.receive(
      _incoming('ahead', sent: _now.add(const Duration(days: 1))),
    );

    final rows = {for (final r in await a.rows()) r.content: r};
    expect(rows['old']!.timestamp, sent);
    expect(rows['ahead']!.timestamp, _now);
    expect(rows['old']!.arrivedAt, _now);
    expect(rows['ahead']!.arrivedAt, _now);
  });

  test('a late message is unread, and the preview stays the newest', () async {
    await a.receive(_incoming('newer', sent: _now));
    await ChatStateRepository(a.db).markRead('c');

    await a.receive(
      _incoming('late', sent: _now.subtract(const Duration(days: 2))),
    );

    final last = await ConversationPreviewRepository(
      a.db,
    ).watchLastMessages().first;
    expect(last['c']!.content, 'newer');
    expect(await ChatStateRepository(a.db).watchUnreadCounts().first, {'c': 1});
    final shown = await a.repo.watchConversation('c').first;
    expect([for (final r in shown) r.content], ['newer', 'late']);
  });

  test('messages naming the same time keep the order they came in', () async {
    for (final id in ['one', 'two', 'three']) {
      await a.receive(_incoming(id, sent: _now));
    }

    final shown = await a.repo.watchConversation('c').first;
    expect([for (final r in shown) r.content], ['three', 'two', 'one']);
  });

  test('a member heard from gets what it has not confirmed, alone', () async {
    final me = 'a' * 64, one = 'b' * 64, two = 'c' * 64;
    a.client.groupIds.add('c');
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
    final dd = (await a.rows()).single.messageId!;
    a.down = false;

    await a.receive(
      DecryptedMessage(
        id: 'ee',
        body: const MessageBody(text: 'hi'),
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
    await a.repo.markRoutedByNetworkId('c', dd);
    await groups.markReceipt(
      conversationId: 'c',
      messageId: dd,
      memberId: one,
      routed: true,
    );
    _now = _now.add(const Duration(days: 8));
    await a.outbox.runPass();

    expect(a.client.groupTargets.last, {one});
  });

  Future<GroupRepository> group() async {
    a.client.groupIds.add('c');
    final groups = GroupRepository(a.db);
    await groups.insertGroup(
      groupId: 'c',
      label: 'group',
      isAdmin: false,
      myMemberId: _me,
      mySignSeed: '00' * 32,
      myX25519Priv: '00' * 32,
      keyEpoch: 1,
      members: [
        for (final id in [_me, _one, _two])
          GroupMemberInfo(
            memberIdHex: id,
            displayName: id[0],
            x25519PubHex: '00' * 32,
            role: GroupMemberInfo.roleMember,
          ),
      ],
    );
    return groups;
  }

  Future<void> routedRows(int count) => a.db.batch((b) {
    for (var i = 0; i < count; i++) {
      b.insert(
        a.db.messages,
        MessagesCompanion.insert(
          conversationId: 'c',
          content: 'r$i',
          timestamp: _now
              .subtract(const Duration(days: 9))
              .add(Duration(seconds: i)),
          status: MessageStatus.routed,
          type: 0,
          messageId: drift.Value('aa$i'),
        ),
      );
    }
  });

  DecryptedMessage from(String member, String id) => DecryptedMessage(
    id: id,
    body: MessageBody(text: id),
    channelId: 'c',
    senderMemberIdHex: member,
  );

  /// The line of a change which added [member], stored now.
  Future<void> addedLine(String member) => a.db
      .into(a.db.messages)
      .insert(
        MessagesCompanion.insert(
          conversationId: 'c',
          content:
              '{"by":"$_me","added":[["$member","x"]],"removed":[],'
              '"admin":[],"unadmin":[]}',
          timestamp: _now,
          status: MessageStatus.received,
          type: MessageType.groupChange,
          direction: const drift.Value(MessageDirection.incoming),
          messageId: drift.Value('change:$member${_now.day}'),
        ),
      );

  Future<void> join(String member) => a.db
      .into(a.db.groupMembers)
      .insert(
        GroupMembersCompanion.insert(
          groupId: 'c',
          memberId: member,
          displayName: 'x',
          x25519Pub: '00' * 32,
          role: GroupMemberInfo.roleMember,
        ),
      );

  GroupMemberInfo info(String id) => GroupMemberInfo(
    memberIdHex: id,
    displayName: id[0],
    x25519PubHex: '00' * 32,
    role: GroupMemberInfo.roleMember,
  );

  GroupStateUpdate state(
    List<GroupMemberInfo> members, {
    List<GroupChangeLine> lines = const [],
    Set<String> lost = const {},
    int epoch = 1,
  }) => GroupStateUpdate(
    groupId: 'c',
    label: 'group',
    keyEpoch: epoch,
    members: members,
    cryptoStateJson: '{}',
    pendingItems: const [],
    pendingRotations: const {},
    lines: lines,
    lostIds: lost,
  );

  Future<StreamController<ConnectionStatus>> live() async {
    final status = StreamController<ConnectionStatus>.broadcast();
    addTearDown(status.close);
    a.client.connectionStatusOverride = status.stream;
    a.outbox.start();
    status.add(ConnectionStatus.connected);
    await pumpEventQueue();
    await a.outbox.settled;
    return status;
  }

  Future<void> reconnect(StreamController<ConnectionStatus> status) async {
    status.add(ConnectionStatus.disconnected);
    await pumpEventQueue();
    status.add(ConnectionStatus.connected);
    await pumpEventQueue();
    await a.outbox.settled;
  }

  test('reconnects stop at 100, then one per sign of life up to 400, where '
      '"send again" waits for a confirmation', () async {
    final status = await live();
    await a.write('m0');
    await a.write('m1');
    var answered = 0;
    Future<void> expire() async {
      while (answered < a.client.sentMessages.length) {
        final id = a.client.sentMessages[answered++].messageId!;
        await a.outbox.onRoutingAck(_rAck(id, RoutingAck.statusHandleExpired));
        await a.outbox.settled;
      }
    }

    await expire();
    for (var i = 0; i < 200; i++) {
      _now = _now.add(const Duration(minutes: 144));
      await reconnect(status);
      await expire();
    }
    // The two first tries are not counted.
    expect(a.tries, 102);

    Future<void> sign(int i) async {
      await a.receive(_incoming('partner$i'));
      await expire();
    }

    for (var i = 0; i < 5; i++) {
      final before = a.tries;
      _now = _now.add(const Duration(days: 1));
      await sign(i);
      // The one, and its immediate re-sends after the negative R-ACKs stay
      // under the bound.
      expect(a.tries, before + 1);
    }
    for (var i = 5; i < 350; i++) {
      await sign(i);
    }
    expect(a.tries, 402);
    _now = _now.add(const Duration(days: 1));
    await sign(999);
    expect(a.tries, 402);

    final row = (await a.rows()).firstWhere((r) => r.content == 'm0');
    expect(await a.outbox.retryNow(row.id), isFalse);
    expect(await a.outbox.isHeldBack(row.id), isTrue);
    await a.outbox.settled;
    expect(a.tries, 402);
    // Heard from since that message was last tried, or not.
    expect(await a.outbox.heardSinceLastTry(row.id), isTrue);
    _now = _now.add(const Duration(days: 1));
    await a.repo.markRetryAttempt(row.id);
    expect(await a.outbox.heardSinceLastTry(row.id), isFalse);

    await a.write('new');
    await a.outbox.onChannelAck(
      ChannelAckUpdate(
        channelId: 'c',
        messageIdHex: a.client.sentMessages.last.messageId!,
      ),
    );
    await a.outbox.settled;
    expect(a.tries, greaterThan(403));
  });

  test('a new message past the bound keeps its immediate re-sends', () async {
    for (var i = 0; i < 250; i++) {
      await a.repo.noteResend('c', ['']);
    }
    await a.write('new');
    for (var i = 0; i < 3; i++) {
      await a.outbox.onRoutingAck(
        RoutingAckUpdate.timeout(
          channelId: 'c',
          messageIdHex: a.client.sentMessages.first.messageId!,
        ),
      );
      await a.outbox.settled;
    }
    expect(a.tries, 1 + OutboxService.maxImmediateAckRetries);
  });

  for (final (name, status) in <(String, int?)>[
    ('negative', RoutingAck.statusHandleExpired),
    ('missing', null),
  ]) {
    test('one member over the bound, the other R-ACK always $name: a few '
        'sends a day', () async {
      await group();
      a.down = true;
      await a.write('w');
      a.down = false;
      for (var i = 0; i < 100; i++) {
        await a.repo.noteResend('c', [_two]);
      }
      final id = (await a.rows()).single.messageId!;
      a.tries = 0;
      var seen = 0;
      for (var s = 0; s < 24 * 60; s++) {
        _now = _now.add(const Duration(minutes: 1));
        await a.outbox.runPass();
        for (; seen < a.client.groupTargets.length; seen++) {
          await a.outbox.onRoutingAck(
            status == null
                ? RoutingAckUpdate.timeout(
                    channelId: 'c',
                    messageIdHex: id,
                    memberIdHex: _one,
                  )
                : RoutingAckUpdate.ack(
                    channelId: 'c',
                    messageIdHex: id,
                    status: status,
                    latencyMs: 1,
                    memberIdHex: _one,
                  ),
          );
        }
      }
      expect(a.tries, inInclusiveRange(5, 16));
    });
  }

  test('ten members, each comes back alone: the ninth gets all 25', () async {
    final groups = await group();
    final ids = [for (var i = 0; i < 9; i++) '$i' * 64];
    await groups.applyStateUpdate(
      state([info(_me), for (final i in ids) info(i)]),
    );
    for (final i in ids) {
      await a.repo.noteHeard('c', i);
    }
    a.client.unreachable.addAll(ids);
    a.down = true;
    for (var i = 0; i < 25; i++) {
      await a.write('w$i');
    }
    a.down = false;
    final got = <int>[];
    for (final m in ids) {
      a.client.unreachable.remove(m);
      final mine = <String>{};
      for (var k = 0; k < 3; k++) {
        var n = a.client.groupTargets.length;
        await a.receive(from(m, 'hi$m$k'));
        for (; n < a.client.groupTargets.length; n++) {
          if (!a.client.groupTargets[n]!.contains(m)) continue;
          final message = a.client.sentGroupMessages[n];
          mine.add(message.content);
          await a.outbox.onChannelAck(
            ChannelAckUpdate(
              channelId: 'c',
              messageIdHex: message.messageId!,
              memberIdHex: m,
            ),
          );
          await a.outbox.settled;
        }
        _now = _now.add(const Duration(minutes: 20));
      }
      got.add(mine.length);
    }
    expect(got, List.filled(9, 25));
  });

  test('a sign taken by a pass the connection was lost in is kept for every '
      'chat', () async {
    final status = await live();
    for (final c in ['c', 'd', 'e']) {
      for (var i = 0; i < 3; i++) {
        await a.db
            .into(a.db.messages)
            .insert(
              MessagesCompanion.insert(
                conversationId: c,
                content: '$c$i',
                timestamp: _now,
                status: MessageStatus.failed,
                type: 0,
                retryCount: const drift.Value(12),
              ),
            );
      }
    }
    var cut = false;
    a.client.beforeSend = () async {
      if (!cut) {
        cut = true;
        status.add(ConnectionStatus.disconnected);
        await pumpEventQueue();
        throw StateError('gone');
      }
    };
    for (final c in ['c', 'd', 'e']) {
      a.outbox.onSignOfLife(c);
    }
    await a.outbox.settled;
    status.add(ConnectionStatus.connected);
    await pumpEventQueue();
    await a.outbox.settled;

    expect(a.client.sentMessages.map((m) => m.content).toSet(), {
      for (final c in ['c', 'd', 'e'])
        for (var i = 0; i < 3; i++) '$c$i',
    });
  });

  test('a free message cut off by the connection is not given again', () async {
    final status = await live();
    a.down = true;
    await a.write('m0');
    await a.write('m1');
    a.down = false;
    for (var i = 0; i < 250; i++) {
      await a.repo.noteResend('c', ['']);
    }
    a.tries = 0;
    a.client.beforeSend = () async {
      a.tries++;
      status.add(ConnectionStatus.disconnected);
      await pumpEventQueue();
      throw StateError('gone');
    };
    await a.receive(_incoming('hello'));
    for (var i = 0; i < 20; i++) {
      _now = _now.add(const Duration(minutes: 1));
      await reconnect(status);
    }
    expect(a.tries, 1);
  });

  test('a try which encrypted nothing is not counted', () async {
    a.down = true;
    await a.write('m');
    a.down = false;
    for (var i = 0; i < 99; i++) {
      await a.repo.noteResend('c', ['']);
    }
    a.client.sendError = UnknownCounterpartException('c');
    _now = _now.add(const Duration(days: 1));
    await a.outbox.runPass();
    expect((await a.repo.resendBound('c', [''])).isOver(''), isFalse);
    a.client.sendError = StateError('unclear');
    _now = _now.add(const Duration(days: 1));
    await a.outbox.runPass();
    expect((await a.repo.resendBound('c', [''])).isOver(''), isTrue);
  });

  test('a removed member and a left group take their counters along', () async {
    final groups = await group();
    await a.repo.noteResend('c', [_one, _two]);

    await groups.applyStateUpdate(state([info(_me), info(_one)]));
    expect(await a.repo.resendCount('c', _two), 0);
    expect(await a.repo.resendCount('c', _one), 1);

    await groups.deleteGroup('c');
    expect(await a.db.select(a.db.chainCounters).get(), isEmpty);
  });

  test('an own rejoin makes what could still be sent final', () async {
    final groups = await group();
    await a.write('sent');
    a.down = true;
    await a.write('pending');
    await old('given up', 12);
    await old('routed', 1, status: MessageStatus.routed);

    await groups.failWaitingMessages('c');

    final rows = {for (final r in await a.rows()) r.content: r};
    for (final name in ['sent', 'pending', 'given up']) {
      expect(rows[name]!.status, MessageStatus.failed, reason: name);
      expect(isRevivable(rows[name]!, _now), isFalse, reason: name);
    }
    expect(rows['routed']!.status, MessageStatus.routed);

    a.down = false;
    a.tries = 0;
    _now = _now.add(const Duration(days: 8));
    await a.receive(from(_one, 'hi'));
    await a.outbox.runPass();
    expect(a.tries, 0);
  });

  test('written while nobody else is there: sent at once, never '
      'later', () async {
    final groups = await group();
    await groups.applyStateUpdate(state([info(_me)]));
    await a.write('alone');
    expect((await a.rows()).single.status, MessageStatus.sent);
    final tries = a.tries;

    await groups.applyStateUpdate(state([info(_me), info(_one)]));
    for (var i = 0; i < 5; i++) {
      _now = _now.add(const Duration(days: 2));
      await a.outbox.runPass(ignoreBackoff: true);
    }
    await a.receive(from(_one, 'hi'));
    await a.outbox.recoverAfterRestart();
    await a.outbox.runPass();

    expect((await a.rows()).first.status, MessageStatus.sent);
    expect(a.tries, tries);
  });

  test('"send again" passes the first bound', () async {
    a.down = true;
    await a.write('m');
    for (var i = 0; i < 100; i++) {
      await a.repo.noteResend('c', ['']);
    }
    a.down = false;
    a.tries = 0;

    expect(await a.outbox.retryNow((await a.rows()).single.id), isTrue);
    await a.outbox.settled;

    expect(a.tries, 1);
  });

  test('a member over the bound does not hold back the others, a new key '
      'starts the count anew', () async {
    final groups = await group();
    for (var i = 0; i < 150; i++) {
      await a.repo.noteResend('c', [_one, _two]);
    }
    await a.repo.noteConfirmed('c', _one);
    await a.repo.noteHeard('c', _one);
    a.down = true;
    await a.write('w0');
    await a.write('w1');
    a.down = false;

    await a.receive(from(_two, 'back'));
    expect(a.client.groupTargets, [
      {_two},
    ]);
    await a.receive(from(_one, 'one'));
    expect(a.client.groupTargets.skip(1), [
      {_one},
      {_one},
    ]);
    expect((await a.repo.resendBound('c', [_one, _two])).isOver(_two), isTrue);

    // With only that member left to confirm the older ones, the next one is
    // still tried at its time, without a sign of life.
    for (final row in await a.rows()) {
      if (!row.content.startsWith('w')) continue;
      await a.outbox.onChannelAck(
        ChannelAckUpdate(
          channelId: 'c',
          messageIdHex: row.messageId!,
          memberIdHex: _one,
        ),
      );
      await a.outbox.settled;
    }
    a.down = true;
    await a.write('w2');
    a.down = false;
    a.client.groupTargets.clear();
    _now = _now.add(const Duration(hours: 1));
    await a.outbox.runPass();
    expect(a.client.groupTargets, [
      {_one},
    ]);

    await groups.applyStateUpdate(
      state([info(_me), info(_one), info(_two)], epoch: 2),
    );
    expect((await a.repo.resendBound('c', [_one, _two])).isOver(_two), isFalse);
  });

  test(
    'written before the first key: all who are there with it get it',
    () async {
      a.client.groupIds.add('c');
      final groups = GroupRepository(a.db);
      await groups.insertGroup(
        groupId: 'c',
        label: 'group',
        isAdmin: false,
        myMemberId: _me,
        mySignSeed: '00' * 32,
        myX25519Priv: '00' * 32,
        keyEpoch: 0,
        members: [info(_one), info(_me)],
      );
      await a.write('hello all');
      expect(a.tries, 0);
      await groups.applyStateUpdate(
        state([info(_one), info(_two), info(_late), info(_me)]),
      );
      _now = _now.add(const Duration(minutes: 1));
      await a.outbox.runPass();

      expect(a.client.groupTargets, [
        {_one, _two, _late},
      ]);
    },
  );

  test('an add which lost and is made again keeps the message', () async {
    // The lines are stamped with the real time: the message comes after the
    // first one.
    _now = DateTime.now().add(const Duration(minutes: 1));
    final groups = await group();
    GroupChangeLine line(String id) => (
      id: id,
      signerIdHex: _me,
      signerName: '',
      added: [info(_late)],
      removed: const [],
      madeAdmin: const [],
      adminTaken: const [],
      renamedTo: null,
      left: false,
    );
    final all = [info(_me), info(_one), info(_two), info(_late)];
    await groups.applyStateUpdate(state(all, lines: [line('x1')]));
    a.down = true;
    await a.write('m');
    await groups.applyStateUpdate(
      state(all, lines: [line('x2')], lost: {'x1'}),
    );
    // The line made again is newer than the message.
    await (a.db.update(
      a.db.messages,
    )..where((t) => t.type.equals(MessageType.groupChange))).write(
      MessagesCompanion(
        timestamp: drift.Value(_now.add(const Duration(minutes: 1))),
      ),
    );
    a.down = false;
    _now = _now.add(const Duration(minutes: 2));
    await a.outbox.runPass();

    expect(a.client.groupTargets.last, {_one, _two, _late});
  });

  test('a try cut off by the connection counts', () async {
    final status = await live();
    a.client.beforeSend = () async {
      a.tries++;
      status.add(ConnectionStatus.disconnected);
      await pumpEventQueue();
      throw StateError('gone');
    };
    await a.write('m');
    for (var i = 0; i < 28; i++) {
      _now = _now.add(const Duration(days: 1));
      for (var j = 0; j < 20; j++) {
        await reconnect(status);
      }
    }
    // Early only while the wait is short: then once per hour or less often.
    expect(a.tries, inInclusiveRange(28, 45));
    // All but the first are counted.
    for (var i = a.tries - 1; i < 99; i++) {
      await a.repo.noteResend('c', ['']);
    }
    expect((await a.repo.resendBound('c', [''])).isOver(''), isFalse);
    await a.repo.noteResend('c', ['']);
    expect((await a.repo.resendBound('c', [''])).isOver(''), isTrue);
  });

  test('a run cut off by the connection goes on after it', () async {
    final status = await live();
    for (var i = 0; i < 10; i++) {
      await old('f$i', 12);
    }
    a.client.beforeSend = () async {
      if (++a.tries == 3) {
        status.add(ConnectionStatus.disconnected);
        await pumpEventQueue();
        throw StateError('gone');
      }
    };
    await a.receive(_incoming('hello'));
    status.add(ConnectionStatus.connected);
    await pumpEventQueue();
    await a.outbox.settled;

    expect(a.client.sentMessages.map((m) => m.content).toSet(), {
      for (var i = 0; i < 10; i++) 'f$i',
    });
  });

  // The client says "not registered" of any id it holds nothing of.
  test('a chat without keys counts its try', () async {
    a.down = true;
    await a.write('m');
    a.down = false;
    for (var i = 0; i < 99; i++) {
      await a.repo.noteResend('c', ['']);
    }
    a.client.sendError = GroupNotRegisteredException('c', 'no keys');
    _now = _now.add(const Duration(days: 1));
    await a.outbox.runPass();
    expect((await a.repo.resendBound('c', [''])).isOver(''), isTrue);
  });

  test('a group not registered yet does not count its try', () async {
    await group();
    a.down = true;
    await a.write('m');
    a.down = false;
    for (var i = 0; i < 99; i++) {
      await a.repo.noteResend('c', [_one, _two]);
    }
    a.client.groupSendError = GroupNotRegisteredException('c', 'not yet');
    _now = _now.add(const Duration(days: 1));
    await a.outbox.runPass();
    expect((await a.repo.resendBound('c', [_one, _two])).isOver(_two), isFalse);
    a.client.groupSendError = StateError('unclear');
    _now = _now.add(const Duration(days: 1));
    await a.outbox.runPass();
    expect((await a.repo.resendBound('c', [_one, _two])).isOver(_two), isTrue);
  });

  test('nothing is taken up again in a group one is out of', () async {
    await old('m', 12);

    final rows = await a.rows();

    expect(ConversationStats.fromMessages(rows, _now).pendingCount, 1);
    final out = ConversationStats.fromMessages(rows, _now, isOut: true);
    expect(out.pendingCount, 0);
    expect(out.failedCount, 1);
  });

  for (final (name, status) in <(String, int?)>[
    ('expired', RoutingAck.statusHandleExpired),
    ('full', RoutingAck.statusMailboxFull),
    ('missing', null),
  ]) {
    test('the network accepts, every R-ACK $name: a few dozen tries', () async {
      a.down = true;
      for (var i = 0; i < 60; i++) {
        await a.write('m$i');
      }
      a.down = false;
      a.tries = 0;
      var answered = 0;
      final end = _now.add(const Duration(days: 5));
      while (_now.isBefore(end)) {
        _now = _now.add(const Duration(minutes: 5));
        await a.outbox.runPass();
        await a.outbox.settled;
        while (answered < a.client.sentMessages.length) {
          final id = a.client.sentMessages[answered++].messageId!;
          await a.outbox.onRoutingAck(
            status == null
                ? RoutingAckUpdate.timeout(channelId: 'c', messageIdHex: id)
                : _rAck(id, status),
          );
          await a.outbox.settled;
        }
      }
      expect(a.tries, inInclusiveRange(5, 40));
    });
  }

  test('600 routed ones after the update and a silent partner: one a '
      'day', () async {
    await routedRows(600);
    for (var i = 0; i < 5 * 24; i++) {
      _now = _now.add(const Duration(hours: 1));
      await a.outbox.runPass();
    }
    expect(a.tries, inInclusiveRange(4, 5));
  });

  test('old routed ones do not take the place of a waiting one', () async {
    await routedRows(200);
    a.down = true;
    await a.write('today');
    a.down = false;
    _now = _now.add(const Duration(minutes: 1));
    await a.outbox.runPass();
    expect(a.client.sentMessages.map((m) => m.content), contains('today'));
  });

  test('in a group with one member who never answers, routed ones go one a '
      'day', () async {
    final groups = await group();
    await routedRows(50);
    for (var i = 0; i < 50; i++) {
      await groups.markReceipt(
        conversationId: 'c',
        messageId: 'aa$i',
        memberId: _one,
        routed: true,
        delivered: true,
      );
      await groups.markReceipt(
        conversationId: 'c',
        messageId: 'aa$i',
        memberId: _two,
        routed: true,
      );
    }
    for (var i = 0; i < 5 * 24; i++) {
      _now = _now.add(const Duration(hours: 1));
      await a.outbox.runPass();
    }
    expect(a.tries, inInclusiveRange(4, 5));
  });

  test('after 100 resends each sign of life lets one go, a confirmation '
      'frees the rest', () async {
    await routedRows(300);

    await a.receive(_incoming('hello'));
    expect(a.tries, 100);
    await a.receive(_incoming('again'));
    expect(a.tries, 101);

    // A new message is not held back.
    await a.write('new');
    expect(a.tries, 102);

    await a.outbox.onChannelAck(
      ChannelAckUpdate(
        channelId: 'c',
        messageIdHex: (await a.rows()).last.messageId!,
      ),
    );
    await a.outbox.settled;
    expect(a.tries, 202);
  });

  test('members who are there but confirm nothing get one for each sign '
      'from 100 resends on', () async {
    final groups = await group();
    await routedRows(300);
    for (var i = 0; i < 300; i++) {
      for (final member in [_one, _two]) {
        await groups.markReceipt(
          conversationId: 'c',
          messageId: 'aa$i',
          memberId: member,
          routed: true,
        );
      }
    }
    await a.receive(from(_one, 'e1'));
    await a.receive(from(_two, 'e2'));
    await a.receive(from(_one, 'e3'));
    expect(a.tries, 102);
  });

  test('a member without a mailbox does not multiply the sends', () async {
    await group();
    a.down = true;
    for (var i = 0; i < 60; i++) {
      await a.write('m$i');
    }
    a.down = false;
    a.tries = 0;
    a.client.unreachable.add(_two);
    final ids = [for (final row in await a.rows()) row.messageId!];

    await a.receive(from(_one, 'hi'));
    for (final id in ids) {
      await a.outbox.onChannelAck(
        ChannelAckUpdate(channelId: 'c', messageIdHex: id, memberIdHex: _one),
      );
      await a.outbox.settled;
    }

    expect(a.tries, inInclusiveRange(60, 62));
  });

  test('who was added after a message was written does not get it', () async {
    final groups = await group();
    a.down = true;
    await a.write('before');
    final id = (await a.rows()).single.messageId!;
    _now = _now.add(const Duration(days: 20));
    await join(_late);
    await addedLine(_late);
    // Removed and added again.
    await groups.applyStateUpdate(state([info(_me), info(_one), info(_late)]));
    await groups.applyStateUpdate(
      state([info(_me), info(_one), info(_two), info(_late)]),
    );
    a.down = false;

    await a.receive(from(_late, 'hi'));
    await a.receive(from(_one, 'ho'));
    _now = _now.add(const Duration(days: 1));
    await a.outbox.runPass();

    expect(a.client.groupTargets, isNotEmpty);
    for (final targets in a.client.groupTargets) {
      expect(targets, {_one});
    }
    // Nor is their confirmation waited for.
    await a.outbox.onChannelAck(
      ChannelAckUpdate(channelId: 'c', messageIdHex: id, memberIdHex: _one),
    );
    await a.outbox.settled;
    expect(
      (await a.db.select(a.db.messages).get())
          .firstWhere((m) => m.content == 'before')
          .status,
      MessageStatus.delivered,
    );
    expect(groups, isNotNull);
  });

  test('a message of an earlier version goes to those of then', () async {
    await group();
    await old('legacy', 3, status: MessageStatus.pending);
    a.down = true;
    await a.outbox.runPass(ignoreBackoff: true);
    // No line says when they joined: after the first pass is too late.
    await join(_late);
    a.down = false;

    await a.receive(from(_late, 'hi'));
    await a.receive(from(_one, 'ho'));

    expect(a.client.groupTargets, [
      {_one},
    ]);
  });

  test('not connected: nothing is encrypted and no turn is used', () async {
    final status = StreamController<ConnectionStatus>();
    addTearDown(status.close);
    a.client.connectionStatusOverride = status.stream;
    a.outbox.start();
    status.add(ConnectionStatus.disconnected);
    await pumpEventQueue();

    await a.write('m');
    await old('waiting', 3, status: MessageStatus.pending);
    for (var i = 0; i < 20; i++) {
      _now = _now.add(const Duration(days: 1));
      await a.outbox.runPass(ignoreBackoff: true);
    }
    expect(a.tries, 0);
    expect((await a.rows()).map((m) => m.retryCount), unorderedEquals([0, 3]));

    status.add(ConnectionStatus.connected);
    await pumpEventQueue();
    await a.outbox.settled;
    expect(a.tries, 2);
  });

  test('too large does not stop the run', () async {
    a.down = true;
    for (var i = 0; i < 5; i++) {
      await a.write('m$i');
    }
    a.down = false;
    var n = 0;
    a.client.beforeSend = () async {
      if (n++ == 0) throw DepositException(DepositStatus.badRequest);
    };

    await a.receive(_incoming('hello'));

    expect(a.client.sentMessages, hasLength(4));
  });

  test('a try that timed out leaves the id for the next one', () async {
    a.client.sendError = TimeoutException('isolate');
    await a.write('m');
    final id = (await a.rows()).single.messageId;
    a.client.sendError = null;
    _now = _now.add(const Duration(minutes: 1));
    await a.outbox.runPass();

    expect(id, hasLength(32));
    expect(a.client.sentMessages.single.messageId, id);
  });

  test('a new message goes before the rest of a run', () async {
    a.down = true;
    for (var i = 0; i < 30; i++) {
      await a.write('m$i');
    }
    a.down = false;
    var n = 0;
    a.client.beforeSend = () async {
      if (++n == 2) {
        await a.outbox.enqueue(
          conversationId: 'c',
          body: const MessageBody(text: 'NEW'),
        );
      }
    };

    await a.receive(_incoming('hello'));

    final sent = [for (final m in a.client.sentMessages) m.content];
    expect(sent, hasLength(31));
    expect(sent.indexOf('NEW'), 2);
  });

  test('old settled messages are not read', () async {
    await a.db.batch((b) {
      for (var i = 0; i < 20000; i++) {
        b.insert(
          a.db.messages,
          MessagesCompanion.insert(
            conversationId: 'c${i % 20}',
            content: 'x' * 100,
            timestamp: _now.subtract(const Duration(days: 400)),
            status: i.isEven ? MessageStatus.routed : MessageStatus.failed,
            type: 0,
            messageId: drift.Value('i$i'),
          ),
        );
      }
    });
    await routedRows(1);

    final watch = Stopwatch()..start();
    for (var i = 0; i < 5; i++) {
      expect(await a.repo.getUnsettledMessages(), hasLength(1));
    }
    printOnFailure('read: ${watch.elapsedMilliseconds / 5} ms');
    // ignore: avoid_print
    print('read of 20000 old rows: ${watch.elapsedMilliseconds / 5} ms');
  });
}
