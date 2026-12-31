// The receiving of a picture: each rule, and the difficult courses.

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/repositories/picture_repository.dart';
import 'package:redpanda/services/picture_service.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/picture_world.dart';

const s45 = Duration(seconds: 45);
const minute = Duration(minutes: 1);

/// The pieces asked for.
List<int> missing(PictureStatus status) => [
  for (var i = 0; i < status.missing.length * 8; i++)
    if (hasPiece(status.missing, i)) i,
];

Future<void> complete(World w, Sent sent) async {
  expect((await w.row(sent))!.state, PictureState.complete);
  expect(await w.file(sent).readAsBytes(), sent.bytes);
  expect((await w.row(sent))!.key, isNull);
  expect(w.report.single.standing, PictureStanding.complete);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a piece which hangs on its way holds back no received '
      'picture', () async {
    final w = await World.create();
    final started = Completer<void>();
    final release = Completer<void>();
    // So that a failure ends: closing waits for the piece.
    addTearDown(() {
      if (!release.isCompleted) release.complete();
    });
    w.client.onPiece = () {
      if (!started.isCompleted) started.complete();
      return release.future;
    };
    await w.service.send(chat, Uint8List(100), '');
    await w.outbox.settled;
    final mine = (await w.db.select(w.db.messages).get()).single;
    await w.messages.markRoutedByNetworkId(chat, mine.messageId!);
    w.service.advance();
    await started.future;

    final a = Sent(1);
    await w.reference(a);
    await w.pieces(a, [0, 1, 2, 3]);

    expect((await w.row(a))!.state, PictureState.complete);
    release.complete();
    await w.service.sending;
  });

  test('reference first: pieces in any order make the picture, then nothing '
      'runs', () async {
    final w = await World.create();
    final a = Sent(1);

    await w.reference(a);
    await w.pieces(a, [3, 1, 0, 2]);

    await complete(w, a);
    expect(await w.stored, 0);
    expect(w.client.reports, hasLength(1));
    expect(w.service.hasTimer, isFalse);
    final message = (await w.db.select(w.db.messages).get()).single;
    expect(message.type, MessageType.picture);
    expect(message.content, 'look');
  });

  test('pieces first wait sealed and open with the reference', () async {
    final w = await World.create();
    final a = Sent(1);

    await w.pieces(a, [0, 1, 2, 3]);
    expect(await w.stored, 4);
    expect(w.client.reports, isEmpty);
    await w.reference(a);

    await complete(w, a);
  });

  test('mixed, over restarts', () async {
    final w = await World.create();
    final a = Sent(1);

    await w.pieces(a, [2]);
    await w.restart();
    await w.reference(a);
    await w.restart();
    await w.pieces(a, [0, 3]);
    await w.restart();
    await w.pieces(a, [1]);

    await complete(w, a);
  });

  test('a lost piece is asked for after the quiet time and the empty '
      'mailbox, a doubled one counts once', () async {
    final w = await World.create();
    final a = Sent(1);
    await w.reference(a);
    await w.pieces(a, [0, 2, 2, 3]);
    expect(await w.stored, 3);

    await w.drain(); // too early: it says nothing about what follows
    await w.advance(s45);
    expect(w.client.reports, isEmpty);
    await w.drain();

    expect(w.report.single.standing, PictureStanding.missing);
    expect(missing(w.report.single), [1]);
    await w.pieces(a, [1]);
    await complete(w, a);
  });

  test('without the word of a mailbox it asks after ten minutes of '
      'connection, in as many parts as they come', () async {
    final w = await World.create();
    await w.reference(Sent(1));

    for (var part = 0; part < 3; part++) {
      await w.advance(const Duration(minutes: 3));
      await w.connect(false);
      await w.advance(const Duration(hours: 1));
      expect(w.service.hasTimer, isFalse);
      await w.connect(true);
    }
    expect(w.client.reports, isEmpty);
    // 8 minutes 15 are waited.
    await w.advance(const Duration(seconds: 104));
    expect(w.client.reports, isEmpty);
    await w.advance(const Duration(seconds: 1));

    expect(w.client.reports, hasLength(1));
  });

  test('the waiting adds up over restarts', () async {
    final w = await World.create();
    await w.reference(Sent(1));

    for (var run = 0; run < 3; run++) {
      await w.advance(const Duration(minutes: 3));
      await w.restart();
    }
    expect(w.client.reports, isEmpty);
    await w.advance(const Duration(minutes: 2));

    expect(w.client.reports, hasLength(1));
  });

  test('the mailboxes of the contact take turns over restarts', () async {
    final w = await World.create();
    await w.reference(Sent(1));

    for (final pause in PictureService.pauses.take(3)) {
      await w.restart();
      await w.advance(pause);
      await w.drain();
    }

    expect([for (final r in w.client.reports) r.$3], [0, 1, 2]);
  });

  test('the pauses grow, a new piece starts them anew, the mailboxes of the '
      'contact take turns', () async {
    final w = await World.create();
    final a = Sent(1);
    await w.reference(a);

    Future<void> asks(Duration after) async {
      final before = w.client.reports.length;
      await w.advance(after - const Duration(seconds: 1));
      await w.drain();
      expect(w.client.reports, hasLength(before), reason: '$after too early');
      await w.advance(const Duration(seconds: 1));
      await w.drain();
      expect(w.client.reports, hasLength(before + 1), reason: '$after');
    }

    for (final pause in PictureService.pauses) {
      await asks(pause);
    }
    await asks(const Duration(days: 1));
    expect([for (final r in w.client.reports) r.$3], [0, 1, 2, 3, 4, 5, 6]);
    await w.pieces(a, [0]);
    await asks(s45);
  });

  test('one report for all open pictures of a chat', () async {
    final w = await World.create();
    await w.reference(Sent(1));
    await w.reference(Sent(2));

    await w.advance(s45);
    await w.drain();

    expect(w.client.reports, hasLength(1));
    expect(w.report, hasLength(2));
    expect(await w.resends, 1);
  });

  test('every report counts, and none goes where signs end', () async {
    final w = await World.create();
    await w.reference(Sent(1));
    for (var i = 0; i < 199; i++) {
      await w.messages.noteResend(chat, ['']);
    }

    await w.advance(s45);
    await w.drain();
    expect(await w.resends, 200);
    await w.advance(const Duration(minutes: 2));
    await w.drain();
    await w.advance(const Duration(days: 2));

    expect(w.client.reports, hasLength(1));
    expect(w.service.hasTimer, isFalse);
  });

  test('a report which did not leave is not counted and goes again', () async {
    final w = await World.create();
    await w.reference(Sent(1));
    w.client.failure = PictureReportSendException(chat, 'no route');
    await w.advance(s45);
    await w.drain();
    expect(await w.resends, 0);
    expect((await w.row(Sent(1)))!.step, 0);

    w.client.failure = null;
    await w.advance(minute);
    await w.drain();

    expect(w.client.reports, hasLength(1));
    expect(await w.resends, 1);
  });

  test('a report which may be encrypted stays counted', () async {
    for (final failure in [
      PictureReportSendException(chat, 'lost', encrypted: true),
      StateError('worker gone'),
    ]) {
      final w = await World.create();
      await w.reference(Sent(1));
      w.client.failure = failure;
      await w.advance(s45);
      await w.drain();

      expect(await w.resends, 1, reason: '$failure');
    }
  });

  test('a foreign piece under a known id goes at once and does not set the '
      'quiet time back', () async {
    final w = await World.create();
    final a = Sent(1);
    await w.reference(a);
    final foreign = await a.piece(0)
      ..[40] ^= 1;

    await w.advance(const Duration(seconds: 30));
    await w.item(foreign);
    expect(await w.stored, 0);
    await w.advance(const Duration(seconds: 15));
    await w.drain();

    expect(missing(w.report.single), [0, 1, 2, 3]);
  });

  test('a wrong checksum, no JPEG and a picture too large are refused at '
      'once', () async {
    for (final (sent, dimensions, broken) in [
      (Sent(1), (100, 100), true),
      (Sent(1, start: [0x89, 0x50]), (100, 100), false),
      (Sent(1), (2049, 10), false),
      (Sent(1), (10, 2049), false),
    ]) {
      final w = await World.create();
      w.dimensions = dimensions;
      await w.reference(sent);
      if (broken) {
        await (w.db.update(
          w.db.pictures,
        )).write(PicturesCompanion(sha256: Value(Uint8List(32))));
      }
      await w.pieces(sent, [0, 1, 2, 3]);

      expect((await w.row(sent))!.state, PictureState.refused);
      expect(w.report.single.standing, PictureStanding.refused);
      expect(await w.stored, 0);
      expect(await w.file(sent).exists(), isFalse);
    }
  });

  test('2048 points a side are taken', () async {
    final w = await World.create();
    w.dimensions = (2048, 2048);
    final a = Sent(1);
    await w.reference(a);
    await w.pieces(a, [0, 1, 2, 3]);

    await complete(w, a);
  });

  test('the size of a JPEG is read from its bytes', () async {
    final jpeg = img.encodeJpg(img.Image(width: 30, height: 20));

    expect(await encodedSize(jpeg), (30, 20));
    expect(await encodedSize(Uint8List.fromList([1, 2, 3])), isNull);
  });

  test(
    'a piece of a finished picture is answered, once in five minutes',
    () async {
      final w = await World.create();
      final a = Sent(1);
      await w.reference(a);
      await w.pieces(a, [0, 1, 2, 3]);

      await w.pieces(a, [0]);
      expect(w.client.reports, hasLength(1));
      await w.advance(const Duration(minutes: 5));
      await w.pieces(a, [0, 1]);

      expect(w.client.reports, hasLength(2));
      expect(w.report.single.standing, PictureStanding.complete);
      expect(await w.stored, 0);
      expect(await w.resends, 2);
    },
  );

  test('the ninth unfinished picture gives up the oldest', () async {
    final w = await World.create();
    for (var i = 1; i <= 9; i++) {
      await w.reference(Sent(i));
      await w.advance(const Duration(seconds: 1));
    }

    expect((await w.row(Sent(1)))!.state, PictureState.refused);
    expect((await w.row(Sent(2)))!.state, PictureState.open);
    expect((await w.row(Sent(9)))!.state, PictureState.open);
    expect(w.report.single.standing, PictureStanding.refused);
  });

  test('a second reference with a known id changes nothing', () async {
    final w = await World.create();
    final a = Sent(1);
    await w.reference(a);
    final other = Sent(1, length: 600);
    await w.reference(other, messageId: 'bb' * 16);
    await w.reference(a, messageId: 'cc' * 16);

    expect((await w.row(a))!.size, 1000);
    await w.pieces(a, [0, 1, 2, 3]);
    await complete(w, a);
    expect(await w.db.select(w.db.messages).get(), hasLength(3));
  });

  test(
    'storage full while writing: the pieces stay and it is tried again',
    () async {
      final w = await World.create();
      final a = Sent(1);
      // A file where the folder belongs.
      final blocked = File('${w.support.path}/pictures');
      await blocked.create();
      await w.reference(a);
      await w.pieces(a, [0, 1, 2, 3]);
      expect((await w.row(a))!.state, PictureState.open);
      expect(await w.stored, 4);
      expect(w.client.reports, isEmpty);
      expect(w.service.hasTimer, isTrue);

      await blocked.delete();
      await w.advance(minute);

      await complete(w, a);
    },
  );

  test('a file without its row, as after a crash in between, goes at the '
      'start and is written anew', () async {
    final w = await World.create();
    final a = Sent(1);
    await w.reference(a);
    await w.pieces(a, [0, 1, 2]);
    await w.file(a).create(recursive: true);
    final part = File('${w.file(a).path}.tmp');
    await part.create();

    await w.restart();
    expect(await w.file(a).exists(), isFalse);
    expect(await part.exists(), isFalse);
    await w.pieces(a, [3]);
    await w.restart();

    await complete(w, a);
  });

  test('a removed contact takes rows and files, at whatever step', () async {
    for (final steps in [0, 1, 3, 4]) {
      final w = await World.create();
      final a = Sent(1);
      if (steps > 0) await w.reference(a);
      await w.pieces(a, [0, 1, 2, 3].take(steps));
      if (steps == 0) await w.pieces(a, [0]);

      await w.sync.removeContact(chat);
      await w.pieces(a, [3]);
      await w.advance(const Duration(days: 1));

      expect(await w.db.select(w.db.pictures).get(), isEmpty);
      expect(await w.stored, 0);
      expect(await w.file(a).exists(), isFalse);
      expect(w.service.hasTimer, isFalse);
    }
  });

  test('unknown pieces: 300 a chat, 1000 in all, seven days; known ones do '
      'not count', () async {
    final w = await World.create();
    final a = Sent(1);
    final repository = PictureRepository(w.db);
    final now = w.wall.millisecondsSinceEpoch;
    for (var i = 0; i < 900; i++) {
      await repository.addPiece('other${i % 3}', 'x', Uint8List(1), now);
    }
    await w.reference(a);
    await w.pieces(a, [0]);
    for (var i = 0; i < 302; i++) {
      await w.item(await Sent(2).piece(0));
    }
    Future<int> of(String id) async =>
        (await repository.pieces(chat, id)).length;
    expect(await of(Sent(2).id), 300);
    await w.item(await Sent(3).piece(0));
    expect(await of(Sent(2).id), 299);
    expect(await of(Sent(3).id), 1);
    expect(await of(a.id), 1);
    // 1000 unknown ones and the known one.
    expect(await w.stored, 1001);

    await w.advance(const Duration(days: 7, minutes: 1));
    await w.restart();

    expect(await w.stored, 1);
  });

  test('clock set back: due, and nothing ends by it', () async {
    final w = await World.create();
    await w.reference(Sent(1));
    w.skew = -const Duration(days: 40);
    await w.drain();

    expect(w.client.reports, hasLength(1));
    expect((await w.row(Sent(1)))!.state, PictureState.open);
  });

  test('clock set forward: after 30 days the picture ends', () async {
    final w = await World.create();
    await w.reference(Sent(1));
    w.skew = const Duration(days: 30);
    await w.drain();

    expect((await w.row(Sent(1)))!.state, PictureState.expired);
    expect((await w.row(Sent(1)))!.key, isNull);
    expect(w.client.reports, isEmpty);
    expect(w.service.hasTimer, isFalse);
  });

  test('an odd piece is left out of its batch, the rest is stored', () async {
    final w = await World.create();
    w.sync.start();
    await w.db.customStatement(
      'CREATE TRIGGER odd BEFORE INSERT ON picture_pieces '
      "BEGIN SELECT RAISE(ABORT, 'odd'); END",
    );

    w.client.stateController.add(
      ReceivedBatch(
        id: 'b',
        channelId: chat,
        updates: [
          PicturePieceReceived(
            conversationId: chat,
            bytes: await Sent(1).piece(0),
          ),
          const DecryptedMessage(
            id: 'ff',
            channelId: chat,
            body: MessageBody(text: 'hi'),
          ),
        ],
      ),
    );
    await w.sync.stop();

    expect(w.client.confirmed.single.$2, isTrue);
    expect(await w.db.select(w.db.messages).get(), hasLength(1));
  });
  test('repeated answers are spaced per chat', () async {
    final w = await World.create();
    final both = [Sent(1), Sent(2)];
    for (final sent in both) {
      await w.reference(sent);
      await w.pieces(sent, [0, 1, 2, 3]);
    }

    var turn = 0;
    Future<void> answers(Duration gap) async {
      final before = w.client.reports.length;
      await w.advance(gap - const Duration(seconds: 1));
      await w.pieces(both[turn++ % 2], [0]);
      expect(w.client.reports, hasLength(before), reason: '$gap too early');
      await w.advance(const Duration(seconds: 1));
      await w.pieces(both[turn++ % 2], [0]);
      expect(w.client.reports, hasLength(before + 1), reason: '$gap');
    }

    for (final gap in PictureService.answerGaps) {
      await answers(gap);
    }
    await answers(const Duration(days: 1));
  });

  test(
    'no repeated answer from 100 counted on, a first report still goes',
    () async {
      final w = await World.create();
      final a = Sent(1);
      await w.reference(a);
      await w.pieces(a, [0, 1, 2, 3]);
      for (var i = 1; i < 100; i++) {
        await w.messages.noteResend(chat, ['']);
      }
      await w.advance(const Duration(days: 2));

      await w.pieces(a, [0]);
      expect(w.client.reports, hasLength(1));
      expect(await w.resends, 100);

      final b = Sent(2);
      await w.reference(b);
      await w.pieces(b, [0, 1, 2, 3]);
      expect(w.client.reports, hasLength(2));
    },
  );

  test(
    'a picture which fails keeps a timer and holds back no other chat',
    () async {
      for (final failing in [
        // completing the picture
        'NEW.state = 1',
        // counting its question
        "NEW.conversation_id = 'chat' AND NEW.step > 0",
      ]) {
        final w = await World.create();
        await w.addChat('other');
        await w.db.customStatement(
          'CREATE TRIGGER broken BEFORE UPDATE ON pictures WHEN $failing '
          "BEGIN SELECT RAISE(ABORT, 'broken'); END",
        );
        final a = Sent(1);
        await w.reference(a);
        await w.reference(Sent(2), to: 'other');
        if (failing == 'NEW.state = 1') await w.pieces(a, [0, 1, 2, 3]);

        await w.advance(const Duration(minutes: 11));

        expect(w.client.reports.map((r) => r.$1), contains('other'));
        expect(w.service.hasTimer, isTrue, reason: failing);
        await w.db.customStatement('DROP TRIGGER broken');
        await w.advance(minute);
        expect(w.client.reports.map((r) => r.$1), contains(chat));
      }
    },
  );

  test('a picture which cannot be stored leaves its message', () async {
    final w = await World.create();
    await w.db.customStatement(
      'CREATE TRIGGER broken BEFORE INSERT ON pictures '
      "BEGIN SELECT RAISE(ABORT, 'broken'); END",
    );

    await w.reference(Sent(1));

    final message = (await w.db.select(w.db.messages).get()).single;
    expect(message.type, MessageType.picture);
  });

  test('a contact removed while the file is written leaves none', () async {
    final w = await World.create();
    final a = Sent(1);
    await w.reference(a);
    w.onWrite = () => w.sync.removeContact(chat);

    await w.pieces(a, [0, 1, 2, 3]);

    expect(await w.db.select(w.db.pictures).get(), isEmpty);
    expect(await w.file(a).exists(), isFalse);
  });

  test('a picture which cannot be shown keeps why; with an id it is refused '
      'once', () async {
    for (final (fault, state) in [
      (PictureFault.needsNewerApp, PictureState.needsNewerApp),
      (PictureFault.unusable, PictureState.unusable),
    ]) {
      final w = await World.create();
      final a = Sent(1);
      await w.pieces(a, [0]);

      await w.reference(
        a,
        picture: UnshownPicture(fault, id: a.reference.place.id),
      );

      expect((await w.row(a))!.state, state);
      expect(await w.stored, 0);
      expect(w.report.single.standing, PictureStanding.refused);
      expect(w.report.single.id, a.reference.place.id);
      await w.advance(const Duration(days: 2));
      expect(w.client.reports, hasLength(1));

      await w.reference(
        a,
        messageId: 'bb' * 16,
        picture: UnshownPicture(fault),
      );
      final row = (await w.db.select(w.db.pictures).get()).last;
      expect(row.messageId, 'bb' * 16);
      expect(row.state, state);
      expect(w.client.reports, hasLength(1));
      await w.sync.removeContact(chat);
    }
  });

  test('a second reference with other content is kept as unusable', () async {
    final w = await World.create();
    final a = Sent(1);
    await w.reference(a);
    await w.reference(a, messageId: 'cc' * 16);
    await w.reference(Sent(1, length: 600), messageId: 'bb' * 16);

    final rows = await w.db.select(w.db.pictures).get();
    expect(
      {for (final row in rows) row.messageId: row.state},
      {a.messageId: PictureState.open, 'bb' * 16: PictureState.unusable},
    );
    expect(w.client.reports, isEmpty);
  });

  test('a picture which lacks nothing is not given up first', () async {
    final w = await World.create();
    // A file where the folder belongs: nothing can be written.
    await File('${w.support.path}/pictures').create();
    await w.reference(Sent(1));
    await w.pieces(Sent(1), [0, 1, 2, 3]);
    for (var i = 2; i <= 9; i++) {
      await w.advance(const Duration(seconds: 1));
      await w.reference(Sent(i));
    }

    expect((await w.row(Sent(1)))!.state, PictureState.open);
    expect((await w.row(Sent(2)))!.state, PictureState.refused);
  });

  /// A chat whose first picture was answered again four times: the next
  /// repeated answer is a day away.
  Future<(World, Sent)> worn() async {
    final w = await World.create();
    final a = Sent(1);
    await w.reference(a);
    await w.pieces(a, [0, 1, 2, 3]);
    for (final gap in PictureService.answerGaps) {
      await w.advance(gap);
      await w.pieces(a, [0]);
    }
    expect(w.client.reports, hasLength(5));
    return (w, a);
  }

  test(
    'a picture which finishes does not push a repeated answer back',
    () async {
      final (w, a) = await worn();
      await w.advance(const Duration(hours: 23));
      final b = Sent(2);
      await w.reference(b);
      await w.pieces(b, [0, 1, 2, 3]);
      await w.advance(const Duration(hours: 1));

      await w.pieces(a, [0]);

      expect(w.client.reports, hasLength(7));
      expect(w.report.single.id, a.reference.place.id);
    },
  );

  test(
    'after a week without a repeated answer the pauses start anew',
    () async {
      final (w, a) = await worn();
      await w.advance(PictureService.answersForgotten);
      await w.pieces(a, [0]);
      expect(w.client.reports, hasLength(6));

      await w.advance(const Duration(hours: 1));
      await w.pieces(a, [0]);

      expect(w.client.reports, hasLength(7));
    },
  );

  test('a finished row dated ahead does not count for the pauses', () async {
    final w = await World.create();
    w.skew = const Duration(days: 20);
    await w.reference(Sent(1));
    await w.pieces(Sent(1), [0, 1, 2, 3]);
    w.skew = Duration.zero;
    final b = Sent(2);
    await w.reference(b);
    await w.pieces(b, [0, 1, 2, 3]);
    await w.advance(const Duration(minutes: 5));
    await w.pieces(b, [0]);
    expect(w.client.reports, hasLength(3));

    await w.advance(const Duration(seconds: 1));
    await w.pieces(b, [0]);

    expect(w.client.reports, hasLength(3));
  });

  test('a question which did not leave keeps its waiting', () async {
    final w = await World.create();
    await w.reference(Sent(1));
    w.client.failure = PictureReportSendException(chat, 'no route');
    await w.advance(const Duration(minutes: 10, seconds: 45));
    expect(await w.resends, 0);

    w.client.failure = null;
    await w.advance(minute);

    expect(w.client.reports, hasLength(1));
  });
}
