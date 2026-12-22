/// Encodings the ML-KEM and hybrid adapters must reject.
library;

import 'dart:typed_data';

import '../port_contracts.dart' show Degenerate;
import 'hex.dart';

const String _ffx30 =
    'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff';

/// X25519 u-coordinates that give an all-zero shared secret for every
/// clamped scalar: the points of small order in the encodings a peer can
/// send (non-canonical u >= p and bit 255 included).
const Map<String, String> smallOrderPoints = {
  'u=0': '0000000000000000000000000000000000000000000000000000000000000000',
  'order 8': 'e0eb7a7c3b41b8ae1656e3faf19fc46ada098deb9c32b1fd866205165f49b800',
  'order 8, second':
      '5f9c95bca3508c24b1d0b1559c83ef5b04445cc4581c8e86d8224eddd09f1157',
  'u=1': '0100000000000000000000000000000000000000000000000000000000000000',
  'u=p-1': 'ec${_ffx30}7f',
  'u=p': 'ed${_ffx30}7f',
  'u=p+1': 'ee${_ffx30}7f',
  'u=0, bit 255':
      '0000000000000000000000000000000000000000000000000000000000000080',
};

/// Each of [smallOrderPoints] in the last 32 bytes, the X25519 part of a
/// hybrid public key or ciphertext.
Map<String, Degenerate> smallOrderTails(String part) => {
  for (final MapEntry(key: name, value: point) in smallOrderPoints.entries)
    '$part $name': (valid) =>
        Uint8List.fromList(valid)..setAll(valid.length - 32, unhex(point)),
};

/// Sets 12-bit coefficient [index] (0..1023) of an ML-KEM-1024 encapsulation
/// key to [value] (`ByteEncode_12`).
Uint8List withCoefficient(List<int> ek, int index, int value) {
  final out = Uint8List.fromList(ek);
  final at = 3 * (index ~/ 2);
  if (index.isEven) {
    out[at] = value & 0xff;
    out[at + 1] = (out[at + 1] & 0xf0) | (value >> 8);
  } else {
    out[at + 1] = (out[at + 1] & 0x0f) | ((value & 0x0f) << 4);
    out[at + 2] = value >> 4;
  }
  return out;
}

/// Encapsulation keys that fail the FIPS 203 §7.2 modulus check: q = 3329 or
/// more in the first, the second, a middle and the last coefficient.
final Map<String, Degenerate> modulusViolations = {
  for (final index in [0, 1, 511, 1023])
    for (final value in [3329, 4095])
      'coefficient $index = $value': (valid) =>
          withCoefficient(valid, index, value),
};
