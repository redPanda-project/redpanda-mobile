import 'dart:math';
import 'dart:typed_data';

import 'package:redpanda_light_client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/generated/client/channel_message.pb.dart'
    as client_pb;
import 'package:test/test.dart';

import '../helpers/garlic_test_utils.dart';

Uint8List _filled(int length, int value) =>
    Uint8List.fromList(List.filled(length, value));

/// A picture of [bytes] in pieces of [pieceSize].
ShownPicture _picture(
  Uint8List bytes, {
  int pieceSize = 256,
  int id = 1,
  int key = 2,
}) => ShownPicture(
  key: _filled(32, key),
  size: bytes.length,
  sha256: Uint8List.fromList(crypto.digest.hash(bytes)),
  place: MailboxPieces(
    id: _filled(16, id),
    count: (bytes.length + pieceSize - 1) ~/ pieceSize,
    pieceSize: pieceSize,
  ),
);

Uint8List _bytes(int length) =>
    Uint8List.fromList(List.generate(length, (i) => i * 7 % 251));

Future<Uint8List> _seal(
  ShownPicture picture,
  Uint8List whole,
  int index, {
  String channel = 'chat',
}) => PicturePieces.seal(
  channelId: channel,
  picture: picture,
  index: index,
  bytes: PicturePieces.slice(picture, whole, index),
);

Future<PicturePiece?> _open(
  List<int> item,
  ShownPicture picture, {
  String channel = 'chat',
}) => PicturePieces.open(item, channelId: channel, picture: picture);

client_pb.Picture _proto({
  int version = 1,
  int key = 32,
  int size = 600,
  int hash = 32,
  int id = 16,
  int count = 3,
  int pieceSize = 256,
}) => client_pb.Picture(
  version: version,
  key: Uint8List(key),
  size: size,
  sha256: Uint8List(hash),
  mailbox: client_pb.MailboxPieces(
    id: Uint8List(id),
    count: count,
    pieceSize: pieceSize,
  ),
);

PictureFault? _fault(client_pb.Picture pb) =>
    switch (PictureReference.fromProto(pb)) {
      UnshownPicture(:final fault) => fault,
      ShownPicture() => null,
    };

void main() {
  group('reference', () {
    test('travels with its caption', () {
      final picture = _picture(_bytes(600));
      final decoded = ChannelMessage.decode(
        ChannelMessage(
          messageId: _filled(16, 9),
          timestampMs: 1,
          content: 'caption',
          picture: picture,
        ).encode(),
      );
      expect(decoded.content, 'caption');
      expect(decoded.isPictureReport, isFalse);
      final read = decoded.picture! as ShownPicture;
      expect(read.key, picture.key);
      expect(read.size, 600);
      expect(read.sha256, picture.sha256);
      expect(read.place.id, picture.place.id);
      expect(read.place.count, 3);
      expect(read.place.pieceSize, 256);
      expect(read.toString(), isNot(contains('2, 2')));
    });

    test('takes the limits and nothing beyond them', () {
      expect(_fault(_proto()), isNull);
      expect(_fault(_proto(size: 1, count: 1)), isNull);
      expect(_fault(_proto(size: 51200, count: 200)), isNull);
      expect(_fault(_proto(size: 51200, count: 26, pieceSize: 2000)), isNull);
      for (final bad in [
        _proto(size: 0, count: 0),
        _proto(size: 51201, count: 26, pieceSize: 2000),
        _proto(pieceSize: 255),
        _proto(pieceSize: 2001, count: 1),
        _proto(count: 2),
        _proto(count: 4),
        _proto(size: 51200, count: 201, pieceSize: 255),
        _proto(key: 31),
        _proto(key: 33),
        _proto(hash: 31),
        _proto(id: 15),
      ]) {
        expect(_fault(bad), PictureFault.unusable, reason: '$bad');
      }
    });

    test('an unknown version or place needs a newer app, whatever else', () {
      expect(_fault(_proto(version: 2)), PictureFault.needsNewerApp);
      expect(
        _fault(_proto(version: 2, key: 1, size: 0)),
        PictureFault.needsNewerApp,
      );
      expect(_fault(_proto(version: 0)), PictureFault.needsNewerApp);
      expect(_fault(_proto()..clearPlace()), PictureFault.needsNewerApp);
    });

    test('hands up the id of one it cannot show, where there is one', () {
      Uint8List? id(client_pb.Picture pb) =>
          (PictureReference.fromProto(pb) as UnshownPicture).id;
      expect(id(_proto(version: 2)), Uint8List(16));
      expect(id(_proto(size: 0, count: 0)), Uint8List(16));
      expect(id(_proto(id: 15)), isNull);
      expect(id(_proto(version: 2)..clearPlace()), isNull);
    });

    test('nothing nonsensical can be made for sending', () {
      expect(
        () => MailboxPieces(id: Uint8List(16), count: 1, pieceSize: 100),
        throwsArgumentError,
      );
      expect(
        () => ShownPicture(
          key: Uint8List(32),
          size: 600,
          sha256: Uint8List(32),
          place: MailboxPieces(id: Uint8List(16), count: 2, pieceSize: 256),
        ),
        throwsArgumentError,
      );
      expect(
        () => const UnshownPicture(PictureFault.unusable).toProto(),
        throwsStateError,
      );
    });
  });

  group('report', () {
    PictureReport read(client_pb.PictureReport pb) =>
        PictureReport.fromProto(pb);
    client_pb.PictureState entry({
      int id = 16,
      client_pb.PictureState_State? state,
      List<int>? missing,
    }) => client_pb.PictureState(
      id: Uint8List(id),
      state: state ?? client_pb.PictureState_State.MISSING,
      missing: missing ?? [1],
    );

    test('travels as a kind of its own', () {
      final decoded = ChannelMessage.decode(
        ChannelMessage(
          messageId: _filled(16, 9),
          timestampMs: 1,
          content: '',
          pictureReport: PictureReport([
            PictureStatus(
              id: _filled(16, 1),
              standing: PictureStanding.missing,
              missing: Uint8List.fromList([5, 1]),
            ),
            PictureStatus(
              id: _filled(16, 2),
              standing: PictureStanding.complete,
            ),
            PictureStatus(
              id: _filled(16, 3),
              standing: PictureStanding.refused,
            ),
          ]),
        ).encode(),
      );
      expect(decoded.isPictureReport, isTrue);
      expect(decoded.isChannelAck, isFalse);
      final report = decoded.pictureReport!;
      expect(report.fault, isNull);
      expect(report.pictures.map((p) => p.standing), PictureStanding.values);
      expect(report.pictures.first.missing, [5, 1]);
      expect(report.pictures.last.id, _filled(16, 3));
    });

    test('an empty field is still a report', () {
      final bytes = client_pb.ChannelMessage(
        pictureReport: client_pb.PictureReport(),
      ).writeToBuffer();
      expect(ChannelMessage.decode(bytes).isPictureReport, isTrue);
    });

    test('a bad entry, too many or an unknown version drop it', () {
      client_pb.PictureReport of(List<client_pb.PictureState> entries) =>
          client_pb.PictureReport(version: 1, pictures: entries);
      expect(read(of(List.generate(8, (_) => entry()))).fault, isNull);
      expect(read(of([entry(missing: List.filled(25, 1))])).fault, isNull);
      for (final bad in [
        of(List.generate(9, (_) => entry())),
        of([entry(id: 15)]),
        of([entry(missing: [])]),
        of([entry(missing: List.filled(26, 1))]),
        of([entry(state: client_pb.PictureState_State.UNSPECIFIED)]),
        of([entry(state: client_pb.PictureState_State.COMPLETE)]),
      ]) {
        final report = read(bad);
        expect(report.fault, PictureFault.unusable, reason: '$bad');
        expect(report.pictures, isEmpty);
      }
      expect(
        read(
          client_pb.PictureReport(version: 2, pictures: [entry(id: 1)]),
        ).fault,
        PictureFault.needsNewerApp,
      );
    });

    test('a bitmap fits only its own piece count', () {
      bool fits(List<int> missing, int count) => PictureStatus(
        id: Uint8List(16),
        standing: PictureStanding.missing,
        missing: Uint8List.fromList(missing),
      ).fitsCount(count);
      expect(fits([0xff], 8), isTrue);
      expect(fits([0xff, 0x01], 9), isTrue);
      expect(fits([0xff, 0x02], 9), isFalse);
      expect(fits([0x08], 3), isFalse);
      expect(fits([0x04], 3), isTrue);
      expect(fits([1], 9), isFalse);
      expect(fits([1, 0], 8), isFalse);
    });
  });

  group('pieces', () {
    final whole = _bytes(600);

    test('open to their index and join to the picture', () async {
      final picture = _picture(whole);
      final opened = <int, Uint8List>{};
      for (final i in [2, 0, 1]) {
        final item = await _seal(picture, whole, i);
        expect(item.first, PicturePieces.version);
        expect(PicturePieces.idOf(item), picture.place.id);
        expect(item.length, PicturePieces.overhead + picture.pieceLength(i));
        final piece = (await _open(item, picture))!;
        expect(piece.index, i);
        expect(PicturePieces.join(picture, opened), isNull);
        opened[piece.index] = piece.bytes;
      }
      expect(PicturePieces.overhead, 47);
      expect(PicturePieces.join(picture, opened), whole);
      opened[0] = _filled(256, 0);
      expect(PicturePieces.join(picture, opened), isNull);
      opened[0] = _filled(255, 0);
      expect(PicturePieces.join(picture, opened), isNull);
    });

    test('two sealings of one piece differ', () async {
      final picture = _picture(whole);
      final a = await _seal(picture, whole, 0);
      final b = await _seal(picture, whole, 0);
      expect(a.sublist(17, 29), isNot(b.sublist(17, 29)));
      expect(a.sublist(29), isNot(b.sublist(29)));
    });

    test('do not open for another chat, picture, key or split', () async {
      final picture = _picture(whole);
      final item = await _seal(picture, whole, 0);
      expect(await _open(item, picture), isNotNull);
      expect(await _open(item, picture, channel: 'other'), isNull);
      expect(await _open(item, _picture(whole, id: 3)), isNull);
      expect(await _open(item, _picture(whole, key: 3)), isNull);
      // same count and first piece length, another size
      expect(await _open(item, _picture(_bytes(601))), isNull);
      expect(await _open(item, _picture(whole, pieceSize: 257)), isNull);
      // under another id the same key does not open it either
      final renamed = Uint8List.fromList(item)..setRange(1, 17, _filled(16, 3));
      expect(await _open(renamed, _picture(whole, id: 3)), isNull);
    });

    test('a wrong length for the index is refused', () async {
      final picture = _picture(whole);
      expect(
        () => PicturePieces.seal(
          channelId: 'chat',
          picture: picture,
          index: 2,
          bytes: _filled(256, 0),
        ),
        throwsArgumentError,
      );
      // sealed by hand, as a partner could
      Future<Uint8List> forged(int index, int length) async {
        final split = ByteData(8)
          ..setUint32(0, 600)
          ..setUint16(4, 3)
          ..setUint16(6, 256);
        final nonce = Uint8List(12);
        return Uint8List.fromList([
          7,
          ...picture.place.id,
          ...nonce,
          ...await crypto.e2e.aead.seal(
            picture.key,
            nonce,
            Uint8List.fromList([0, index, ...Uint8List(length)]),
            Uint8List.fromList([
              ...'redpanda picture piece 1chat'.codeUnits,
              ...picture.place.id,
              ...split.buffer.asUint8List(),
            ]),
          ),
        ]);
      }

      expect((await _open(await forged(2, 88), picture))!.index, 2);
      expect(await _open(await forged(2, 89), picture), isNull);
      expect(await _open(await forged(0, 88), picture), isNull);
      expect(await _open(await forged(3, 88), picture), isNull);
    });

    test('the version byte is no other envelope', () {
      final versions = [
        0x02,
        MessageCryptoV3.version,
        MessageCryptoV4.version,
        GroupCryptoSession.versionGroupMessage,
        GroupCryptoSession.versionSealedControl,
        PicturePieces.version,
      ];
      expect(versions.toSet(), hasLength(versions.length));
    });
  });

  group('piece size', () {
    test('is what four hops carry under either protocol', () {
      expect(picturePieceSize(), 1630);
      expect((PictureLimits.maxSize / picturePieceSize()).ceil(), 32);
    });

    test('a full sealed piece fits a deposit over 3 and 4 hops', () async {
      final whole = _bytes(PictureLimits.maxSize);
      final picture = _picture(whole, pieceSize: picturePieceSize());
      final item = await _seal(picture, whole, 0);
      for (final count in [3, 4]) {
        final hops = [
          for (var i = 0; i < count; i++)
            (await TestHop.generate(i + 1)).asGarlicHop,
        ];
        await GarlicBuilder.build(
          hops: hops,
          ohId: _filled(20, 1),
          payload: item,
        );
      }
    });
  });

  group('random and changed input', () {
    final random = Random(261);
    Uint8List noise(int length) =>
        Uint8List.fromList(List.generate(length, (_) => random.nextInt(256)));
    Uint8List mutate(Uint8List bytes) {
      final out = Uint8List.fromList(bytes);
      for (var i = random.nextInt(4); i >= 0; i--) {
        out[random.nextInt(out.length)] = random.nextInt(256);
      }
      return random.nextInt(4) == 0
          ? Uint8List.sublistView(out, 0, random.nextInt(out.length))
          : out;
    }

    test('a message is read or is a FormatException', () {
      final valid = [
        ChannelMessage(
          messageId: _filled(16, 1),
          timestampMs: 1,
          content: 'c',
          picture: _picture(_bytes(600)),
        ).encode(),
        ChannelMessage(
          messageId: _filled(16, 1),
          timestampMs: 1,
          content: '',
          pictureReport: PictureReport([
            PictureStatus(
              id: _filled(16, 1),
              standing: PictureStanding.missing,
              missing: _filled(4, 1),
            ),
          ]),
        ).encode(),
      ];
      var read = 0;
      for (var i = 0; i < 6000; i++) {
        // half of the noise sits inside the two new fields
        final inner = noise(random.nextInt(60));
        final bytes = switch (i % 3) {
          0 => mutate(valid[random.nextInt(2)]),
          1 => noise(random.nextInt(100)),
          _ => Uint8List.fromList([
            random.nextBool() ? 0x62 : 0x6a,
            inner.length,
            ...inner,
          ]),
        };
        try {
          ChannelMessage.decode(bytes);
          read++;
        } on FormatException {
          // the whole message is malformed
        }
      }
      expect(read, greaterThan(500));
    });

    test('no changed or random item opens or throws', () async {
      final whole = _bytes(600);
      final picture = _picture(whole);
      final item = await _seal(picture, whole, 1);
      for (var i = 0; i < 1000; i++) {
        final bytes = i.isEven ? mutate(item) : noise(random.nextInt(400));
        if (i % 4 == 1 && bytes.length > 17) {
          bytes
            ..[0] = PicturePieces.version
            ..setRange(1, 17, picture.place.id);
        }
        PicturePieces.idOf(bytes);
        final same =
            bytes.length == item.length &&
            List.generate(
              item.length,
              (j) => bytes[j] == item[j],
            ).every((equal) => equal);
        expect(await _open(bytes, picture), same ? isNotNull : isNull);
      }
    });
  });
}
