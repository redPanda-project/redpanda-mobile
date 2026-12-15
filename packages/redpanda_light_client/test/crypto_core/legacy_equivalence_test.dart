/// Differential tests "adapter == CryptoUtils": every operation of the new
/// ports returns the same bytes, and fails the same way, as the static
/// `CryptoUtils` member it replaces.
///
/// TEMPORARY: this file exists only while `CryptoUtils` does. The step that
/// deletes `crypto_utils.dart` (MS-CA p1-06) deletes this file with it; the
/// HKDF differential against `package:cryptography` then stays in
/// `hkdf_library_equivalence_test.dart`.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/crypto_utils.dart';
import 'package:redpanda_light_client/src/crypto/provider/aes256_gcm_adapter.dart';
import 'package:redpanda_light_client/src/crypto/provider/ed25519_adapter.dart';
import 'package:redpanda_light_client/src/crypto/provider/hkdf_sha256_adapter.dart';
import 'package:redpanda_light_client/src/crypto/provider/sha256_digest_adapter.dart';
import 'package:redpanda_light_client/src/crypto/provider/x25519_raw_adapter.dart';
import 'package:test/test.dart';

import 'support/hex.dart';
import 'support/test_random_sources.dart';

Uint8List _bytes(Random random, int length) =>
    Uint8List.fromList(List<int>.generate(length, (_) => random.nextInt(256)));

void main() {
  group('lengths', () {
    test('the ports declare the CryptoUtils length constants', () {
      final dh = X25519RawAdapter(SeededRandomSource(0));
      final ed = Ed25519Adapter(SeededRandomSource(0));
      final aead = Aes256GcmAdapter();
      expect(dh.publicKeyLength, CryptoUtils.keyLength);
      expect(dh.privateKeyLength, CryptoUtils.keyLength);
      expect(dh.sharedSecretLength, CryptoUtils.keyLength);
      expect(ed.publicKeyLength, CryptoUtils.keyLength);
      expect(ed.privateKeyLength, CryptoUtils.keyLength);
      expect(ed.signatureLength, CryptoUtils.signatureLength);
      expect(aead.keyLength, CryptoUtils.aesKeyLength);
      expect(aead.nonceLength, CryptoUtils.gcmNonceLength);
      expect(aead.tagLength, CryptoUtils.gcmTagLength);
      expect(HkdfSha256Adapter().hashLength, 32);
      expect(const Sha256DigestAdapter().length, 32);
    });
  });

  group('X25519: adapter == CryptoUtils', () {
    final dh = X25519RawAdapter(SeededRandomSource(0));

    test('deriveKeyPair(seed, "") == encryptionKeypairFromSeed', () async {
      final random = Random(11);
      for (var i = 0; i < 20; i++) {
        final seed = _bytes(random, 32);
        final legacy = await CryptoUtils.encryptionKeypairFromSeed(seed);
        final pair = await dh.deriveKeyPair(seed, '');
        expect(pair.privateKey.bytes, legacy.privateKey);
        expect(pair.publicKey.bytes, legacy.publicKey);
      }
    });

    test('agree == x25519, including low-order and non-canonical peer '
        'keys', () async {
      final random = Random(12);
      final peers = [
        for (var i = 0; i < 20; i++) _bytes(random, 32),
        Uint8List(32), // all zero: both return the all-zero secret
        Uint8List(32)..[0] = 1,
        Uint8List.fromList(List.filled(32, 0xff)),
      ];
      for (final peer in peers) {
        final privateKey = _bytes(random, 32);
        expect(
          await dh.agree(
            dh.privateKeyFromBytes(privateKey),
            dh.publicKeyFromBytes(peer),
          ),
          await CryptoUtils.x25519(privateKey, peer),
          reason: hex(peer),
        );
      }
    });

    test('generateKeyPair == generateEncryptionKeypair for the same random '
        'draw (one draw of 32 bytes, used as the private key)', () async {
      final random = RecordingRandomSource(SeededRandomSource(13));
      final pair = await X25519RawAdapter(random).generateKeyPair();
      expect(random.draws.map((d) => d.length), [32]);
      final legacy = await CryptoUtils.encryptionKeypairFromSeed(
        random.draws.single,
      );
      expect(pair.privateKey.bytes, legacy.privateKey);
      expect(pair.publicKey.bytes, legacy.publicKey);
    });

    test('wrong lengths: ArgumentError on both paths', () async {
      final key = _bytes(Random(14), 32);
      for (final length in [0, 16, 31, 33, 64]) {
        final wrong = Uint8List(length);
        await expectLater(
          CryptoUtils.encryptionKeypairFromSeed(wrong),
          throwsArgumentError,
        );
        await expectLater(dh.deriveKeyPair(wrong, ''), throwsArgumentError);
        await expectLater(CryptoUtils.x25519(wrong, key), throwsArgumentError);
        expect(() => dh.privateKeyFromBytes(wrong), throwsArgumentError);
        await expectLater(CryptoUtils.x25519(key, wrong), throwsArgumentError);
        expect(() => dh.publicKeyFromBytes(wrong), throwsArgumentError);
      }
    });
  });

  group('Ed25519: adapter == CryptoUtils', () {
    final ed = Ed25519Adapter(SeededRandomSource(0));

    test('deriveKeyPair(seed, "") == signingKeypairFromSeed', () async {
      final random = Random(21);
      for (var i = 0; i < 20; i++) {
        final seed = _bytes(random, 32);
        final legacy = await CryptoUtils.signingKeypairFromSeed(seed);
        final pair = await ed.deriveKeyPair(seed, '');
        expect(pair.privateKey.bytes, legacy.privateSeed);
        expect(pair.publicKey.bytes, legacy.publicKey);
      }
    });

    test('sign == sign; each side verifies the other\'s signature', () async {
      final random = Random(22);
      for (final length in [0, 1, 32, 100, 2048]) {
        final seed = _bytes(random, 32);
        final message = _bytes(random, length);
        final pair = await ed.deriveKeyPair(seed, '');
        final signature = await ed.sign(ed.privateKeyFromBytes(seed), message);
        expect(signature, await CryptoUtils.sign(seed, message));
        expect(
          await CryptoUtils.verify(pair.publicKey.bytes, message, signature),
          isTrue,
        );
        expect(
          await ed.verify(
            ed.publicKeyFromBytes(pair.publicKey.bytes),
            message,
            await CryptoUtils.sign(seed, message),
          ),
          isTrue,
        );
      }
    });

    test('verify == verify for valid, tampered and malformed input', () async {
      final random = Random(23);
      final seed = _bytes(random, 32);
      final message = _bytes(random, 64);
      final pair = await ed.deriveKeyPair(seed, '');
      final publicKey = pair.publicKey.bytes;
      final signature = await ed.sign(pair.privateKey, message);
      final other = await ed.deriveKeyPair(_bytes(random, 32), '');

      final cases = <String, (List<int>, List<int>, List<int>)>{
        'valid': (publicKey, message, signature),
        'other key': (other.publicKey.bytes, message, signature),
        'message bit': (publicKey, flipBit(message, 5), signature),
        'message truncated': (publicKey, message.sublist(1), signature),
        'signature R bit': (publicKey, message, flipBit(signature, 0)),
        'signature S bit': (publicKey, message, flipBit(signature, 40)),
        'signature high bit': (publicKey, message, flipBit(signature, 63)),
        'signature all zero': (publicKey, message, Uint8List(64)),
        'signature all 0xff': (publicKey, message, List.filled(64, 0xff)),
        'signature empty': (publicKey, message, const <int>[]),
        'signature 63 bytes': (publicKey, message, signature.sublist(1)),
        'signature 65 bytes': (publicKey, message, [...signature, 0]),
        'key empty': (const <int>[], message, signature),
        'key 31 bytes': (publicKey.sublist(1), message, signature),
        'key 33 bytes': ([...publicKey, 0], message, signature),
        'key all zero': (Uint8List(32), message, signature),
        'key all 0xff': (List.filled(32, 0xff), message, signature),
        'key bit': (flipBit(publicKey, 3), message, signature),
      };
      var accepted = 0;
      for (final MapEntry(key: name, value: (key, msg, sig)) in cases.entries) {
        final legacy = await CryptoUtils.verify(key, msg, sig);
        final result = await ed.verify(ed.publicKeyFromBytes(key), msg, sig);
        expect(result, legacy, reason: name);
        if (result) accepted++;
      }
      expect(accepted, 1, reason: 'only the valid case verifies');
    });

    test('generateKeyPair == generateSigningKeypair for the same random draw '
        '(one draw of 32 bytes, used as the seed)', () async {
      final random = RecordingRandomSource(SeededRandomSource(24));
      final pair = await Ed25519Adapter(random).generateKeyPair();
      expect(random.draws.map((d) => d.length), [32]);
      final legacy = await CryptoUtils.signingKeypairFromSeed(
        random.draws.single,
      );
      expect(pair.privateKey.bytes, legacy.privateSeed);
      expect(pair.publicKey.bytes, legacy.publicKey);
    });

    test('wrong seed length: ArgumentError on both paths', () async {
      for (final length in [0, 16, 31, 33, 64]) {
        final wrong = Uint8List(length);
        await expectLater(
          CryptoUtils.signingKeypairFromSeed(wrong),
          throwsArgumentError,
        );
        await expectLater(ed.deriveKeyPair(wrong, ''), throwsArgumentError);
        await expectLater(CryptoUtils.sign(wrong, [1]), throwsArgumentError);
        expect(() => ed.privateKeyFromBytes(wrong), throwsArgumentError);
      }
    });
  });

  group('AES-256-GCM: adapter == CryptoUtils', () {
    final aead = Aes256GcmAdapter();
    final throwsLegacyAuth = throwsA(isA<GcmAuthenticationException>());
    final throwsAuth = throwsA(isA<AeadAuthenticationException>());

    test('seal == aesGcmEncrypt; each side opens the other\'s '
        'output', () async {
      final random = Random(31);
      for (final length in [0, 1, 15, 16, 17, 100, 2048]) {
        for (final aadLength in [0, 1, 20, 64]) {
          final key = _bytes(random, 32);
          final nonce = _bytes(random, 12);
          final plaintext = _bytes(random, length);
          final aad = _bytes(random, aadLength);
          final sealed = await aead.seal(key, nonce, plaintext, aad);
          final legacy = await CryptoUtils.aesGcmEncrypt(
            key,
            nonce,
            plaintext,
            aad,
          );
          expect(sealed, legacy, reason: '$length B, AAD $aadLength B');
          expect(await aead.open(key, nonce, legacy, aad), plaintext);
          expect(
            await CryptoUtils.aesGcmDecrypt(key, nonce, sealed, aad),
            plaintext,
          );
        }
      }
    });

    // Review finding 2-3: until `CryptoUtils` is dissolved, the old
    // exception is a subtype of the new one, so that a catcher that already
    // says `on AeadAuthenticationException` also catches what unmigrated
    // code still throws. This test goes away with the class.
    test('GcmAuthenticationException is caught by `on '
        'AeadAuthenticationException`; its toString is unchanged', () async {
      Object? caught;
      try {
        await CryptoUtils.aesGcmDecrypt(
          Uint8List(32),
          Uint8List(12),
          Uint8List(16),
          const [],
        );
      } on AeadAuthenticationException catch (e) {
        caught = e;
      }
      expect(caught, isA<GcmAuthenticationException>());
      expect(
        caught.toString(),
        'GcmAuthenticationException: GCM authentication failed',
      );
      expect(
        (caught! as GcmAuthenticationException).message,
        'GCM authentication failed',
      );
      expect(caught, isA<Exception>());

      Object? tooShort;
      try {
        await CryptoUtils.aesGcmDecrypt(
          Uint8List(32),
          Uint8List(12),
          Uint8List(3),
          const [],
        );
      } on AeadAuthenticationException catch (e) {
        tooShort = e;
      }
      expect(
        tooShort.toString(),
        'GcmAuthenticationException: ciphertext too short for GCM tag: '
        '3 bytes',
      );
      // The new type thrown by the adapter is not the old one.
      await expectLater(
        aead.open(Uint8List(32), Uint8List(12), Uint8List(16), const []),
        throwsA(
          isA<AeadAuthenticationException>().having(
            (e) => e is GcmAuthenticationException,
            'is the legacy subtype',
            isFalse,
          ),
        ),
      );
    });

    // Review finding 6-3: the order of the checks, on both sides. A wrong
    // key length AND an input shorter than the tag is an authentication
    // failure (the input length is checked first), not an ArgumentError.
    test('a 31-byte key with a 3-byte input: both sides throw the '
        'authentication exception with the same message', () async {
      Object? legacyError;
      try {
        await CryptoUtils.aesGcmDecrypt(
          Uint8List(31),
          Uint8List(12),
          Uint8List(3),
          const [1],
        );
      } catch (e) {
        legacyError = e;
      }
      Object? error;
      try {
        await aead.open(Uint8List(31), Uint8List(12), Uint8List(3), const [1]);
      } catch (e) {
        error = e;
      }
      expect(legacyError, isA<GcmAuthenticationException>());
      expect(error, isA<AeadAuthenticationException>());
      expect(
        (error! as AeadAuthenticationException).message,
        'ciphertext too short for GCM tag: 3 bytes',
      );
      expect(
        (legacyError! as GcmAuthenticationException).message,
        'ciphertext too short for GCM tag: 3 bytes',
      );
      // With a full tag the key length is what fails, on both sides.
      await expectLater(
        CryptoUtils.aesGcmDecrypt(
          Uint8List(31),
          Uint8List(12),
          Uint8List(16),
          const [1],
        ),
        throwsArgumentError,
      );
      await expectLater(
        aead.open(Uint8List(31), Uint8List(12), Uint8List(16), const [1]),
        throwsArgumentError,
      );
    });

    test('open fails where aesGcmDecrypt fails, with the same '
        'message', () async {
      final random = Random(32);
      final key = _bytes(random, 32);
      final nonce = _bytes(random, 12);
      final plaintext = _bytes(random, 50);
      final aad = _bytes(random, 10);
      final sealed = await aead.seal(key, nonce, plaintext, aad);

      final cases = <String, (List<int>, List<int>, List<int>, List<int>)>{
        'ciphertext bit': (key, nonce, flipBit(sealed, 0), aad),
        'tag bit': (key, nonce, flipBit(sealed, sealed.length - 1), aad),
        'key bit': (flipBit(key, 0), nonce, sealed, aad),
        'nonce bit': (key, flipBit(nonce, 0), sealed, aad),
        'AAD bit': (key, nonce, sealed, flipBit(aad, 0)),
        'AAD missing': (key, nonce, sealed, const <int>[]),
        'truncated': (key, nonce, sealed.sublist(0, sealed.length - 1), aad),
        'empty': (key, nonce, const <int>[], aad),
        '15 bytes': (key, nonce, Uint8List(15), aad),
        'nonce empty': (key, const <int>[], sealed, aad),
        'nonce 16 bytes': (key, Uint8List(16), sealed, aad),
      };
      for (final MapEntry(key: name, value: (k, n, ct, ad)) in cases.entries) {
        Object? legacyError;
        try {
          await CryptoUtils.aesGcmDecrypt(k, n, ct, ad);
        } catch (e) {
          legacyError = e;
        }
        Object? error;
        try {
          await aead.open(k, n, ct, ad);
        } catch (e) {
          error = e;
        }
        expect(legacyError, isA<GcmAuthenticationException>(), reason: name);
        expect(error, isA<AeadAuthenticationException>(), reason: name);
        expect(
          (error! as AeadAuthenticationException).message,
          (legacyError! as GcmAuthenticationException).message,
          reason: name,
        );
      }
      await expectLater(
        CryptoUtils.aesGcmDecrypt(key, nonce, flipBit(sealed, 0), aad),
        throwsLegacyAuth,
      );
      await expectLater(
        aead.open(key, nonce, flipBit(sealed, 0), aad),
        throwsAuth,
      );
    });

    test('a nonce of another length is sealed by both, to the same '
        'bytes', () async {
      // Neither path checks the nonce length; the adapter must not start to.
      final key = _bytes(Random(33), 32);
      for (final length in [0, 8, 16, 33]) {
        final nonce = _bytes(Random(length), length);
        expect(
          await aead.seal(key, nonce, [1, 2, 3], const []),
          await CryptoUtils.aesGcmEncrypt(key, nonce, [1, 2, 3], const []),
          reason: 'nonce $length B',
        );
      }
    });

    test('wrong key length: ArgumentError on both paths, for seal and '
        'open', () async {
      final nonce = Uint8List(12);
      for (final length in [0, 16, 31, 33, 64]) {
        final key = Uint8List(length);
        await expectLater(
          CryptoUtils.aesGcmEncrypt(key, nonce, [1], const []),
          throwsArgumentError,
        );
        await expectLater(
          aead.seal(key, nonce, [1], const []),
          throwsArgumentError,
        );
        await expectLater(
          CryptoUtils.aesGcmDecrypt(key, nonce, Uint8List(20), const []),
          throwsArgumentError,
        );
        await expectLater(
          aead.open(key, nonce, Uint8List(20), const []),
          throwsArgumentError,
        );
      }
    });
  });

  group('HKDF-SHA-256: adapter == CryptoUtils', () {
    final kdf = HkdfSha256Adapter();

    test('expand(extract(salt, ikm), info, n) == hkdfSha256(ikm, salt, info, '
        'n)', () async {
      final random = Random(41);
      const infos = ['', 'a', 'redpanda-test-info', 'café ÿ'];
      var count = 0;
      for (final saltLength in [0, 1, 20, 32, 64, 65, 100]) {
        for (final ikmLength in [0, 1, 32, 64, 65, 100]) {
          for (final info in infos) {
            for (final length in [0, 1, 16, 32, 33, 64, 255 * 32]) {
              // The full grid for the short lengths; the longest output for a
              // slice of it (255 HMAC blocks per case).
              if (length == 255 * 32 && (saltLength + ikmLength) % 3 != 0) {
                continue;
              }
              final salt = _bytes(random, saltLength);
              final ikm = _bytes(random, ikmLength);
              final legacy = await CryptoUtils.hkdfSha256(
                ikm,
                salt,
                info,
                length,
              );
              final infoBytes = latin1Bytes(info);
              expect(infoBytes, latin1.encode(info));
              final prk = await kdf.extract(salt, ikm);
              final reason =
                  'salt $saltLength B, ikm $ikmLength B, info "$info", '
                  'n $length';
              expect(
                await kdf.expand(prk, infoBytes, length),
                legacy,
                reason: reason,
              );
              expect(
                await kdf.derive(
                  ikm: ikm,
                  salt: salt,
                  info: infoBytes,
                  length: length,
                ),
                legacy,
                reason: reason,
              );
              count++;
            }
          }
        }
      }
      expect(count, greaterThan(1000));
    });

    test('an info string outside Latin-1 is an ArgumentError on both '
        'paths', () async {
      await expectLater(
        CryptoUtils.hkdfSha256([1], [2], 'Ā', 32),
        throwsArgumentError,
      );
      expect(() => latin1Bytes('Ā'), throwsArgumentError);
    });

    test('KNOWN DIFFERENCE: above 255 hash lengths hkdfSha256 returns bytes, '
        'expand throws', () async {
      // RFC 5869 limits the output to 255 * HashLen. The library does not
      // enforce it; the adapter does. No caller asks for more than 64 bytes.
      const length = 255 * 32 + 1;
      expect(
        await CryptoUtils.hkdfSha256([1], [2], 'x', length),
        hasLength(length),
      );
      final prk = await kdf.extract([2], [1]);
      await expectLater(kdf.expand(prk, [0x78], length), throwsArgumentError);
    });
  });

  group('SHA-256, bytes: adapter == today', () {
    test('constantTimeEquals and compareUnsigned == CryptoUtils', () {
      final random = Random(51);
      for (var i = 0; i < 500; i++) {
        final a = _bytes(random, random.nextInt(4));
        final b = random.nextBool()
            ? Uint8List.fromList(a)
            : _bytes(random, random.nextInt(4));
        expect(constantTimeEquals(a, b), CryptoUtils.constantTimeEquals(a, b));
        expect(
          compareUnsigned(a, b).sign,
          CryptoUtils.compareUnsigned(a, b).sign,
        );
      }
    });
  });
}
