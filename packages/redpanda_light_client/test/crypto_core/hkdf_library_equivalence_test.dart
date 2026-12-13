/// Differential test of the HKDF adapter against the library's one-shot
/// HKDF: `expand(extract(salt, ikm), info, n)` must equal
/// `Hkdf(hmac: Hmac.sha256(), outputLength: n).deriveKey(secretKey: ikm,
/// nonce: salt, info: info)` — the one-shot call the protocol code made
/// before the ports existed (the bytes on the wire and in stored state were
/// derived with it).
///
/// The adapter implements extract and expand separately over HMAC (RFC
/// 5869), so that the PRK is available; this test pins that the split is
/// byte-identical to the library call it replaces. Tests may import crypto
/// packages as an independent reference.
library;

import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' as c;
import 'package:crypto/crypto.dart' as pc;
import 'package:redpanda_light_client/src/crypto/provider/hkdf_sha256_adapter.dart';
import 'package:redpanda_light_client/src/crypto/provider/sha256_digest_adapter.dart';
import 'package:test/test.dart';

Uint8List _bytes(Random random, int length) =>
    Uint8List.fromList(List<int>.generate(length, (_) => random.nextInt(256)));

Future<List<int>> _libraryHkdf(
  List<int> ikm,
  List<int> salt,
  List<int> info,
  int length,
) async {
  final hkdf = c.Hkdf(hmac: c.Hmac.sha256(), outputLength: length);
  final key = await hkdf.deriveKey(
    secretKey: c.SecretKey(ikm),
    nonce: salt,
    info: info,
  );
  return key.extractBytes();
}

void main() {
  final kdf = HkdfSha256Adapter();

  test('expand(extract(salt, ikm), info, n) == Hkdf.deriveKey of the '
      'library', () async {
    final random = Random(5869);
    var count = 0;
    // Salt and IKM lengths around the HMAC block size (64) and the hash
    // length (32); an HMAC key longer than a block is hashed first.
    for (final saltLength in [0, 1, 13, 31, 32, 33, 63, 64, 65, 128, 200]) {
      for (final ikmLength in [0, 1, 22, 32, 63, 64, 65, 80, 200]) {
        for (final infoLength in [0, 1, 10, 32, 64, 80, 300]) {
          for (final length in [1, 16, 32, 33, 64, 255 * 32]) {
            if (length == 255 * 32 &&
                (saltLength + ikmLength + infoLength) % 5 != 0) {
              continue;
            }
            final salt = _bytes(random, saltLength);
            final ikm = _bytes(random, ikmLength);
            final info = _bytes(random, infoLength);
            final prk = await kdf.extract(salt, ikm);
            expect(
              await kdf.expand(prk, info, length),
              await _libraryHkdf(ikm, salt, info, length),
              reason:
                  'salt $saltLength B, ikm $ikmLength B, info $infoLength B, '
                  'n $length',
            );
            count++;
          }
        }
      }
    }
    expect(count, greaterThan(3000));
  });

  test('empty salt and empty info, every required length', () async {
    final ikm = _bytes(Random(1), 32);
    for (final length in [1, 16, 32, 33, 64, 255 * 32]) {
      final prk = await kdf.extract(const [], ikm);
      expect(
        await kdf.expand(prk, const [], length),
        await _libraryHkdf(ikm, const [], const [], length),
        reason: 'n $length',
      );
    }
  });

  test('extract == HMAC-SHA-256(salt, ikm) of package:crypto', () async {
    final random = Random(2);
    for (final saltLength in [0, 1, 32, 64, 65, 200]) {
      final salt = _bytes(random, saltLength);
      final ikm = _bytes(random, 40);
      expect(
        await kdf.extract(salt, ikm),
        pc.Hmac(pc.sha256, salt).convert(ikm).bytes,
        reason: 'salt $saltLength B',
      );
    }
  });

  test('Kdf.hash and the Digest equal SHA-256 of both libraries', () async {
    const digest = Sha256DigestAdapter();
    final random = Random(3);
    for (final length in [0, 1, 55, 56, 64, 119, 120, 1000]) {
      final data = _bytes(random, length);
      final viaCrypto = pc.sha256.convert(data).bytes;
      final viaCryptography = (await c.Sha256().hash(data)).bytes;
      expect(viaCrypto, viaCryptography);
      expect(digest.hash(data), viaCrypto, reason: '$length B');
      expect(await kdf.hash(data), viaCrypto, reason: '$length B');
    }
  });
}
