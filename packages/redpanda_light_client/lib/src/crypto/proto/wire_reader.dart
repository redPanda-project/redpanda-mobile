import 'dart:typed_data';

/// The bytes are not the protobuf message they should be. The one exception of
/// `proto/`, whatever the input. Java:
/// `im.redpanda.crypto.proto.MalformedCryptoMessageException`.
class MalformedCryptoMessageException implements Exception {
  final String message;

  MalformedCryptoMessageException(this.message);

  @override
  String toString() => 'MalformedCryptoMessageException: $message';
}

/// Wire types of the protobuf encoding.
abstract final class WireType {
  static const int varint = 0;
  static const int fixed64 = 1;
  static const int lengthDelimited = 2;
  static const int startGroup = 3;
  static const int endGroup = 4;
  static const int fixed32 = 5;
}

/// Reads one protobuf message field by field, by the rules of protobuf-java
/// that signed data of the node is read with ("Reading the protobuf" in the
/// README of the shared vectors). The generated Dart code differs from them.
///
/// Every access is bounds-checked first; every fault is a
/// [MalformedCryptoMessageException].
final class WireReader {
  /// Deepest nesting of embedded messages and groups, counted together; the
  /// message being parsed is level 0.
  static const int maxDepth = 100;

  final Uint8List _bytes;
  final int _depth;
  int _position = 0;

  WireReader(this._bytes) : _depth = 0;

  WireReader._(this._bytes, this._depth);

  bool get isAtEnd => _position >= _bytes.length;

  /// A varint of at most 10 bytes; bits above 64 are dropped.
  int varint() {
    var value = 0;
    for (var shift = 0; shift < 70; shift += 7) {
      if (isAtEnd) throw _malformed('truncated varint');
      final byte = _bytes[_position++];
      value |= (byte & 0x7f) << shift;
      if (byte < 0x80) return value;
    }
    throw _malformed('varint of more than 10 bytes');
  }

  /// The low 32 bits of a varint, unsigned.
  int uint32() => varint() & 0xFFFFFFFF;

  /// The field number and wire type that start the next field.
  ({int field, int type}) tag() {
    final tag = uint32();
    final field = tag >> 3;
    if (field == 0) throw _malformed('field number 0');
    return (field: field, type: tag & 7);
  }

  /// A length-delimited value, as a view of the input.
  Uint8List bytes() {
    final length = uint32();
    // From 2^31 the length is negative as an int32.
    if (length > 0x7FFFFFFF) throw _malformed('negative length');
    return _take(length);
  }

  /// The embedded message that follows, one level deeper.
  WireReader message() {
    if (_depth >= maxDepth) throw _malformed('nested too deep');
    return WireReader._(bytes(), _depth + 1);
  }

  /// Skips the value of an unknown field with [tag], a group as a whole.
  void skip(({int field, int type}) tag) => _skip(tag, _depth);

  void _skip(({int field, int type}) tag, int depth) {
    switch (tag.type) {
      case WireType.varint:
        varint();
      case WireType.fixed64:
        _take(8);
      case WireType.lengthDelimited:
        bytes();
      case WireType.startGroup:
        if (depth >= maxDepth) throw _malformed('nested too deep');
        while (true) {
          final inner = this.tag();
          if (inner.type == WireType.endGroup) {
            if (inner.field == tag.field) return;
            throw _malformed('group end mismatch');
          }
          _skip(inner, depth + 1);
        }
      case WireType.fixed32:
        _take(4);
      default:
        // A group end without its start, or wire type 6 or 7.
        throw _malformed('wire type ${tag.type}');
    }
  }

  Uint8List _take(int length) {
    if (length > _bytes.length - _position) throw _malformed('truncated field');
    final start = _position;
    _position += length;
    return Uint8List.sublistView(_bytes, start, _position);
  }

  static MalformedCryptoMessageException _malformed(String why) =>
      MalformedCryptoMessageException(why);
}
