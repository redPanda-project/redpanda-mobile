/// Sealing and opening the pieces of a picture.
///
/// Wire format of one mailbox item:
///
/// ```
/// [0x07][id 16][nonce 12][AES-256-GCM(key, nonce, index(2 BE) || bytes) + tag]
/// aad = "redpanda picture piece 1" || utf8(channelId) || id
///       || size(4 BE) || count(2 BE) || piece_size(2 BE)
/// ```
///
/// The index travels sealed, so a mailbox does not learn the order; the
/// additional data binds chat, picture and split.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/domain/picture_reference.dart';

/// One opened piece.
final class PicturePiece {
  final int index;
  final Uint8List bytes;

  const PicturePiece(this.index, this.bytes);
}

abstract final class PicturePieces {
  /// The format version byte, next to those of the message envelopes.
  static const int version = 0x07;

  static const int _nonceLength = 12;
  static const int _tagLength = 16;
  static const int _headerLength = 1 + PictureLimits.idLength + _nonceLength;

  /// Bytes of a sealed piece beyond its picture bytes.
  static const int overhead = _headerLength + 2 + _tagLength;

  static final List<int> _domain = ascii.encode('redpanda picture piece 1');

  static Uint8List _aad(String channelId, ShownPicture picture) {
    final split = ByteData(8)
      ..setUint32(0, picture.size)
      ..setUint16(4, picture.place.count)
      ..setUint16(6, picture.place.pieceSize);
    return Uint8List.fromList([
      ..._domain,
      ...utf8.encode(channelId),
      ...picture.place.id,
      ...split.buffer.asUint8List(),
    ]);
  }

  /// The bytes of piece [index] within the whole picture [bytes].
  static Uint8List slice(ShownPicture picture, Uint8List bytes, int index) {
    if (bytes.length != picture.size) {
      throw ArgumentError('${bytes.length} bytes, not ${picture.size}');
    }
    final length = picture.pieceLength(index);
    final start = index * picture.place.pieceSize;
    return Uint8List.sublistView(bytes, start, start + length);
  }

  /// Seals the piece [index]. Every call draws a new nonce, also when the
  /// same piece is sent again.
  static Future<Uint8List> seal({
    required String channelId,
    required ShownPicture picture,
    required int index,
    required List<int> bytes,
  }) async {
    if (bytes.length != picture.pieceLength(index)) {
      throw ArgumentError(
        'piece $index has ${picture.pieceLength(index)} bytes, '
        'not ${bytes.length}',
      );
    }
    final plaintext = Uint8List(2 + bytes.length)
      ..[0] = index >> 8
      ..[1] = index & 0xff
      ..setRange(2, 2 + bytes.length, bytes);
    final nonce = crypto.random.bytes(_nonceLength);
    final sealed = await crypto.e2e.aead.seal(
      picture.key,
      nonce,
      plaintext,
      _aad(channelId, picture),
    );
    return Uint8List.fromList([
      version,
      ...picture.place.id,
      ...nonce,
      ...sealed,
    ]);
  }

  /// The id of the picture [item] claims to belong to, without opening it;
  /// null if it is not a piece.
  static Uint8List? idOf(List<int> item) {
    if (item.length <= overhead ||
        item.length > overhead + PictureLimits.maxPieceSize ||
        item[0] != version) {
      return null;
    }
    return Uint8List.fromList(item.sublist(1, 1 + PictureLimits.idLength));
  }

  /// Opens [item] as a piece of [picture] in the chat [channelId]; null if it
  /// is none: another picture, chat or split, changed bytes, an index outside
  /// the picture or a wrong length for its index.
  static Future<PicturePiece?> open(
    List<int> item, {
    required String channelId,
    required ShownPicture picture,
  }) async {
    final id = idOf(item);
    if (id == null || item.length > overhead + picture.place.pieceSize) {
      return null;
    }
    for (var i = 0; i < id.length; i++) {
      if (id[i] != picture.place.id[i]) return null;
    }
    final data = Uint8List.fromList(item);
    final Uint8List plaintext;
    try {
      plaintext = await crypto.e2e.aead.open(
        picture.key,
        Uint8List.sublistView(data, 1 + PictureLimits.idLength, _headerLength),
        Uint8List.sublistView(data, _headerLength),
        _aad(channelId, picture),
      );
    } on AeadAuthenticationException {
      return null;
    }
    final index = plaintext[0] << 8 | plaintext[1];
    if (index >= picture.place.count ||
        plaintext.length - 2 != picture.pieceLength(index)) {
      return null;
    }
    return PicturePiece(index, Uint8List.sublistView(plaintext, 2));
  }

  /// The whole picture from its [pieces] by index; null while one is missing,
  /// or if a length or the checksum is wrong.
  static Uint8List? join(ShownPicture picture, Map<int, Uint8List> pieces) {
    final count = picture.place.count;
    for (var i = 0; i < count; i++) {
      if (pieces[i]?.length != picture.pieceLength(i)) return null;
    }
    final whole = Uint8List(picture.size);
    for (var i = 0; i < count; i++) {
      final start = i * picture.place.pieceSize;
      whole.setRange(start, start + pieces[i]!.length, pieces[i]!);
    }
    final hash = crypto.digest.hash(whole);
    for (var i = 0; i < PictureLimits.hashLength; i++) {
      if (hash[i] != picture.sha256[i]) return null;
    }
    return whole;
  }
}
