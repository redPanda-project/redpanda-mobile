import 'dart:typed_data';

/// The protocol layer a suite belongs to (MS-CA spec §1). The wire value is
/// the high byte of a [SuiteId].
enum Layer {
  /// Transport between two nodes.
  link(0x01),

  /// Garlic / onion layers.
  onion(0x02),

  /// End-to-end: 1:1 ratchet and groups.
  e2e(0x03);

  const Layer(this.code);

  /// High byte of the [SuiteId]s of this layer.
  final int code;
}

/// Thrown when an [AlgId] or [SuiteId] is not known to a provider or
/// registry. An [Exception], not an [Error]: ids come from the peer, so an
/// unknown one is an ordinary outcome that callers catch.
class UnknownCryptoIdException implements Exception {
  final String message;

  UnknownCryptoIdException(this.message);

  @override
  String toString() => 'UnknownCryptoIdException: $message';
}

/// Identifies one concrete algorithm with its parameters (u16, MS-CA spec
/// §2.2).
///
/// Opaque on purpose: protocol code moves it through codecs
/// ([writeTo]/[readFrom]/[fromWire]) and hands it to a registry, but never branches on
/// it. The id constants live in `suite/` (spec §8.2).
///
/// `==`/[hashCode] exist for registry lookups, [toString] for diagnostics
/// and [toBytes] for the registry rows' JSON form (`suite/`). Protocol code
/// must not branch on any of them (`id.toString() == '0x0181'`,
/// `id.toBytes()[1]`); the import rule cannot see such a comparison, it is
/// a matter of review.
final class AlgId {
  final int _value;

  /// Wraps the u16 registry value. Only `suite/`, `provider/` and tests
  /// construct ids from literals.
  const AlgId(int value)
    : assert(value >= 0 && value <= 0xFFFF, 'AlgId is a u16'),
      _value = value;

  /// Reads a big-endian u16 from [bytes] at [offset]. Throws
  /// [FormatException] unless two bytes are there.
  factory AlgId.readFrom(List<int> bytes, [int offset = 0]) =>
      AlgId(_readU16(bytes, offset));

  /// The id of a number a codec decoded (for example a protobuf `uint32`).
  /// Throws [UnknownCryptoIdException] outside `0..0xFFFF`.
  factory AlgId.fromWire(int value) => AlgId(_checkU16(value));

  /// Appends the id as big-endian u16.
  void writeTo(BytesBuilder out) => out.add(toBytes());

  /// The id as two big-endian bytes.
  Uint8List toBytes() => _u16(_value);

  @override
  bool operator ==(Object other) => other is AlgId && other._value == _value;

  @override
  int get hashCode => _value;

  @override
  String toString() => _hex(_value);
}

/// Identifies one registry row of one layer (u16, MS-CA spec §2.3). The high
/// byte is the layer; `0xFF00`–`0xFFFF` are test-only.
///
/// Opaque like [AlgId], with the same caveat: `==`, [hashCode], [toString]
/// and [toBytes] serve the registry and diagnostics, and protocol code must
/// not branch on them.
final class SuiteId {
  final int _value;

  /// Wraps the u16 registry value.
  const SuiteId(int value)
    : assert(value >= 0 && value <= 0xFFFF, 'SuiteId is a u16'),
      _value = value;

  /// Reads a big-endian u16 from [bytes] at [offset]. Throws
  /// [FormatException] unless two bytes are there.
  factory SuiteId.readFrom(List<int> bytes, [int offset = 0]) =>
      SuiteId(_readU16(bytes, offset));

  /// The id of a number a codec decoded (for example a protobuf `uint32`).
  /// Throws [UnknownCryptoIdException] outside `0..0xFFFF`.
  factory SuiteId.fromWire(int value) => SuiteId(_checkU16(value));

  /// Appends the id as big-endian u16.
  void writeTo(BytesBuilder out) => out.add(toBytes());

  /// The id as two big-endian bytes.
  Uint8List toBytes() => _u16(_value);

  /// True for the test-only range `0xFF00`–`0xFFFF`, which production
  /// registries reject. Such an id carries no layer.
  bool get isTestOnly => (_value >> 8) == 0xFF;

  /// The layer encoded in the high byte.
  ///
  /// Throws [UnknownCryptoIdException] when the high byte is not a layer (which
  /// includes the test-only range).
  Layer get layer {
    final high = _value >> 8;
    for (final layer in Layer.values) {
      if (layer.code == high) return layer;
    }
    throw UnknownCryptoIdException('suite $this has no layer in its high byte');
  }

  @override
  bool operator ==(Object other) => other is SuiteId && other._value == _value;

  @override
  int get hashCode => _value;

  @override
  String toString() => _hex(_value);
}

int _readU16(List<int> bytes, int offset) {
  if (offset < 0 || offset + 2 > bytes.length) {
    throw FormatException(
      'need 2 bytes at offset $offset, have ${bytes.length}',
    );
  }
  return ((bytes[offset] & 0xff) << 8) | (bytes[offset + 1] & 0xff);
}

int _checkU16(int value) {
  if (value < 0 || value > 0xFFFF) {
    throw UnknownCryptoIdException('$value is no u16 id');
  }
  return value;
}

Uint8List _u16(int value) =>
    Uint8List.fromList([(value >> 8) & 0xff, value & 0xff]);

String _hex(int value) => '0x${value.toRadixString(16).padLeft(4, '0')}';
