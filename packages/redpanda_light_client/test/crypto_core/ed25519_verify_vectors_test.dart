/// The Ed25519 signature check of the adapter against the verdicts of
/// BouncyCastle 1.85, the provider of the node, over `vectors/bc` and the
/// complete Wycheproof file (see the `README.md` files there).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/provider/ed25519_adapter.dart';
import 'package:redpanda_light_client/src/crypto/provider/ed25519_verification.dart';
import 'package:redpanda_light_client/src/crypto/provider/secure_random_source.dart';
import 'package:test/test.dart';

import 'support/hex.dart';

typedef _Json = Map<String, dynamic>;

const _bcFile = 'test/crypto_core/vectors/bc/ed25519-verify-bc.json';
const _wycheproofFile = 'test/crypto_core/vectors/wycheproof/ed25519_test.json';

/// Accepted and refused cases per kind in [_bcFile].
const Map<String, (int, int)> _counts = {
  'A not on the curve': (0, 60),
  'R not on the curve': (0, 60),
  'R plus torsion, S of the original R': (0, 168),
  'R with the same x, other y': (0, 60),
  'S = 0': (0, 12),
  'S = L': (0, 12),
  'S = L-1': (0, 12),
  'S not reduced': (0, 192),
  'altered A': (0, 280),
  'altered R': (0, 280),
  'altered S': (0, 280),
  'altered message': (0, 298),
  'high bits of S set': (0, 24),
  'honest': (619, 0),
  'mixed-order A': (168, 56),
  'mixed-order A and R': (147, 49),
  'mixed-order A, equation holds without cofactor': (84, 0),
  'mixed-order R': (168, 56),
  'negated R (same y, other x)': (0, 60),
  'non-canonical A': (0, 100),
  'non-canonical R': (0, 100),
  'random bytes': (0, 360),
  'small-order A': (0, 128),
  'small-order R': (144, 48),
  'x = 0 with sign bit, A': (0, 30),
  'x = 0 with sign bit, R': (0, 30),
};

_Json _read(String path, String pin) {
  final bytes = File(path).readAsBytesSync();
  expect(sha256.convert(bytes).toString(), pin, reason: path);
  return jsonDecode(utf8.decode(bytes)) as _Json;
}

final _adapter = Ed25519Adapter(SecureRandomSource());

Future<bool> _verify(List<int> key, List<int> message, List<int> signature) =>
    _adapter.verify(
      PublicKey(Ed25519Adapter.algId, Uint8List.fromList(key)),
      message,
      signature,
    );

void main() {
  test('every case has the verdict of BouncyCastle', () async {
    final file = _read(
      _bcFile,
      'c0feb57aadc783e96af54087c6a811d77b93b524d8276c6a6fbb4088a6f17f7a',
    );
    final counts = <String, (int, int)>{};
    final differing = <String>[];
    var index = 0;
    for (final c in (file['cases'] as List).cast<_Json>()) {
      final kind = c['kind'] as String;
      final valid = c['valid'] as bool;
      final (yes, no) = counts[kind] ?? (0, 0);
      counts[kind] = valid ? (yes + 1, no) : (yes, no + 1);
      final verdict = await _verify(
        unhex(c['pk'] as String),
        unhex(c['msg'] as String),
        unhex(c['sig'] as String),
      );
      if (verdict != valid) differing.add('$index $kind');
      index++;
    }
    expect(differing, isEmpty);
    expect(counts, _counts);
  });

  test('every Wycheproof case has the expected result, which is also that of '
      'BouncyCastle', () async {
    final file = _read(
      _wycheproofFile,
      '70471c053c711731f2195ef4875b60ea7f5d6793939d99058ac12da810cb8e00',
    );
    var run = 0;
    final differing = <int>[];
    for (final group in (file['testGroups'] as List).cast<_Json>()) {
      final key = unhex((group['publicKey'] as _Json)['pk'] as String);
      for (final t in (group['tests'] as List).cast<_Json>()) {
        final verdict = await _verify(
          key,
          unhex(t['msg'] as String),
          unhex(t['sig'] as String),
        );
        if (verdict != (t['result'] == 'valid')) {
          differing.add(t['tcId'] as int);
        }
        run++;
      }
    }
    expect(differing, isEmpty);
    expect(run, file['numberOfTests']);
  });

  test('the constants of the curve', () {
    final p = BigInt.two.pow(255) - BigInt.from(19);
    final l =
        BigInt.two.pow(252) +
        BigInt.parse('27742317777372353535851937790883648493');
    final d = Ed25519Verification.d;
    expect(Ed25519Verification.p, p);
    expect(Ed25519Verification.l, l);
    expect((d * BigInt.from(121666) + BigInt.from(121665)) % p, BigInt.zero);
    expect(
      Ed25519Verification.sqrtMinusOne,
      BigInt.two.modPow((p - BigInt.one) >> 2, p),
    );
    final x = Ed25519Verification.baseX;
    final y = Ed25519Verification.baseY;
    expect(y * BigInt.from(5) % p, BigInt.from(4));
    expect(x.isEven, isTrue);
    expect((y * y - x * x - BigInt.one - d * x * x * y * y) % p, BigInt.zero);

    // Affine addition, on its own.
    (BigInt, BigInt) add((BigInt, BigInt) a, (BigInt, BigInt) b) {
      final t = d * a.$1 * b.$1 % p * a.$2 % p * b.$2 % p;
      return (
        (a.$1 * b.$2 + a.$2 * b.$1) * (BigInt.one + t).modInverse(p) % p,
        (a.$2 * b.$2 + a.$1 * b.$1) * (BigInt.one - t).modInverse(p) % p,
      );
    }

    (BigInt, BigInt) multiply(BigInt n, (BigInt, BigInt) point) {
      var sum = (BigInt.zero, BigInt.one);
      for (var i = n.bitLength - 1; i >= 0; i--) {
        sum = add(sum, sum);
        if ((n >> i).isOdd) sum = add(sum, point);
      }
      return sum;
    }

    final neutral = (BigInt.zero, BigInt.one);
    expect(multiply(l, (x, y)), neutral);

    // The refused y are those of the eight points whose order divides 8:
    // the multiples of one of order 8, found as [L] of some point.
    var candidate = BigInt.two;
    late (BigInt, BigInt) generator;
    while (true) {
      final yy = candidate * candidate % p;
      final xx = (yy - BigInt.one) * (d * yy + BigInt.one).modInverse(p) % p;
      var root = xx.modPow((p + BigInt.from(3)) >> 3, p);
      if (root * root % p != xx) {
        root = root * Ed25519Verification.sqrtMinusOne % p;
      }
      if (root * root % p == xx) {
        generator = multiply(l, (root, candidate));
        if (multiply(BigInt.from(4), generator) != neutral) break;
      }
      candidate += BigInt.one;
    }
    expect(multiply(BigInt.from(8), generator), neutral);
    expect({
      for (var i = 0; i < 8; i++) multiply(BigInt.from(i), generator).$2,
    }, Ed25519Verification.refusedKeyY);
  });

  test('wrong lengths and a key of another algorithm give false', () async {
    final pair = await _adapter.generateKeyPair();
    final message = utf8.encode('message');
    final signature = await _adapter.sign(pair.privateKey, message);
    final key = pair.publicKey.bytes;
    expect(await _verify(key, message, signature), isTrue);
    for (final length in [0, 31, 33, 64]) {
      final other = Uint8List(length)
        ..setAll(0, key.take(length < 32 ? length : 32));
      expect(await _verify(other, message, signature), isFalse);
    }
    for (final length in [0, 32, 63, 65, 128]) {
      final other = Uint8List(length)
        ..setAll(0, signature.take(length < 64 ? length : 64));
      expect(await _verify(key, message, other), isFalse);
    }
    expect(
      await _adapter.verify(
        PublicKey(const AlgId(0xFFFE), key),
        message,
        signature,
      ),
      isFalse,
    );
  });

  test('a list element counts with its low eight bits', () async {
    final pair = await _adapter.generateKeyPair();
    final signature = await _adapter.sign(pair.privateKey, [0x72]);
    expect(await _adapter.verify(pair.publicKey, [0x172], signature), isTrue);
  });

  test('fresh signatures are accepted, with a bit flipped refused', () async {
    final random = SecureRandomSource();
    for (var i = 0; i < 300; i++) {
      final pair = await _adapter.generateKeyPair();
      final message = random.bytes(1 + i % 200);
      final signature = await _adapter.sign(pair.privateKey, message);
      final key = pair.publicKey.bytes;
      expect(await _verify(key, message, signature), isTrue);
      expect(
        await _verify(key, flipBit(message, i % message.length), signature),
        isFalse,
      );
      expect(await _verify(key, message, flipBit(signature, i % 64)), isFalse);
    }
  });

  test('the arguments are read before verify returns', () async {
    final pair = await _adapter.generateKeyPair();
    final message = Uint8List.fromList(utf8.encode('message'));
    final signature = await _adapter.sign(pair.privateKey, message);
    final key = Uint8List.fromList(pair.publicKey.bytes);
    final verdict = _adapter.verify(
      PublicKey(Ed25519Adapter.algId, key),
      message,
      signature,
    );
    key.fillRange(0, key.length, 0);
    message.fillRange(0, message.length, 0);
    signature.fillRange(0, signature.length, 0);
    expect(await verdict, isTrue);
  });
}
