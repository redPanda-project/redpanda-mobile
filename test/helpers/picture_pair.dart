// Two apps with their databases and files, a scripted mailbox between them and
// one clock for the test to turn.

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:drift/drift.dart' show OrderingTerm, Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/repositories/message_repository.dart';
import 'package:redpanda/repositories/outbound_handle_repository.dart';
import 'package:redpanda/repositories/picture_repository.dart';
import 'package:redpanda/services/message_sync_service.dart';
import 'package:redpanda/services/outbox_service.dart';
import 'package:redpanda/services/picture_files.dart';
import 'package:redpanda/services/picture_service.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import 'picture_world.dart' show PictureClient, chat, mailbox;
import 'sign_world.dart' show FakeTimer;
import 'test_database.dart';

/// How long a mailbox keeps an item.
const kept = Duration(days: 7);

sealed class Mail {}

class TextMail extends Mail {
  TextMail(this.id, this.body, this.sentAtMs);
  final String id;
  final MessageBody body;
  final int? sentAtMs;
}

class RoutedMail extends Mail {
  RoutedMail(this.id, this.status);
  final String id;
  final int status;
}

class AckMail extends Mail {
  AckMail(this.id);
  final String id;
}

class PieceMail extends Mail {
  PieceMail(this.bytes, this.turn);
  final Uint8List bytes;
  final int turn;
}

class ReportMail extends Mail {
  ReportMail(this.report);
  final PictureReport report;
}

class PairClient extends PictureClient {
  PairClient(this.side);

  final Side side;

  void _check() {
    if (!side.connected) throw StateError('offline');
  }

  @override
  Future<String> sendMessage(
    String conversationId,
    MessageBody body, {
    String? messageId,
    int? sentAtMs,
    Set<String>? onlyMemberIds,
  }) async {
    _check();
    side.texts.add(body);
    side.order.add(body.picture == null ? body.text : 'picture message');
    final full = side.other.inbox.length >= side.pair.capacity;
    if (!full) {
      side.pair.post(side.other, TextMail(messageId!, body, sentAtMs));
    }
    side.pair.post(
      side,
      RoutedMail(
        messageId!,
        full ? RoutingAck.statusMailboxFull : RoutingAck.statusStored,
      ),
    );
    return messageId;
  }

  @override
  Future<void> sendPicturePiece(
    String conversationId,
    Uint8List bytes, {
    required int turn,
  }) async {
    _check();
    final id = PictureRepository.hex(PicturePieces.idOf(bytes)!);
    side.order.add('piece');
    side.turns.add(turn);
    // A full mailbox drops it and nobody learns of it.
    if (side.pair.losePieces > 0) {
      side.pair.losePieces--;
    } else if (side.other.inbox.length < side.pair.capacity) {
      side.pair.post(side.other, PieceMail(bytes, turn));
    }
    final failure = side.pieceFailure;
    if (failure != null) {
      side.failed++;
      throw failure;
    }
    side.pieces[id] = (side.pieces[id] ?? 0) + 1;
  }

  @override
  Future<void> sendPictureReport(
    String conversationId,
    PictureReport report, {
    required int turn,
    DateTime? deadline,
  }) async {
    _check();
    side.sentReports++;
    side.pair.post(side.other, ReportMail(report));
  }
}

class Side {
  Side(this.pair, this.support);

  final Pair pair;
  final Directory support;
  final db = createTestDatabase();
  late final Side other;

  late PairClient client;
  late MessageRepository messages;
  late PictureService service;
  late OutboxService outbox;
  late MessageSyncService sync;
  final timers = <FakeTimer>[];
  Duration _bootedAt = Duration.zero;
  Duration skew = Duration.zero;
  bool connected = true;
  Object? pieceFailure;

  /// What waits in this side's mailbox: since when, when fetched.
  final inbox = <(Duration, Duration, Mail)>[];

  /// What this side handed out.
  final texts = <MessageBody>[];
  final order = <String>[];
  final turns = <int>[];
  final pieces = <String, int>{};
  int sentReports = 0;
  int failed = 0;

  DateTime get wall => pair.base.add(pair.time + skew);

  Future<void> boot() async {
    _bootedAt = pair.time;
    timers.clear();
    client = PairClient(this)..connected = connected;
    final repository = PictureRepository(db);
    final groups = GroupRepository(db);
    messages = MessageRepository(db, now: () => wall);
    outbox = OutboxService(messages, client, groups, pictures: repository);
    service = PictureService(
      client,
      repository,
      messages,
      outbox,
      files: PictureFiles(
        keep: () => PictureService.fileNames(repository),
        support: () async => support,
      ),
      now: () => wall,
      elapsed: () => pair.time - _bootedAt,
      createTimer: (wait, run) {
        final timer = FakeTimer(pair.time + wait, run);
        timers
          ..removeWhere((t) => !t.isActive)
          ..add(timer);
        return timer;
      },
      sizeOf: (_) async => (100, 100),
    );
    sync = MessageSyncService(
      client,
      messages,
      OutboundHandleRepository(db),
      db,
      groups,
      outbox,
      pictures: service,
    );
    service.start();
    await settle();
  }

  Future<void> stop() async {
    await service.dispose();
    await outbox.dispose();
  }

  Future<void> restart() async {
    await stop();
    await boot();
    await outbox.recoverAfterRestart();
    await settle();
  }

  Future<void> settle() async {
    do {
      await service.idle;
      await service.sending;
      await outbox.settled;
      await service.idle;
    } while (service.sending != null);
  }

  Future<void> connect(bool on) async {
    connected = on;
    client.connected = on;
    client.status.add(
      on ? ConnectionStatus.connected : ConnectionStatus.disconnected,
    );
    await settle();
  }

  /// A picture of [length] bytes, its caption [caption].
  Future<Uint8List> sendPicture(int length, [String caption = '']) async {
    final jpeg = Uint8List.fromList([
      0xff,
      0xd8,
      0xff,
      for (var i = 3; i < length; i++) pair.random.nextInt(256),
    ]);
    await service.send(chat, jpeg, caption);
    await settle();
    return jpeg;
  }

  Future<void> write(String text) async {
    await outbox.enqueue(
      conversationId: chat,
      body: MessageBody(text: text),
    );
    await settle();
  }

  Future<void> receive(Mail mail) async {
    switch (mail) {
      case TextMail():
        await sync.handleIncomingMessage(
          DecryptedMessage(
            id: mail.id,
            channelId: chat,
            body: mail.body,
            sentAtMs: mail.sentAtMs,
          ),
        );
        pair.post(other, AckMail(mail.id));
      case RoutedMail():
        await outbox.onRoutingAck(
          RoutingAckUpdate.ack(
            channelId: chat,
            messageIdHex: mail.id,
            status: mail.status,
            latencyMs: 0,
          ),
        );
        service.advance();
      case AckMail():
        await outbox.onChannelAck(
          ChannelAckUpdate(channelId: chat, messageIdHex: mail.id),
        );
        service.advance();
      case PieceMail():
        final follow = await db.transaction(
          () => service.store(
            PicturePieceReceived(conversationId: chat, bytes: mail.bytes),
          ),
        );
        await follow?.call();
      case ReportMail():
        await report(mail.report);
    }
    await settle();
  }

  Future<void> report(PictureReport report) async {
    final follow = await db.transaction(
      () => service.storeReport(
        PictureReportReceived(conversationId: chat, report: report),
      ),
    );
    await follow?.call();
    await settle();
  }

  Future<List<Message>> rows() =>
      (db.select(db.messages)..orderBy([(t) => OrderingTerm.asc(t.id)])).get();

  Future<List<PictureRow>> pictures({required bool outgoing}) =>
      (db.select(db.pictures)
            ..where((t) => t.outgoing.equals(outgoing))
            ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
          .get();

  Future<List<PictureRow>> get sent => pictures(outgoing: true);

  File file(String id, {required bool outgoing}) => File(
    '${support.path}/pictures/'
    '${PictureFiles.name(chat, id, outgoing: outgoing)}',
  );

  /// Nothing of this side is on its way any more.
  Future<bool> get done async {
    for (final row in await rows()) {
      if (row.direction == MessageDirection.outgoing &&
          row.status != MessageStatus.delivered) {
        return false;
      }
    }
    return (await sent).every((r) => r.state == SendState.complete) &&
        (await pictures(
          outgoing: false,
        )).every((r) => r.state != PictureState.open && r.tell == 0);
  }
}

class Pair {
  Pair._(this.random);

  final Random random;
  final base = DateTime(2030);
  Duration time = Duration.zero;
  late final Side mia;
  late final Side ben;

  double loss = 0;
  double twice = 0;
  int capacity = 1 << 20;

  /// The next pieces which get lost.
  int losePieces = 0;
  Duration delay = const Duration(seconds: 1);
  bool jitter = false;

  List<Side> get sides => [mia, ben];

  static Future<Pair> create({int seed = 1}) async {
    final pair = Pair._(Random(seed));
    final made = <Side>[];
    for (var i = 0; i < 2; i++) {
      final support = await Directory.systemTemp.createTemp('pair');
      final side = Side(pair, support);
      await side.db
          .into(side.db.channels)
          .insert(
            ChannelsCompanion.insert(
              conversationId: chat,
              label: chat,
              encryptionKey: '00' * 32,
              authPublicKey: '00' * 32,
            ),
          );
      await side.db
          .into(side.db.outboundHandles)
          .insert(
            OutboundHandlesCompanion.insert(
              ohId: PictureRepository.hex(mailbox),
              keypairBytes: Uint8List.fromList(List.filled(32, 1)),
              serverEndpoint: 'node:1',
              expiresAt: DateTime(2100),
              conversationId: const Value(chat),
            ),
          );
      made.add(side);
      addTearDown(() async {
        await side.stop();
        await side.db.close();
        await support.delete(recursive: true);
      });
    }
    pair
      ..mia = made[0]
      ..ben = made[1];
    pair.mia.other = pair.ben;
    pair.ben.other = pair.mia;
    await pair.mia.boot();
    await pair.ben.boot();
    return pair;
  }

  void post(Side to, Mail mail) {
    if (random.nextDouble() < loss) return;
    final copies = random.nextDouble() < twice ? 2 : 1;
    for (var i = 0; i < copies; i++) {
      final wait = jitter
          ? delay * random.nextDouble() + const Duration(milliseconds: 1)
          : delay;
      to.inbox.add((time, time + wait, mail));
    }
  }

  /// Lets [by] pass: every fetch and timer in its order, then a pass of both
  /// outboxes and, with nothing waiting, the word of the mailboxes.
  Future<void> advance(Duration by) async {
    final end = time + by;
    while (true) {
      Duration? due;
      void Function()? timer;
      Side? to;
      var mail = -1;
      for (final side in sides) {
        await side.settle();
        for (final t in side.timers) {
          if (t.isActive && t.due <= end && (due == null || t.due < due)) {
            due = t.due;
            to = null;
            timer = () {
              t.isActive = false;
              t.run();
            };
          }
        }
        if (!side.connected) continue;
        for (var i = 0; i < side.inbox.length; i++) {
          final at = side.inbox[i].$2;
          if (at <= end && (due == null || at < due)) {
            due = at;
            to = side;
            mail = i;
          }
        }
      }
      if (due == null) break;
      if (due > time) time = due;
      if (to == null) {
        timer!();
      } else {
        final (since, _, item) = to.inbox.removeAt(mail);
        if (time - since < kept) await to.receive(item);
      }
    }
    time = end;
    for (final side in sides) {
      if (!side.connected) continue;
      await side.outbox.runPass();
      if (side.inbox.every((m) => m.$2 > time)) {
        side.service.drained(
          MailboxDrained(
            conversationId: chat,
            ohId: mailbox,
            askedAtMs: side.wall.millisecondsSinceEpoch,
          ),
        );
      }
      await side.settle();
    }
  }
}
