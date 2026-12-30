// Two apps with their databases, a scripted mailbox between them and one
// clock for the test to turn.

import 'dart:async';
import 'dart:math';

import 'package:drift/drift.dart' show OrderingTerm, Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/repositories/message_repository.dart';
import 'package:redpanda/repositories/sign_repository.dart';
import 'package:redpanda/services/outbox_service.dart';
import 'package:redpanda/services/sign_service.dart';
import 'package:redpanda/services/sign_settings.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import 'fake_redpanda_client.dart';
import 'test_database.dart';

const chat = 'chat';

sealed class Mail {
  Mail(this.from, this.receivedAtMs, this.at);

  final Side from;

  /// When the mailbox got it, and when the other side fetches it.
  final int receivedAtMs;
  final Duration at;
}

class SignMail extends Mail {
  SignMail(super.from, super.ms, super.at, this.id, this.sentAtMs, this.sign);

  final String id;
  final int sentAtMs;
  final Sign sign;
}

class TextMail extends Mail {
  TextMail(super.from, super.ms, super.at, this.id);

  final String id;
}

class AckMail extends Mail {
  AckMail(super.from, super.ms, super.at, this.id);

  final String id;
}

class FakeTimer implements Timer {
  FakeTimer(this.due, this.run);

  final Duration due;
  final void Function() run;

  @override
  bool isActive = true;

  @override
  int get tick => 0;

  @override
  void cancel() => isActive = false;
}

class Settings extends SignSettings {
  bool read = true;
  bool online = true;

  /// The store cannot be reached.
  bool broken = false;

  @override
  Future<({bool readReceipts, bool showOnline})> load() async => broken
      ? throw StateError('settings')
      : (readReceipts: read, showOnline: online);

  @override
  Future<void> setReadReceipts(bool on) async =>
      broken ? throw StateError('settings') : read = on;

  @override
  Future<void> setShowOnline(bool on) async =>
      broken ? throw StateError('settings') : online = on;
}

/// Records what waiting messages were let go, sends nothing of its own.
class QuietOutbox extends OutboxService {
  QuietOutbox(super.messages, super.client, super.groups);

  int released = 0;

  @override
  void onSignOfLife(String conversationId, {String? memberId}) => released++;
}

class SignClient extends FakeRedPandaClient {
  SignClient(this.side);

  final Side side;
  final status = StreamController<ConnectionStatus>.broadcast(sync: true);

  @override
  Stream<ConnectionStatus> get connectionStatus => Stream.multi((out) {
    out.add(
      side.connected
          ? ConnectionStatus.connected
          : ConnectionStatus.disconnected,
    );
    final sub = status.stream.listen(out.add);
    out.onCancel = sub.cancel;
  });

  @override
  Future<String> sendSign(
    String conversationId,
    Sign sign, {
    required bool otherMailbox,
    DateTime? deadline,
  }) async {
    final failure = side.sendFailure;
    if (failure != null) throw failure;
    return side.world._sent(side, sign, otherMailbox);
  }
}

class Side {
  Side(this.world, this.name);

  final World world;
  final String name;
  final db = createTestDatabase();
  final settings = Settings();

  late MessageRepository messages;
  late QuietOutbox outbox;
  late SignClient client;
  late SignService service;
  final timers = <FakeTimer>[];
  Duration _bootedAt = Duration.zero;

  /// How far this device's clock is off.
  Duration skew = Duration.zero;
  bool connected = true;
  Object? sendFailure;

  /// Run when the service asks for the time.
  void Function()? onClock;

  /// What was handed to the client, and whether to another mailbox.
  final sent = <Sign>[];
  final otherMailbox = <bool>[];

  /// Signs since something fresh of the other side arrived, and encryptions
  /// since it got one of this side.
  int unanswered = 0;
  int gap = 0;

  Side get other => this == world.mia ? world.ben : world.mia;

  DateTime get wall => world.base.add(world.time + skew);

  Future<void> boot() async {
    _bootedAt = world.time;
    timers.clear();
    client = SignClient(this);
    messages = MessageRepository(db, now: () => wall);
    outbox = QuietOutbox(messages, client, GroupRepository(db));
    service = SignService(
      client,
      SignRepository(db),
      messages,
      outbox,
      settings: settings,
      now: () {
        onClock?.call();
        return wall;
      },
      elapsed: () => world.time - _bootedAt,
      random: world.random,
      createTimer: (wait, run) {
        final timer = FakeTimer(world.time + wait, run);
        timers
          ..removeWhere((t) => !t.isActive)
          ..add(timer);
        return timer;
      },
    );
    await service.start();
  }

  Future<void> stop() async {
    await service.dispose();
    await outbox.dispose();
  }

  Future<void> restart({bool visible = false}) async {
    await world.settle();
    await stop();
    await boot();
    if (visible) await service.appVisible(true);
    await world.settle();
  }

  Future<void> connect(bool value) async {
    connected = value;
    client.status.add(
      value ? ConnectionStatus.connected : ConnectionStatus.disconnected,
    );
    await world.settle();
  }

  Future<void> show() async {
    await service.appVisible(true);
    await service.chatShown(chat);
    await world.settle();
  }

  Future<void> hide() async {
    await service.chatHidden(chat);
    await service.appVisible(false);
    await world.settle();
  }

  /// A text message of this side, on its way.
  Future<String> write() async {
    final id = world._id();
    await db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            conversationId: chat,
            content: 'hi',
            timestamp: wall,
            status: MessageStatus.sent,
            type: 0,
            messageId: Value(id),
          ),
        );
    gap++;
    world._post(this, (ms, at) => TextMail(this, ms, at, id));
    return id;
  }

  Future<List<Message>> rows() =>
      (db.select(db.messages)..orderBy([(t) => OrderingTerm.asc(t.id)])).get();

  Future<Message> message(String id) async =>
      (await rows()).firstWhere((m) => m.messageId == id);

  Future<List<String>> incoming() async => [
    for (final m in await rows())
      if (m.direction == MessageDirection.incoming) m.messageId!,
  ];

  Future<void> see() async {
    await service.seen(chat, await incoming());
    await world.settle();
  }

  Future<ContactSignRow?> get row =>
      db.select(db.contactSigns).getSingleOrNull();

  Future<ContactPresence> get presence => service.presenceOf(chat);

  Future<int> get resends async => (await db.select(db.messageReceipts).get())
      .where((r) => r.messageId.startsWith('#resends:'))
      .fold<int>(0, (sum, r) => sum + int.parse(r.messageId.split(':')[1]));

  Future<void> receive(Mail mail) async {
    unanswered = 0;
    mail.from.gap = 0;
    switch (mail) {
      case SignMail():
        final follow = await service.store(
          SignReceived(
            conversationId: chat,
            id: mail.id,
            receivedAtMs: mail.receivedAtMs,
            sentAtMs: mail.sentAtMs,
            sign: mail.sign,
          ),
        );
        await follow?.call();
      case TextMail():
        final fresh = await messages.insertIncomingIfNew(
          messageId: mail.id,
          conversationId: chat,
          body: const MessageBody(text: 'hi'),
          timestamp: wall,
        );
        if (fresh) await outbox.onMessageFrom(chat);
        // The channel-ACK is one more encryption.
        gap++;
        world._post(this, (ms, at) => AckMail(this, ms, at, mail.id));
      case AckMail():
        await outbox.onChannelAck(
          ChannelAckUpdate(channelId: chat, messageIdHex: mail.id),
        );
    }
  }
}

class World {
  World({this.seed = 1}) : random = Random(seed);

  final int seed;
  final Random random;
  final base = DateTime(2026, 12, 30, 12);
  Duration time = Duration.zero;
  late final Side mia;
  late final Side ben;
  final mail = <Mail>[];
  int _ids = 0;

  /// The network: what gets lost per sender, how late it arrives, and how
  /// often a fetch is stored twice.
  final loss = <Side, double>{};
  Duration delay = const Duration(seconds: 1);
  bool jitter = false;
  double twice = 0;

  /// With one, mail is fetched only that often, all of it at once.
  Duration? poll;

  /// After every delivery and timer.
  Future<void> Function()? check;

  static Future<World> create({int seed = 1, bool acquainted = true}) async {
    final world = World(seed: seed);
    world.mia = Side(world, 'mia');
    world.ben = Side(world, 'ben');
    for (final side in [world.mia, world.ben]) {
      await side.db
          .into(side.db.channels)
          .insert(
            ChannelsCompanion.insert(
              conversationId: chat,
              label: side.other.name,
              encryptionKey: '01' * 32,
              authPublicKey: '02' * 32,
            ),
          );
      await side.boot();
    }
    addTearDown(() async {
      for (final side in [world.mia, world.ben]) {
        await side.stop();
        await side.db.close();
      }
    });
    if (acquainted) {
      // Each has a message of the other.
      for (final side in [world.mia, world.ben]) {
        await side.write();
        await world.advance(const Duration(seconds: 5));
      }
      for (final side in [world.mia, world.ben]) {
        side
          ..unanswered = 0
          ..sent.clear()
          ..otherMailbox.clear()
          ..outbox.released = 0;
      }
    }
    return world;
  }

  String _id() => (++_ids).toRadixString(16).padLeft(32, '0');

  String _sent(Side from, Sign sign, bool other) {
    final id = _id();
    from
      ..sent.add(sign)
      ..otherMailbox.add(other)
      ..unanswered += 1
      ..gap += 1;
    final sentAt = from.wall.millisecondsSinceEpoch;
    _post(from, (ms, at) => SignMail(from, ms, at, id, sentAt, sign));
    return id;
  }

  /// A text which goes again.
  void resend(Side from, String id) =>
      _post(from, (ms, at) => TextMail(from, ms, at, id));

  void _post(Side from, Mail Function(int ms, Duration at) make) {
    if (random.nextDouble() < (loss[from] ?? 0)) return;
    final wait = jitter
        ? Duration(milliseconds: random.nextInt(delay.inMilliseconds + 1))
        : delay;
    var at = time + wait;
    final every = poll?.inMicroseconds;
    if (every != null) {
      at = Duration(
        microseconds: (at.inMicroseconds + every - 1) ~/ every * every,
      );
    }
    mail.add(make(base.add(time).millisecondsSinceEpoch, at));
  }

  Future<void> settle() async {
    for (final side in [mia, ben]) {
      Object? last;
      var quiet = 0;
      while (quiet < 3) {
        final idle = side.service.idle;
        await idle;
        await Future<void>(() {});
        quiet = identical(idle, last) ? quiet + 1 : 0;
        last = idle;
      }
    }
  }

  /// Runs every timer and delivery of the next [duration] in order.
  Future<void> advance(Duration duration) async {
    final end = time + duration;
    var steps = 0;
    await settle();
    while (true) {
      Mail? next;
      for (final m in mail) {
        if (next == null || m.at < next.at) next = m;
      }
      FakeTimer? timer;
      for (final t in [...mia.timers, ...ben.timers]) {
        if (t.isActive && (timer == null || t.due < timer.due)) timer = t;
      }
      final useMail = next != null && (timer == null || next.at <= timer.due);
      final at = useMail ? next.at : timer?.due;
      if (at == null || at > end) break;
      if (++steps > 20000) fail('the two keep each other busy');
      if (at > time) time = at;
      if (useMail) {
        mail.remove(next);
        final to = next.from.other;
        await to.receive(next);
        if (random.nextDouble() < twice) await to.receive(next);
      } else {
        timer!
          ..isActive = false
          ..run();
      }
      await settle();
      await check?.call();
    }
    time = end;
  }
}
