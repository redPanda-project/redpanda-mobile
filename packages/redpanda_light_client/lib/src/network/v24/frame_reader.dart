import 'dart:typed_data';

import 'package:meta/meta.dart';

/// `u8(type) ‖ u32(length)`, big-endian.
const int frameHeaderLength = 5;

/// The frame `u8(type) ‖ u32(length) ‖ body`.
Uint8List frameBytes(int type, List<int> body) {
  final frame = Uint8List(frameHeaderLength + body.length)
    ..[0] = type
    ..setAll(frameHeaderLength, body);
  ByteData.sublistView(frame).setUint32(1, body.length);
  return frame;
}

/// Why a header was refused.
enum FrameFault { unexpectedType, tooLong, tooShort }

class FrameException implements Exception {
  final FrameFault fault;

  FrameException(this.fault);

  @override
  String toString() => 'FrameException: ${fault.name}';
}

/// One frame; the body is as on the wire.
typedef Frame = ({int type, Uint8List body});

/// Cuts a byte stream into protocol-24 frames, one per call of [next]. Type and
/// length are judged as soon as the header is there, before the body is waited
/// for, and the next header only by the next call, after the frame before it
/// has been processed. The caller takes out every complete frame before it
/// feeds again; [feed] has no limit of its own. Java:
/// `im.redpanda.transport.v24.FrameReaderV24`.
final class FrameReader {
  Uint8List _buffer = Uint8List(0);
  int _start = 0;
  int _end = 0;
  FrameFault? _fault;

  /// The bytes fed and not handed out yet.
  int get buffered => _end - _start;

  /// The size of the buffer behind [buffered].
  @visibleForTesting
  int get capacity => _buffer.length;

  /// Adds received bytes; after a refused header they are dropped.
  void feed(List<int> bytes) {
    if (_fault != null) return;
    if (_end + bytes.length > _buffer.length) {
      // At least doubled, so that many small reads do not copy quadratically.
      final wanted = buffered + bytes.length;
      _move(wanted > 2 * buffered ? wanted : 2 * buffered);
    }
    _buffer.setAll(_end, bytes);
    _end += bytes.length;
  }

  /// The next frame, or null if it is not complete yet. [accepts] names the
  /// types acceptable now, [maxLength] and [minLength] the bounds of the
  /// `length` of one of them. Throws [FrameException] if the header is not
  /// acceptable; the reader stays unusable.
  Frame? next({
    required bool Function(int type) accepts,
    required int Function(int type) maxLength,
    required int Function(int type) minLength,
  }) {
    final earlier = _fault;
    if (earlier != null) throw FrameException(earlier);
    if (buffered < frameHeaderLength) return null;
    final type = _buffer[_start];
    final length = ByteData.sublistView(_buffer).getUint32(_start + 1);
    if (!accepts(type)) throw _refuse(FrameFault.unexpectedType);
    if (length > maxLength(type)) throw _refuse(FrameFault.tooLong);
    if (length < minLength(type)) throw _refuse(FrameFault.tooShort);
    if (buffered - frameHeaderLength < length) return null;
    final from = _start + frameHeaderLength;
    final body = _buffer.sublist(from, from + length);
    _start = from + length;
    // Gives back what a large frame has left mostly unused.
    if (_buffer.length > 2 * buffered) _move(buffered);
    return (type: type, body: body);
  }

  /// Puts what is buffered at the start of a new buffer of [capacity].
  void _move(int capacity) {
    final pending = buffered;
    _buffer = Uint8List(capacity)..setRange(0, pending, _buffer, _start);
    _start = 0;
    _end = pending;
  }

  FrameException _refuse(FrameFault fault) {
    _fault = fault;
    _buffer = Uint8List(0);
    _start = _end = 0;
    return FrameException(fault);
  }
}
