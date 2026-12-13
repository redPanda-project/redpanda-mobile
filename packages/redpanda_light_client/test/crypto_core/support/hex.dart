import 'dart:typed_data';

/// Decodes a hex string (no separators) into bytes.
Uint8List unhex(String hex) {
  if (hex.length.isOdd) throw FormatException('odd hex length', hex);
  final out = Uint8List(hex.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(hex.substring(2 * i, 2 * i + 2), radix: 16);
  }
  return out;
}

/// Encodes bytes as lower-case hex.
String hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

/// A copy of [bytes] with bit 0 of the byte at [index] flipped.
Uint8List flipBit(List<int> bytes, int index) {
  final out = Uint8List.fromList(bytes);
  out[index] ^= 0x01;
  return out;
}
