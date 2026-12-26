import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' as c;

/// A point in extended coordinates: `x = X/Z`, `y = Y/Z`, `T = XY/Z`.
typedef _Point = ({BigInt x, BigInt y, BigInt z, BigInt t});

/// The Ed25519 signature check, by the same rule as the node (redpandaj, on
/// BouncyCastle 1.85). `test/crypto_core/vectors/bc/ed25519-verify-bc.json`
/// holds BouncyCastle's verdicts.
///
/// A signature `R ‖ S` over `M` under the key `A` is accepted if and only if
/// - `A`: its y is none of [refusedKeyY] and below [p], and it decodes to a
///   point of the curve;
/// - `R`: its y is below [p], and it decodes to a point of the curve;
/// - neither encodes `x = 0` with the sign bit set;
/// - `S < L`;
/// - `[8]([S]B − R − [k]A)` is the neutral element, with
///   `k = SHA-512(R ‖ A ‖ M) mod L`.
///
/// **Not constant time.** It works on public data only and must never be given
/// a secret. Signing and key generation do not go through here.
abstract final class Ed25519Verification {
  /// The field prime `2^255 − 19`.
  static final BigInt p = (BigInt.one << 255) - BigInt.from(19);

  /// The order of the base point.
  static final BigInt l =
      (BigInt.one << 252) +
      BigInt.parse('27742317777372353535851937790883648493');

  /// The curve constant `−121665/121666`.
  static final BigInt d = BigInt.parse(
    '37095705934669439343138083508754565189542113879843219016388785533085940283555',
  );

  /// A square root of −1.
  static final BigInt sqrtMinusOne = BigInt.parse(
    '19681161376707505956807079304988542015446066515923890162744021073123829784752',
  );

  static final BigInt baseX = BigInt.parse(
    '15112221349535400772501151409588531511454012693041857206046113283949847762202',
  );

  static final BigInt baseY = BigInt.parse(
    '46316835694926478169428394003475163141307993866256225615783033603165251855960',
  );

  /// The y coordinates a public key must not have: those of the points whose
  /// order divides 8.
  static final Set<BigInt> refusedKeyY = {
    BigInt.zero,
    BigInt.one,
    p - BigInt.one,
    BigInt.parse(
      '05fc536d880238b13933c6d305acdfd5f098eff289f4c345b027b2c28f95e826',
      radix: 16,
    ),
    BigInt.parse(
      '7a03ac9277fdc74ec6cc392cfa53202a0f67100d760b3cba4fd84d3d706a17c7',
      radix: 16,
    ),
  };

  static final BigInt _twoD = (d + d) % p;
  static final BigInt _yMask = (BigInt.one << 255) - BigInt.one;
  static final BigInt _rootExponent = (p - BigInt.from(5)) >> 3;
  static final _Point _base = (
    x: baseX,
    y: baseY,
    z: BigInt.one,
    t: baseX * baseY % p,
  );
  static final _Point _neutral = (
    x: BigInt.zero,
    y: BigInt.one,
    z: BigInt.one,
    t: BigInt.zero,
  );

  /// Whether the 32 bytes of [publicKey] pass the rules for `A` above.
  static bool isValidPublicKey(Uint8List publicKey) =>
      !refusedKeyY.contains(_littleEndian(publicKey) & _yMask) &&
      _decode(publicKey) != null;

  /// [publicKey] is 32 bytes and [signature] 64 bytes; the caller checks that
  /// and must not change any argument before the future completes.
  static Future<bool> verify(
    Uint8List publicKey,
    Uint8List message,
    Uint8List signature,
  ) async {
    final encodedR = Uint8List.sublistView(signature, 0, 32);
    final s = _littleEndian(Uint8List.sublistView(signature, 32));
    if (s >= l) return false;
    if (refusedKeyY.contains(_littleEndian(publicKey) & _yMask)) return false;
    final a = _decode(publicKey);
    final r = _decode(encodedR);
    if (a == null || r == null) return false;

    final hashed = BytesBuilder(copy: false)
      ..add(encodedR)
      ..add(publicKey)
      ..add(message);
    final hash = await c.Sha512().hash(hashed.takeBytes());
    final k = _littleEndian(hash.bytes) % l;

    // [S]B + [k](−A) − R, times the cofactor 8.
    var q = _add(_multiplyTwo(s, _base, k, _negate(a)), _negate(r));
    q = _double(_double(_double(q)));
    return q.x == BigInt.zero && q.y == q.z;
  }

  static BigInt _littleEndian(List<int> bytes) {
    var value = BigInt.zero;
    for (var i = bytes.length - 1; i >= 0; i--) {
      value = (value << 8) | BigInt.from(bytes[i]);
    }
    return value;
  }

  /// RFC 8032 section 5.1.3; `null` if [encoded] is not a point.
  static _Point? _decode(Uint8List encoded) {
    final value = _littleEndian(encoded);
    final y = value & _yMask;
    if (y >= p) return null;
    final sign = encoded[31] >> 7;

    // x² = u/v; one exponentiation gives the candidate root.
    final yy = y * y % p;
    final u = (yy - BigInt.one) % p;
    final v = (d * yy + BigInt.one) % p;
    final v3 = v * v % p * v % p;
    final uv3 = u * v3 % p;
    var x = uv3 * (uv3 * v3 % p * v % p).modPow(_rootExponent, p) % p;
    final vxx = v * x % p * x % p;
    if (vxx != u) {
      if (vxx != (p - u) % p) return null;
      x = x * sqrtMinusOne % p;
    }
    if (x == BigInt.zero && sign == 1) return null;
    if (x.isOdd != (sign == 1)) x = (p - x) % p;
    return (x: x, y: y, z: BigInt.one, t: x * y % p);
  }

  static _Point _negate(_Point q) =>
      (x: (p - q.x) % p, y: q.y, z: q.z, t: (p - q.t) % p);

  /// The unified addition (add-2008-hwcd-3), valid for every pair of points.
  static _Point _add(_Point q, _Point r) {
    final a = (q.y - q.x) * (r.y - r.x) % p;
    final b = (q.y + q.x) * (r.y + r.x) % p;
    final c = q.t * _twoD % p * r.t % p;
    final z = q.z * r.z % p;
    final e = b - a;
    final f = z + z - c;
    final g = z + z + c;
    final h = b + a;
    return (x: e * f % p, y: g * h % p, z: f * g % p, t: e * h % p);
  }

  /// dbl-2008-hwcd for `a = −1`.
  static _Point _double(_Point q) {
    final a = q.x * q.x % p;
    final b = q.y * q.y % p;
    final zz = q.z * q.z % p;
    final e = (q.x + q.y) * (q.x + q.y) % p - a - b;
    final g = b - a;
    final f = g - zz - zz;
    final h = -a - b;
    return (x: e * f % p, y: g * h % p, z: f * g % p, t: e * h % p);
  }

  /// `[m]q + [n]r` with one common chain of doublings (Straus).
  static _Point _multiplyTwo(BigInt m, _Point q, BigInt n, _Point r) {
    final both = _add(q, r);
    var sum = _neutral;
    final bits = m.bitLength > n.bitLength ? m.bitLength : n.bitLength;
    for (var i = bits - 1; i >= 0; i--) {
      sum = _double(sum);
      final fromM = (m >> i).isOdd;
      final fromN = (n >> i).isOdd;
      if (fromM && fromN) {
        sum = _add(sum, both);
      } else if (fromM) {
        sum = _add(sum, q);
      } else if (fromN) {
        sum = _add(sum, r);
      }
    }
    return sum;
  }
}
