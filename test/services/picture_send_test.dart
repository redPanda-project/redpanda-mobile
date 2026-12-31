// The sending of a picture: each rule, against a receiver of this app.

import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/message_lifecycle.dart';
import 'package:redpanda/repositories/picture_repository.dart';
import 'package:redpanda/services/picture_service.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/picture_pair.dart';
import '../helpers/picture_world.dart' show chat;

const minute = Duration(minutes: 1);

/// Pictures of one piece, and of three.
const small = 500;
final large = 2 * picturePieceSize() + 100;

Uint8List idOf(PictureRow row) => Uint8List.fromList([
  for (var i = 0; i < row.id.length; i += 2)
    int.parse(row.id.substring(i, i + 2), radix: 16),
]);

PictureReport report(
  PictureRow row,
  PictureStanding standing, [
  List<int>? missing,
]) => PictureReport([
  PictureStatus(
    id: idOf(row),
    standing: standing,
    missing: missing == null ? null : Uint8List.fromList(missing),
  ),
]);

/// A pair whose receiver never says anything by itself.
Future<Pair> silentPair() async {
  final p = await Pair.create();
  await p.ben.connect(false);
  return p;
}

/// Hands [mia] the word that its messages are in a mailbox.
Future<void> route(Pair p) => p.advance(const Duration(seconds: 2));

Future<Message> only(Side side) async => (await side.rows()).single;

int deposits(Side side) =>
    side.pieces.values.fold(side.failed, (a, b) => a + b);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  test('a picture arrives with the same bytes, its key goes, nothing '
      'runs', () async {
    final p = await Pair.create();
    final jpeg = await p.mia.sendPicture(large, 'look');
    await p.advance(const Duration(seconds: 10));

    final row = (await p.mia.sent).single;
    expect(row.state, SendState.complete);
    expect(row.key, isNull);
    expect(await p.mia.file(row.id, outgoing: true).readAsBytes(), jpeg);
    expect(await p.ben.file(row.id, outgoing: false).readAsBytes(), jpeg);
    expect((await only(p.mia)).status, MessageStatus.delivered);
    expect((await only(p.mia)).type, 2);
    expect(p.mia.turns, [0, 1, 2]);
    expect(p.mia.service.hasTimer, isFalse);
    expect(p.ben.service.hasTimer, isFalse);
  });

  test('delivered and read count from the end of the transfer', () async {
    final p = await silentPair();
    await p.mia.sendPicture(small, '');
    await route(p);
    final id = (await only(p.mia)).messageId!;
    await p.mia.outbox.onChannelAck(
      ChannelAckUpdate(channelId: chat, messageIdHex: id),
    );
    await p.mia.db
        .update(p.mia.db.messages)
        .write(
          MessagesCompanion(
            readState: const Value(1),
            readAt: Value(DateTime(2020)),
            deliveredAt: Value(DateTime(2020)),
          ),
        );
    await p.advance(minute);

    final row = (await p.mia.sent).single;
    await p.mia.report(report(row, PictureStanding.complete));
    final done = await only(p.mia);
    expect(done.deliveredAt!.isAfter(DateTime(2020)), isTrue);
    expect(done.readAt, done.deliveredAt);

    await p.advance(minute);
    await p.mia.report(report(row, PictureStanding.complete));
    expect((await only(p.mia)).deliveredAt, done.deliveredAt);
  });

  test('a picture which answers a message says so to both sides', () async {
    final p = await Pair.create();
    await p.mia.service.send(chat, Uint8List(100), '', replyTo: 'ab' * 16);
    await p.advance(const Duration(seconds: 10));

    expect((await only(p.mia)).replyTo, 'ab' * 16);
    expect((await p.ben.rows()).single.replyTo, 'ab' * 16);
  });

  test('typed errors: caption, size, no group, and nothing is left', () async {
    final p = await Pair.create();
    Future<void> rejects(
      String to,
      int length,
      String caption,
      PictureRejection reason,
    ) => expectLater(
      p.mia.service.send(to, Uint8List(length), caption),
      throwsA(isA<PictureRejected>().having((e) => e.reason, 'reason', reason)),
    );

    await rejects(chat, 10, 'ä' * 451, PictureRejection.captionTooLong);
    await rejects(chat, 50 * 1024 + 1, '', PictureRejection.tooLarge);
    await rejects('a group', 10, '', PictureRejection.noContact);

    expect(await p.mia.rows(), isEmpty);
    expect(await p.mia.sent, isEmpty);
    await p.mia.service.send(chat, Uint8List(50 * 1024), 'ä' * 450);
    expect(await p.mia.sent, hasLength(1));
  });

  test('eight places: the ninth waits untried, a later text does not, send '
      'again changes nothing, the oldest moves up', () async {
    final p = await silentPair();
    for (var i = 0; i < 10; i++) {
      await p.mia.sendPicture(small, '$i');
    }
    await p.mia.write('text');

    var rows = await p.mia.rows();
    expect(p.mia.texts.map((b) => b.text), [
      for (var i = 0; i < 8; i++) '$i',
      'text',
    ]);
    for (final waiting in rows.sublist(8, 10)) {
      expect(waiting.status, MessageStatus.pending);
      expect(waiting.retryCount, 0);
      expect(waiting.lastRetryAt, isNull);
    }

    await p.mia.outbox.retryNow(rows[9].id);
    await p.mia.outbox.settled;
    expect(p.mia.texts, hasLength(9));

    final first = (await p.mia.sent).first;
    await p.mia.report(report(first, PictureStanding.complete));
    expect(p.mia.texts.last.text, '8');
    expect(p.mia.texts, hasLength(10));
  });

  Future<int> onTheirWay(Side side) async =>
      (await side.sent).where((r) => r.state == SendState.sending).length;

  PictureReport allMissing(Iterable<PictureRow> rows) => PictureReport([
    for (final row in rows)
      report(row, PictureStanding.missing, [1]).pictures.single,
  ]);

  test('a report brings no expired picture back beyond the eight '
      'places', () async {
    final p = await silentPair();
    for (var i = 0; i < 8; i++) {
      await p.mia.sendPicture(small);
    }
    await route(p);
    await p.advance(const Duration(days: 30));
    final old = await p.mia.sent;
    expect(old.map((r) => r.state).toSet(), {SendState.expired});
    final before = [for (final m in await p.mia.rows()) m.status];
    for (var i = 0; i < 8; i++) {
      await p.mia.sendPicture(small);
    }
    await route(p);

    await p.mia.report(allMissing(old));

    expect(await onTheirWay(p.mia), 8);
    expect(
      [for (final m in await p.mia.rows()) m.status].take(8),
      before,
      reason: 'no receipt either',
    );
  });

  test('a late report does not take a ninth place for a picture in line '
      'again', () async {
    final p = await silentPair();
    await p.mia.connect(false);
    await p.mia.sendPicture(small);
    final first = await only(p.mia);
    await p.mia.messages.markFinal(first.id, 0);
    await p.mia.connect(true);
    await route(p);
    for (var i = 0; i < 8; i++) {
      await p.mia.sendPicture(small);
    }
    await p.mia.outbox.retryNow(first.id);
    await p.mia.settle();
    final row = (await p.mia.sent).singleWhere(
      (r) => r.messageId == first.messageId,
    );
    expect(row.state, SendState.waiting);

    await p.mia.report(allMissing([row]));

    expect(await onTheirWay(p.mia), 8);
    expect((await p.mia.rows()).first.status, MessageStatus.pending);
  });

  test('a picture sent again which an earlier try delivered takes the next '
      'free place', () async {
    final p = await silentPair();
    await p.mia.connect(false);
    await p.mia.sendPicture(small);
    final first = await only(p.mia);
    await p.mia.messages.markFinal(first.id, 0);
    await p.mia.connect(true);
    await route(p);
    for (var i = 0; i < 8; i++) {
      await p.mia.sendPicture(small);
    }
    await p.mia.outbox.retryNow(first.id);
    await p.mia.settle();
    await p.mia.outbox.onChannelAck(
      ChannelAckUpdate(channelId: chat, messageIdHex: first.messageId!),
    );
    Future<PictureRow> again() async =>
        (await p.mia.sent).singleWhere((r) => r.messageId == first.messageId);
    await p.advance(const Duration(seconds: 2));
    expect((await p.mia.rows()).first.status, MessageStatus.delivered);
    expect((await again()).state, SendState.waiting);

    final other = (await p.mia.sent).firstWhere(
      (r) => r.state == SendState.sending,
    );
    await p.mia.report(report(other, PictureStanding.complete));
    await p.advance(const Duration(seconds: 2));

    expect((await again()).state, SendState.sending);
    expect(await onTheirWay(p.mia), 8);
  });

  test('a repeated report does not lift the bound on what is sent '
      'again', () async {
    final p = await silentPair();
    await p.mia.sendPicture(small);
    await route(p);
    final row = (await p.mia.sent).single;
    await p.mia.report(report(row, PictureStanding.missing, [1]));
    for (var i = 0; i < 5; i++) {
      await p.mia.messages.noteResend(chat, ['']);
    }

    await p.mia.report(report(row, PictureStanding.missing, [1]));

    expect(await p.mia.messages.resendCount(chat, ''), 5);
  });

  test('a failed picture does not come back with its message', () async {
    final p = await silentPair();
    p.mia.pieceFailure = DepositException(DepositStatus.badRequest);
    await p.mia.sendPicture(small);
    await route(p);
    p.mia.pieceFailure = null;
    await p.advance(const Duration(days: 8));

    expect(p.mia.texts.length, greaterThan(1), reason: 'sent again');
    expect((await p.mia.sent).single.state, SendState.failed);
    expect(deposits(p.mia), 1);
  });

  test('finished pictures are not read', () async {
    final p = await Pair.create();
    await p.mia.sendPicture(small);
    await p.advance(const Duration(seconds: 5));
    expect((await p.mia.sent).single.state, SendState.complete);
    // Reading such a row would fail.
    await p.mia.db.customStatement("UPDATE pictures SET size = 'x'");
    await (p.mia.db.update(
      p.mia.db.pictures,
    )).write(const PicturesCompanion(stalled: Value(1)));

    for (var i = 0; i < 9; i++) {
      await p.mia.sendPicture(small);
    }
    // The ninth goes with the next tick of the outbox.
    await p.advance(const Duration(seconds: 10));
    await p.advance(const Duration(seconds: 10));

    expect(deposits(p.mia), 10);
    expect(
      await p.mia.db
          .customSelect('SELECT 1 FROM pictures WHERE state = 2')
          .get(),
      hasLength(10),
    );
  });

  test(
    'the first 3 pieces lost: asked for and complete within 2 min',
    () async {
      final p = await Pair.create();
      p.losePieces = 3;
      await p.mia.sendPicture(large);
      for (var i = 0; i < 24; i++) {
        await p.advance(const Duration(seconds: 5));
      }

      expect((await p.mia.sent).single.state, SendState.complete);
      expect(deposits(p.mia), 6);
    },
  );

  test('every attempt carries the same reference, send again too', () async {
    final p = await silentPair();
    await p.mia.sendPicture(small);
    final row = (await only(p.mia));
    // Back to waiting, then failed for good.
    await p.mia.receive(
      RoutedMail(row.messageId!, RoutingAck.statusMailboxFull),
    );
    await p.mia.messages.markFinal(row.id, 0);
    p.mia.service.advance();
    await p.mia.settle();
    expect((await p.mia.sent).single.state, SendState.failed);

    await p.mia.outbox.retryNow(row.id);
    await p.mia.outbox.settled;

    expect(p.mia.texts, hasLength(2));
    expect(p.mia.texts[1].picture, p.mia.texts[0].picture);
    expect((await p.mia.sent).single.state, SendState.sending);
  });

  test('pieces go once the message is in a mailbox, not before', () async {
    final p = await silentPair();
    p.delay = const Duration(seconds: 30);
    await p.mia.sendPicture(large);
    await p.advance(const Duration(seconds: 20));
    expect((await only(p.mia)).status, MessageStatus.sent);
    expect(deposits(p.mia), 0);

    await p.advance(const Duration(seconds: 20));
    expect(deposits(p.mia), 3);
  });

  test('a text goes before the next piece, also one nothing else set '
      'off', () async {
    final p = await silentPair();
    await p.mia.sendPicture(large);
    p.mia.inbox.clear();
    await p.mia.receive(
      RoutedMail(
        (await p.mia.rows()).first.messageId!,
        RoutingAck.statusStored,
      ),
    );
    // Due, and no pass of the outbox is asked for.
    await p.mia.messages.insertOutgoing(
      conversationId: chat,
      body: const MessageBody(text: 'hi'),
      messageId: 'ab' * 16,
    );
    await p.advance(const Duration(milliseconds: 500));

    expect(p.mia.order.take(4), ['picture message', 'piece', 'hi', 'piece']);
  });

  test('rounds: after 30 s, then 2 and 10 min, anew only if less is '
      'missing', () async {
    final p = await silentPair();
    await p.mia.sendPicture(large);
    await route(p);
    expect(deposits(p.mia), 3);
    Future<void> asks(List<int> bits, Duration after, int more) async {
      final before = deposits(p.mia);
      await p.advance(after);
      final row = (await p.mia.sent).single;
      await p.mia.report(report(row, PictureStanding.missing, bits));
      await p.advance(const Duration(seconds: 2));
      expect(deposits(p.mia) - before, more, reason: '$after $bits');
    }

    await asks([7], const Duration(seconds: 10), 0);
    await asks([7], const Duration(seconds: 20), 3);
    await asks([7], const Duration(seconds: 90), 0);
    await asks([7], const Duration(seconds: 30), 3);
    await asks([7], const Duration(minutes: 9), 0);
    // And the one which goes after 10 min of silence.
    await asks([7], minute, 4);
    // Less is missing: 30 s again.
    await asks([3], const Duration(seconds: 30), 2);
  });

  test('a report: an empty or wrong bitmap changes nothing, the first entry '
      'of an id counts, each valid one is a receipt', () async {
    final p = await silentPair();
    await p.mia.sendPicture(large);
    await route(p);
    await p.advance(minute);
    final row = (await p.mia.sent).single;

    await p.mia.report(report(row, PictureStanding.missing, [0]));
    await p.mia.report(report(row, PictureStanding.missing, [8]));
    await p.mia.report(report(row, PictureStanding.missing, [1, 0]));
    expect((await p.mia.sent).single.turn, 0);
    expect((await only(p.mia)).status, MessageStatus.routed);

    await p.mia.report(
      PictureReport([
        report(row, PictureStanding.missing, [1]).pictures.single,
        report(row, PictureStanding.refused).pictures.single,
      ]),
    );
    expect((await p.mia.sent).single.state, SendState.sending);
    expect((await only(p.mia)).status, MessageStatus.delivered);
  });

  test('refused: failed, the message delivered, no more pieces', () async {
    final p = await silentPair();
    await p.mia.sendPicture(large);
    await route(p);
    final row = (await p.mia.sent).single;

    await p.mia.report(report(row, PictureStanding.refused));
    await p.advance(const Duration(days: 2));

    expect((await p.mia.sent).single.state, SendState.failed);
    expect((await only(p.mia)).status, MessageStatus.delivered);
    expect(deposits(p.mia), 3);
    expect(p.mia.service.hasTimer, isFalse);
  });

  test('silence after the delivery: one piece after 10 min, 1 h, 6 h, '
      'daily', () async {
    final p = await silentPair();
    await p.mia.sendPicture(large);
    await route(p);
    await p.advance(const Duration(days: 1));
    expect(deposits(p.mia), 3, reason: 'not delivered: nothing');

    await p.mia.receive(AckMail((await only(p.mia)).messageId!));
    await p.advance(const Duration(seconds: 2));
    var count = deposits(p.mia);
    expect(count, 4);
    for (final pause in const [
      Duration(hours: 1),
      Duration(hours: 6),
      Duration(days: 1),
      Duration(days: 1),
    ]) {
      await p.advance(pause - minute * 2);
      expect(deposits(p.mia), count, reason: '$pause');
      await p.advance(minute * 2);
      expect(deposits(p.mia), ++count, reason: '$pause');
    }
  });

  test('at most ten times its pieces, then failed', () async {
    final p = await silentPair();
    await p.mia.sendPicture(small);
    await route(p);
    for (var i = 0; i < 12; i++) {
      await p.advance(const Duration(days: 1, minutes: 1));
      final row = (await p.mia.sent).single;
      if (row.state != SendState.sending) break;
      await p.mia.report(report(row, PictureStanding.missing, [1]));
      await p.advance(const Duration(seconds: 2));
    }

    expect((await p.mia.sent).single.state, SendState.failed);
    expect((await p.mia.sent).single.sent, 10);
  });

  test('300 pieces without progress, then one for each report', () async {
    final p = await silentPair();
    await p.mia.sendPicture(large);
    await route(p);
    final row = (await p.mia.sent).single;
    await (p.mia.db.update(
      p.mia.db.pictures,
    )).write(const PicturesCompanion(stalled: Value(300)));

    await p.advance(minute);
    await p.mia.report(report(row, PictureStanding.missing, [7]));
    await p.advance(minute);
    expect(deposits(p.mia), 4);

    // Progress: all of them again.
    await p.advance(const Duration(days: 1));
    final before = deposits(p.mia);
    await p.mia.report(report(row, PictureStanding.missing, [6]));
    await p.advance(minute);
    expect(deposits(p.mia) - before, 2);
  });

  test('no way: the chat rests 1 then 5 min, the piece does not '
      'count', () async {
    final p = await silentPair();
    p.mia.pieceFailure = DepositException(DepositStatus.noRoute);
    await p.mia.sendPicture(small);
    await route(p);
    expect(deposits(p.mia), 1);
    await p.advance(const Duration(seconds: 55));
    expect(deposits(p.mia), 1);
    await p.advance(const Duration(seconds: 10));
    expect(deposits(p.mia), 2);
    await p.advance(minute * 4);
    expect(deposits(p.mia), 2);

    p.mia.pieceFailure = null;
    await p.advance(minute * 2);
    expect(deposits(p.mia), 3);
    expect((await p.mia.sent).single.sent, 1);
  });

  test('a bad request fails at once', () async {
    final p = await silentPair();
    p.mia.pieceFailure = DepositException(DepositStatus.badRequest);
    await p.mia.sendPicture(large);
    await route(p);
    await p.advance(const Duration(days: 1));

    expect(deposits(p.mia), 1);
    expect((await p.mia.sent).single.state, SendState.failed);
  });

  test('a stored split which no longer fits fails', () async {
    final p = await silentPair();
    await p.mia.sendPicture(small);
    await (p.mia.db.update(
      p.mia.db.pictures,
    )).write(PicturesCompanion(pieceSize: Value(picturePieceSize() + 1)));
    await route(p);

    expect(deposits(p.mia), 0);
    expect((await p.mia.sent).single.state, SendState.failed);
  });

  test('a message failed for good fails its picture', () async {
    final p = await silentPair();
    await p.mia.connect(false);
    await p.mia.sendPicture(large);
    await p.mia.messages.markFinal((await only(p.mia)).id, 0);
    await p.mia.connect(true);
    await route(p);

    expect((await p.mia.sent).single.state, SendState.failed);
    expect(deposits(p.mia), 0);
  });

  test('after 30 days a waiting picture and its message fail, a report '
      'takes that back', () async {
    final p = await silentPair();
    for (var i = 0; i < 9; i++) {
      await p.mia.sendPicture(small);
    }
    await route(p);
    await p.advance(const Duration(days: 30));

    final sent = await p.mia.sent;
    expect(sent.map((r) => r.state).toSet(), {SendState.expired});
    expect((await p.mia.rows()).last.status, MessageStatus.failed);

    await p.mia.report(report(sent.first, PictureStanding.missing, [1]));
    await route(p);
    final again = await p.mia.sent;
    expect(
      again.singleWhere((r) => r.id == sent.first.id).state,
      SendState.sending,
    );
  });

  test('a piece the contact seals for a picture sent from here is '
      'ignored', () async {
    final p = await silentPair();
    await p.mia.sendPicture(small);
    final row = (await p.mia.sent).single;
    final bytes = await PicturePieces.seal(
      channelId: chat,
      picture: pictureOf(row),
      index: 0,
      bytes: Uint8List(row.size),
    );

    await p.mia.receive(PieceMail(bytes, 0));

    expect(await p.mia.db.select(p.mia.db.storedPieces).get(), isEmpty);
  });

  test('routing and reports reach the service through the sync', () async {
    final p = await silentPair();
    await p.mia.sendPicture(large);
    p.mia.sync.start();
    final row = (await p.mia.sent).single;
    p.mia.client.stateController.add(
      RoutingAckUpdate.ack(
        channelId: chat,
        messageIdHex: row.messageId,
        status: RoutingAck.statusStored,
        latencyMs: 0,
      ),
    );
    await Future<void>.delayed(Duration.zero);
    await p.mia.sync.stop();
    await p.mia.settle();
    expect(deposits(p.mia), greaterThan(0));

    p.mia.sync.start();
    p.mia.client.stateController.add(
      PictureReportReceived(
        conversationId: chat,
        report: report(row, PictureStanding.complete),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    await p.mia.sync.stop();
    await p.mia.settle();
    expect((await p.mia.sent).single.state, SendState.complete);
  });

  test('a text sent while eight pictures wait arrives without waiting for '
      'them', () async {
    final p = await Pair.create();
    for (var i = 0; i < 9; i++) {
      await p.mia.sendPicture(large);
    }
    await p.advance(const Duration(milliseconds: 1500));
    await p.mia.write('now');
    await p.advance(const Duration(milliseconds: 1100));

    expect(
      (await p.ben.rows()).map((m) => utf8.encode(m.content).length),
      contains(3),
    );
    expect(await p.mia.done, isFalse);
    await p.advance(const Duration(minutes: 1));
    expect(await p.mia.done, isTrue);
    expect(await p.ben.done, isTrue);
  });
}
