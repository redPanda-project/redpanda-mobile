/// What travels about a picture: the reference in its chat message and the
/// receiver's report about the pictures still open.
///
/// Both come from the chat partner. Reading them never throws: what cannot be
/// used says why in its [PictureFault]. The version is read first, and of an
/// unknown one nothing is used but the id of a reference, so that its sender
/// can be told. The constructors are for what is sent and throw
/// [ArgumentError] on values no reader would take.
library;

import 'dart:typed_data';

import 'package:redpanda_light_client/src/generated/client/channel_message.pb.dart'
    as client_pb;

abstract final class PictureLimits {
  static const int version = 1;
  static const int keyLength = 32;
  static const int hashLength = 32;
  static const int idLength = 16;
  static const int maxSize = 50 * 1024;
  static const int minPieceSize = 256;
  static const int maxPieceSize = 2000;
  static const int maxPieces = 200;
  static const int maxReportEntries = 8;

  /// Bytes of a bitmap with one bit for each of [count] pieces.
  static int bitmapLength(int count) => (count + 7) ~/ 8;
}

bool _same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Why a reference or a report cannot be used.
enum PictureFault {
  /// An unknown version, or a place this build does not know.
  needsNewerApp,

  /// Numbers or lengths that do not fit.
  unusable,
}

/// Where the bytes of a picture lie.
sealed class PicturePlace {
  const PicturePlace();
}

/// In the receiver's mailboxes, as [count] pieces of [pieceSize] bytes each,
/// the last one with the rest.
final class MailboxPieces extends PicturePlace {
  final Uint8List id;
  final int count;
  final int pieceSize;

  MailboxPieces({
    required this.id,
    required this.count,
    required this.pieceSize,
  }) {
    if (!_fits(id, count, pieceSize)) {
      throw ArgumentError('not a split into pieces: $count of $pieceSize');
    }
  }

  static bool _fits(List<int> id, int count, int pieceSize) =>
      id.length == PictureLimits.idLength &&
      count >= 1 &&
      count <= PictureLimits.maxPieces &&
      pieceSize >= PictureLimits.minPieceSize &&
      pieceSize <= PictureLimits.maxPieceSize;

  @override
  bool operator ==(Object other) =>
      other is MailboxPieces &&
      other.count == count &&
      other.pieceSize == pieceSize &&
      _same(other.id, id);

  @override
  int get hashCode => Object.hash(count, pieceSize, Object.hashAll(id));

  @override
  String toString() => 'MailboxPieces($count of $pieceSize)';
}

/// The picture of a chat message.
sealed class PictureReference {
  const PictureReference();

  factory PictureReference.fromProto(client_pb.Picture pb) {
    if (pb.version != PictureLimits.version ||
        pb.whichPlace() != client_pb.Picture_Place.mailbox) {
      return UnshownPicture(PictureFault.needsNewerApp, id: _idIn(pb));
    }
    final box = pb.mailbox;
    if (!MailboxPieces._fits(box.id, box.count, box.pieceSize) ||
        !ShownPicture._fits(
          pb.key,
          pb.size,
          pb.sha256,
          box.count,
          box.pieceSize,
        )) {
      return UnshownPicture(PictureFault.unusable, id: _idIn(pb));
    }
    return ShownPicture(
      key: Uint8List.fromList(pb.key),
      size: pb.size,
      sha256: Uint8List.fromList(pb.sha256),
      place: MailboxPieces(
        id: Uint8List.fromList(box.id),
        count: box.count,
        pieceSize: box.pieceSize,
      ),
    );
  }

  static Uint8List? _idIn(client_pb.Picture pb) =>
      pb.whichPlace() == client_pb.Picture_Place.mailbox &&
          pb.mailbox.id.length == PictureLimits.idLength
      ? Uint8List.fromList(pb.mailbox.id)
      : null;

  /// Throws [StateError] for an [UnshownPicture]: it is never sent on.
  client_pb.Picture toProto();
}

/// A reference this build can show.
final class ShownPicture extends PictureReference {
  /// For this picture only.
  final Uint8List key;

  /// Of the whole picture.
  final int size;
  final Uint8List sha256;

  final MailboxPieces place;

  ShownPicture({
    required this.key,
    required this.size,
    required this.sha256,
    required this.place,
  }) {
    if (!_fits(key, size, sha256, place.count, place.pieceSize)) {
      throw ArgumentError('not a picture reference: $size bytes, $place');
    }
  }

  static bool _fits(
    List<int> key,
    int size,
    List<int> sha256,
    int count,
    int pieceSize,
  ) =>
      key.length == PictureLimits.keyLength &&
      sha256.length == PictureLimits.hashLength &&
      size >= 1 &&
      size <= PictureLimits.maxSize &&
      count == (size + pieceSize - 1) ~/ pieceSize;

  /// Picture bytes in the piece [index].
  int pieceLength(int index) {
    RangeError.checkValidIndex(index, this, 'index', place.count);
    return index < place.count - 1
        ? place.pieceSize
        : size - place.pieceSize * (place.count - 1);
  }

  @override
  client_pb.Picture toProto() => client_pb.Picture(
    version: PictureLimits.version,
    key: key,
    size: size,
    sha256: sha256,
    mailbox: client_pb.MailboxPieces(
      id: place.id,
      count: place.count,
      pieceSize: place.pieceSize,
    ),
  );

  @override
  bool operator ==(Object other) =>
      other is ShownPicture &&
      other.size == size &&
      other.place == place &&
      _same(other.key, key) &&
      _same(other.sha256, sha256);

  @override
  int get hashCode => Object.hash(size, place, Object.hashAll(sha256));

  @override
  String toString() => 'ShownPicture($size bytes, $place)';
}

/// A reference of which only the caption can be shown.
final class UnshownPicture extends PictureReference {
  final PictureFault fault;

  /// The id of the picture, where it could be read.
  final Uint8List? id;

  const UnshownPicture(this.fault, {this.id});

  @override
  client_pb.Picture toProto() =>
      throw StateError('an unreadable picture reference is not sent');

  @override
  bool operator ==(Object other) =>
      other is UnshownPicture &&
      other.fault == fault &&
      _same(other.id ?? const [], id ?? const []);

  @override
  int get hashCode => Object.hash(fault, Object.hashAll(id ?? const []));

  @override
  String toString() => 'UnshownPicture(${fault.name})';
}

enum PictureStanding {
  missing,
  complete,

  /// It will never be complete.
  refused,
}

/// How one picture stands at its receiver.
final class PictureStatus {
  final Uint8List id;
  final PictureStanding standing;

  /// For [PictureStanding.missing] one bit per piece, lowest bit first;
  /// empty otherwise.
  final Uint8List missing;

  PictureStatus({required this.id, required this.standing, Uint8List? missing})
    : missing = missing ?? Uint8List(0) {
    if (!_fits(id, standing, this.missing)) {
      throw ArgumentError('not a picture status: ${standing.name}');
    }
  }

  static final int _maxBitmap = PictureLimits.bitmapLength(
    PictureLimits.maxPieces,
  );

  static bool _fits(
    List<int> id,
    PictureStanding standing,
    List<int> missing,
  ) =>
      id.length == PictureLimits.idLength &&
      (standing == PictureStanding.missing
          ? missing.isNotEmpty && missing.length <= _maxBitmap
          : missing.isEmpty);

  /// Whether [missing] is a bitmap over exactly [count] pieces. Only the
  /// owner of the picture knows [count], so it asks before using the bits.
  bool fitsCount(int count) =>
      standing == PictureStanding.missing &&
      missing.length == PictureLimits.bitmapLength(count) &&
      (count % 8 == 0 || missing.last >> (count % 8) == 0);

  @override
  String toString() => 'PictureStatus(${standing.name})';
}

/// The receiver's report about the open pictures of a chat.
final class PictureReport {
  /// Empty when there is a [fault].
  final List<PictureStatus> pictures;

  /// A report with a fault is dropped without a word.
  final PictureFault? fault;

  PictureReport(List<PictureStatus> pictures)
    : pictures = List.unmodifiable(pictures),
      fault = null {
    if (pictures.length > PictureLimits.maxReportEntries) {
      throw ArgumentError('too many pictures in a report: ${pictures.length}');
    }
  }

  const PictureReport._faulty(PictureFault this.fault) : pictures = const [];

  factory PictureReport.fromProto(client_pb.PictureReport pb) {
    if (pb.version != PictureLimits.version) {
      return const PictureReport._faulty(PictureFault.needsNewerApp);
    }
    const unusable = PictureReport._faulty(PictureFault.unusable);
    if (pb.pictures.length > PictureLimits.maxReportEntries) return unusable;
    final pictures = <PictureStatus>[];
    for (final entry in pb.pictures) {
      final standing = switch (entry.state) {
        client_pb.PictureState_State.MISSING => PictureStanding.missing,
        client_pb.PictureState_State.COMPLETE => PictureStanding.complete,
        client_pb.PictureState_State.REFUSED => PictureStanding.refused,
        _ => null,
      };
      if (standing == null ||
          !PictureStatus._fits(entry.id, standing, entry.missing)) {
        return unusable;
      }
      pictures.add(
        PictureStatus(
          id: Uint8List.fromList(entry.id),
          standing: standing,
          missing: Uint8List.fromList(entry.missing),
        ),
      );
    }
    return PictureReport(pictures);
  }

  /// Throws [StateError] for a report with a [fault].
  client_pb.PictureReport toProto() {
    if (fault != null) throw StateError('an unreadable report is not sent');
    return client_pb.PictureReport(
      version: PictureLimits.version,
      pictures: [
        for (final picture in pictures)
          client_pb.PictureState(
            id: picture.id,
            state: switch (picture.standing) {
              PictureStanding.missing => client_pb.PictureState_State.MISSING,
              PictureStanding.complete => client_pb.PictureState_State.COMPLETE,
              PictureStanding.refused => client_pb.PictureState_State.REFUSED,
            },
            missing: picture.missing.isEmpty ? null : picture.missing,
          ),
      ],
    );
  }

  @override
  String toString() => fault == null
      ? 'PictureReport(${pictures.join(', ')})'
      : 'PictureReport(${fault!.name})';
}
