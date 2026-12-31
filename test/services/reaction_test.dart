import 'dart:async';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/domain/resend_plan.dart';
import 'package:redpanda/repositories/chat_state_repository.dart';
import 'package:redpanda/repositories/conversation_preview_repository.dart';
import 'package:redpanda/repositories/message_repository.dart';
import 'package:redpanda/repositories/reaction_repository.dart';
import 'package:redpanda/services/outbox_service.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/reaction_world.dart';

final _message = 'aa' * 16;

String _id(int n) => n.toRadixString(16).padLeft(32, '0');

/// [side] has the message [_message] of the other one.
Future<void> _have(Side side) => side.messages.insertIncomingIfNew(
  messageId: _message,
  conversationId: side.world.chat,
  body: const MessageBody(text: 'hi'),
  timestamp: side.wall,
);

/// A reaction of the contact (in a group of [from]) arrives at [side].
Future<void> _arrives(
  Side side, {
  required String id,
  required int sentAtMs,
  String? target,
  ReactionKind kind = ReactionKind.heart,
  String? from,
}) => side.sync.handleIncomingMessage(
  DecryptedMessage(
    id: id,
    channelId: side.world.chat,
    body: MessageBody(
      text: '',
      reaction: Reaction(target: target ?? _message, kind: kind),
    ),
    sentAtMs: sentAtMs,
    senderMemberIdHex: from,
  ),
);

Future<List<ReactionRow>> _stored(Side side) =>
    side.db.select(side.db.reactions).get();

Future<List<Message>> _carriers(Side side) async => [
  for (final m in await side.rows())
    if (m.type == MessageType.reaction) m,
];

Future<bool> _react(Side side, ReactionKind kind, [String? target]) async {
  final done = await side.outbox.react(
    side.world.chat,
    target ?? _message,
    kind,
  );
  await side.outbox.settled;
  return done;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  late World w;
  late Side mia;
  setUp(() async {
    w = await World.create();
    mia = w.sides.first;
    await _have(mia);
  });

  test(
    'a reaction is sent with its own time and id and not reported',
    () async {
      final reports = <DeliveryAttempt>[];
      final sub = mia.outbox.attempts.listen(reports.add);
      w.time = const Duration(milliseconds: 1234);

      expect(await _react(mia, ReactionKind.heart), isTrue);

      final row = (await _stored(mia)).single;
      final carrier = (await _carriers(mia)).single;
      expect((row.memberId, row.kind), ('me', ReactionKind.heart.index));
      expect(row.sentAtMs, mia.wall.millisecondsSinceEpoch);
      expect(carrier.messageId, row.reactionId);
      expect(carrier.status, MessageStatus.sent);
      expect(reports, isEmpty);
      await w.advance(const Duration(seconds: 5));
      final got = (await _stored(w.sides.last)).single;
      expect(
        (got.sentAtMs, got.reactionId, got.memberId),
        (row.sentAtMs, row.reactionId, ''),
      );
      await sub.cancel();
    },
  );

  test('the same takes back, another replaces; always newer', () async {
    w.time = const Duration(days: 2);
    await _react(mia, ReactionKind.heart);
    final first = (await _stored(mia)).single.sentAtMs;
    mia.skew = const Duration(days: -1);

    await _react(mia, ReactionKind.heart);
    var row = (await _stored(mia)).single;
    expect((row.kind, row.sentAtMs), (ReactionKind.none.index, first + 1));
    expect(await _react(mia, ReactionKind.none), isFalse);

    await _react(mia, ReactionKind.sad);
    row = (await _stored(mia)).single;
    expect((row.kind, row.sentAtMs), (ReactionKind.sad.index, first + 2));
    expect((await _carriers(mia)).single.messageId, row.reactionId);
  });

  test('what replaces an unconfirmed try is not new', () async {
    await _react(mia, ReactionKind.heart);
    await _react(mia, ReactionKind.sad);
    final second = (await _carriers(mia)).single;
    expect(second.retryCount, greaterThan(0));

    await mia.messages.markDeliveredByNetworkId(w.chat, second.messageId!);
    await _react(mia, ReactionKind.laugh);
    final third = (await _carriers(mia)).single;
    expect(third.retryCount, 0);
  });

  test('replaced while being sent, it counts as tried', () async {
    final sending = Completer<void>();
    final release = Completer<void>();
    w.duringSend = (_) {
      w.duringSend = null;
      sending.complete();
      return release.future;
    };
    await mia.outbox.react(w.chat, _message, ReactionKind.heart);
    await sending.future;

    await mia.outbox.react(w.chat, _message, ReactionKind.sad);
    expect((await _carriers(mia)).single.retryCount, 1);
    release.complete();
    await mia.outbox.settled;
  });

  test('a change does not wait behind a text for one who is gone', () async {
    final g = await World.create(group: true);
    final [me, present, gone] = g.sides;
    await _have(me);
    await _have(present);
    gone.full = true;
    await me.write('waiting');
    await g.advance(const Duration(minutes: 5));
    await _react(me, ReactionKind.heart);
    await g.advance(const Duration(minutes: 5));

    await _react(me, ReactionKind.sad);
    await g.advance(const Duration(minutes: 5));

    expect((await present.shown()).values, [ReactionKind.sad.index]);
  });

  for (final group in [false, true]) {
    test('tapping on with nobody there ends at the bound, '
        '${group ? 'group' : '1:1'}', () async {
      final b = await World.create(group: group);
      final me = b.sides.first;
      await _have(me);
      for (final other in b.sides.skip(1)) {
        other.connected = false;
      }
      var taps = 0;
      Future<void> tap() => me.outbox.react(
        b.chat,
        _message,
        ReactionKind.values[1 + taps++ % 2],
      );
      // Each tap falls into the send of the one before.
      b.duringSend = (_) async {
        if (taps < 150) await tap();
      };
      while (taps < 150) {
        await tap();
        await me.outbox.settled;
      }

      // The first one was new.
      expect(me.sends, maxUnconfirmedResends + 1);
      final member = group ? b.sides.last.id : '';
      expect(
        await me.messages.resendCount(b.chat, member),
        maxUnconfirmedResends,
      );
    });
  }

  test('at the bound a replacement waits', () async {
    await _react(mia, ReactionKind.heart);
    for (var i = 0; i < maxUnconfirmedResends; i++) {
      await mia.messages.noteResend(w.chat, const ['']);
    }

    await _react(mia, ReactionKind.sad);

    final carrier = (await _carriers(mia)).single;
    expect(carrier.status, MessageStatus.pending);
    expect(carrier.lastRetryAt, isNull);
  });

  test('only to a message of a person in a chat which is there', () async {
    await mia.db
        .into(mia.db.messages)
        .insert(
          MessagesCompanion.insert(
            conversationId: w.chat,
            content: '{}',
            timestamp: mia.wall,
            status: MessageStatus.received,
            type: MessageType.groupChange,
            messageId: Value(_id(1)),
          ),
        );
    expect(await _react(mia, ReactionKind.heart, _id(1)), isFalse);
    expect(await _react(mia, ReactionKind.heart, _id(2)), isFalse);
    await _react(mia, ReactionKind.heart);
    final carrier = (await _carriers(mia)).single;
    expect(await _react(mia, ReactionKind.heart, carrier.messageId), isFalse);

    await mia.db.delete(mia.db.channels).go();
    expect(await _react(mia, ReactionKind.sad), isFalse);
  });

  test('not in a group one is out of', () async {
    final g = await World.create(group: true);
    final side = g.sides.first;
    await _have(side);
    await side.db
        .update(side.db.groupChannels)
        .write(const GroupChannelsCompanion(isOut: Value(true)));
    expect(await _react(side, ReactionKind.heart), isFalse);
  });

  test('a carrier without its reaction goes unsent and uncounted', () async {
    mia.connected = false;
    await _react(mia, ReactionKind.heart);
    await mia.db.delete(mia.db.reactions).go();
    mia.connected = true;
    w.time = const Duration(hours: 1);

    await mia.outbox.runPass();

    expect(await _carriers(mia), isEmpty);
    expect(w.mail, isEmpty);
    expect(await mia.messages.resendCount(w.chat, ''), 0);
  });

  test('the newer by time and id wins, anything else does nothing', () async {
    var heard = 0;
    mia.messages.onHeard = (_) => heard++;
    var announced = 0;
    final sub = mia.sync.newMessages.listen((_) => announced++);
    await _arrives(mia, id: _id(5), sentAtMs: 100);
    expect(heard, 1);

    await _arrives(mia, id: _id(5), sentAtMs: 100);
    await _arrives(mia, id: _id(4), sentAtMs: 100, kind: ReactionKind.sad);
    await _arrives(mia, id: _id(9), sentAtMs: 99, kind: ReactionKind.sad);
    expect(heard, 1);
    expect((await _stored(mia)).single.kind, ReactionKind.heart.index);

    await _arrives(mia, id: _id(6), sentAtMs: 100, kind: ReactionKind.laugh);
    expect((await _stored(mia)).single.kind, ReactionKind.laugh.index);
    await _arrives(mia, id: _id(1), sentAtMs: 101, kind: ReactionKind.none);
    expect((await _stored(mia)).single.kind, ReactionKind.none.index);
    expect(heard, 3);
    expect(announced, 0);
    expect(await mia.rows(), hasLength(1));
    await sub.cancel();
  });

  test('a reaction leaves overview, unread count and strip alone', () async {
    final previews = ConversationPreviewRepository(mia.db);
    final chats = ChatStateRepository(mia.db);
    var announced = 0;
    final sub = mia.sync.newMessages.listen((_) => announced++);
    Future<Object> overview() async => (
      (await previews.watchLastMessages().first)
          .map((chat, last) => MapEntry(chat, (last.content, last.time)))
          .toString(),
      (await chats.watchUnreadCounts().first).toString(),
    );
    final before = await overview();

    await _arrives(mia, id: _id(1), sentAtMs: 10);
    await pumpEventQueue();

    expect((await _stored(mia)).single.kind, ReactionKind.heart.index);
    expect(await overview(), before);
    expect(announced, 0);
    await sub.cancel();
  });

  test('unusable, about a line or for no chat: nothing', () async {
    await mia.sync.handleIncomingMessage(
      DecryptedMessage(
        id: _id(1),
        channelId: w.chat,
        body: const MessageBody(text: 'x', reaction: Reaction.unusable()),
        sentAtMs: 1,
      ),
    );
    await _react(mia, ReactionKind.heart);
    final carrier = (await _carriers(mia)).single;
    await _arrives(mia, id: _id(2), sentAtMs: 1, target: carrier.messageId);
    await mia.db.delete(mia.db.channels).go();
    await _arrives(mia, id: _id(3), sentAtMs: 1);

    expect((await _stored(mia)).map((r) => r.memberId), ['me']);
    expect(await mia.rows(), hasLength(2));
  });

  test('for unknown messages only so many, the smallest giving way', () async {
    for (var i = 1; i <= unknownTargetBound; i++) {
      await _arrives(mia, id: _id(i), sentAtMs: 100 + i, target: _id(1000 + i));
    }
    var heard = 0;
    mia.messages.onHeard = (_) => heard++;

    await _arrives(mia, id: _id(500), sentAtMs: 1, target: _id(2000));
    expect(heard, 0);
    await _arrives(mia, id: _id(501), sentAtMs: 500, target: _id(2001));
    // A known message is beside the bound.
    await _arrives(mia, id: _id(502), sentAtMs: 2);

    final targets = {for (final r in await _stored(mia)) r.targetId};
    expect(targets, hasLength(unknownTargetBound + 1));
    expect(targets, containsAll([_message, _id(2001), _id(1002)]));
    expect(targets, isNot(contains(_id(1001))));
    expect(targets, isNot(contains(_id(2000))));
  });

  test('those for unknown messages lapse after 30 days', () async {
    await _arrives(mia, id: _id(1), sentAtMs: 1, target: _id(100));
    await _arrives(mia, id: _id(2), sentAtMs: 2);
    mia.skew = const Duration(days: 100);
    await _arrives(mia, id: _id(3), sentAtMs: 3, target: _id(101));
    // Stored with a time which is ahead once the clock is right again.
    mia.skew = Duration.zero;
    w.time = const Duration(days: 1);
    await _arrives(mia, id: _id(4), sentAtMs: 4, target: _id(102));
    expect(
      {for (final r in await _stored(mia)) r.targetId},
      {_message, _id(101), _id(102)},
    );

    w.time = const Duration(days: 32);
    await _arrives(mia, id: _id(5), sentAtMs: 5, target: _id(103));
    expect(
      {for (final r in await _stored(mia)) r.targetId},
      {_message, _id(103)},
    );
  });

  test('in a group by the authenticated sender; counted and own', () async {
    final g = await World.create(group: true);
    final [me, second, third] = g.sides;
    await _have(me);
    await _arrives(me, id: _id(1), sentAtMs: 1, from: second.id);
    await _arrives(me, id: _id(2), sentAtMs: 1, from: third.id);
    await _react(me, ReactionKind.thumbsUp);

    final all = await ReactionRepository(me.db).watch(g.chat).first;
    expect(all[_message]!.counts, {
      ReactionKind.thumbsUp: 1,
      ReactionKind.heart: 2,
    });
    expect(all[_message]!.counts.keys.first, ReactionKind.thumbsUp);
    expect(all[_message]!.own, ReactionKind.thumbsUp);

    await _react(me, ReactionKind.thumbsUp);
    final after = await ReactionRepository(me.db).watch(g.chat).first;
    expect(after[_message]!.counts, {ReactionKind.heart: 2});
    expect(after[_message]!.own, isNull);
  });

  test('no receipt is kept for a replaced reaction', () async {
    final g = await World.create(group: true);
    final [me, second, _] = g.sides;
    await _have(me);
    await _react(me, ReactionKind.heart);
    final old = (await _carriers(me)).single.messageId!;
    await _react(me, ReactionKind.sad);

    await me.outbox.onRoutingAck(
      RoutingAckUpdate.ack(
        channelId: g.chat,
        messageIdHex: old,
        status: RoutingAck.statusStored,
        latencyMs: 0,
        memberIdHex: second.id,
      ),
    );
    await me.outbox.onChannelAck(
      ChannelAckUpdate(
        channelId: g.chat,
        messageIdHex: old,
        memberIdHex: second.id,
      ),
    );

    final receipts = await me.db.select(me.db.messageReceipts).get();
    expect(receipts.map((r) => r.messageId), isNot(contains(old)));
    expect(receipts, isNotEmpty);
  });
}
