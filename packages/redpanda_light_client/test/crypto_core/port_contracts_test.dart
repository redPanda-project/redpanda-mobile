/// Runs the port contracts (`port_contracts.dart`) against the adapters in
/// `lib/src/crypto/provider/`, with known-answer vectors from published
/// sources (see `vectors/`).
///
/// `Kem` has no implementation in this step, so no contract runs for it.
library;

import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/provider/aes256_gcm_adapter.dart';
import 'package:redpanda_light_client/src/crypto/provider/ed25519_adapter.dart';
import 'package:redpanda_light_client/src/crypto/provider/hkdf_sha256_adapter.dart';
import 'package:redpanda_light_client/src/crypto/provider/secure_random_source.dart';
import 'package:redpanda_light_client/src/crypto/provider/sha256_digest_adapter.dart';
import 'package:redpanda_light_client/src/crypto/provider/standard_crypto_provider.dart';
import 'package:redpanda_light_client/src/crypto/provider/x25519_raw_adapter.dart';
import 'package:test/test.dart';

import 'port_contracts.dart';
import 'support/hex.dart';
import 'support/test_random_sources.dart';
import 'vectors/generated_vectors.dart';
import 'vectors/published_vectors.dart';

void main() {
  diffieHellmanContract(
    'X25519 raw',
    () => X25519RawAdapter(SecureRandomSource()),
    vectors: rfc7748X25519Vectors,
  );

  signatureContract('Ed25519', () {
    final adapter = Ed25519Adapter(SecureRandomSource());
    return (signer: adapter, verifier: adapter);
  }, vectors: rfc8032Ed25519Vectors);

  aeadContract(
    'AES-256-GCM',
    Aes256GcmAdapter.new,
    vectors: [...gcmSpecAes256Vectors, ...wycheproofAes256GcmVectors],
  );

  kdfContract(
    'HKDF-SHA-256',
    HkdfSha256Adapter.new,
    vectors: rfc5869HkdfSha256Vectors,
    hashVectors: nistSha256Vectors,
  );

  digestContract(
    'SHA-256',
    () => const Sha256DigestAdapter(),
    vectors: nistSha256Vectors,
  );

  randomSourceContract('Random.secure()', SecureRandomSource.new);

  group('X25519 raw', () {
    test('declares 32-byte keys and secrets', () {
      final dh = X25519RawAdapter(SecureRandomSource());
      expect(dh.publicKeyLength, 32);
      expect(dh.privateKeyLength, 32);
      expect(dh.sharedSecretLength, 32);
    });

    // RFC 7748 §5.2: k = u = 9; each step sets (k, u) = (X25519(k, u), k).
    test('RFC 7748 §5.2 iteration: 1 and 1 000 rounds', () async {
      final dh = X25519RawAdapter(SecureRandomSource());
      var k = unhex(rfc7748IterationStart);
      var u = unhex(rfc7748IterationStart);
      for (var i = 1; i <= 1000; i++) {
        final next = await dh.agree(
          dh.privateKeyFromBytes(k),
          dh.publicKeyFromBytes(u),
        );
        u = k;
        k = next;
        if (i == 1) expect(hex(k), rfc7748After1Iteration);
      }
      expect(hex(k), rfc7748After1000Iterations);
    });

    test('generateKeyPair draws exactly one 32-byte value and uses it as the '
        'private key', () async {
      final random = RecordingRandomSource(SeededRandomSource(1));
      final dh = X25519RawAdapter(random);
      final pair = await dh.generateKeyPair();
      expect(random.draws, hasLength(1));
      expect(random.draws.single, hasLength(32));
      expect(pair.privateKey.bytes, random.draws.single);
      final derived = await dh.deriveKeyPair(random.draws.single, '');
      expect(pair.publicKey.bytes, derived.publicKey.bytes);
    });

    test('generateKeyPair draws synchronously, before the first await', () {
      final random = RecordingRandomSource(SeededRandomSource(1));
      final future = X25519RawAdapter(random).generateKeyPair();
      expect(random.draws, hasLength(1));
      return future;
    });
  });

  group('Ed25519', () {
    test('declares 32-byte keys and 64-byte signatures', () {
      final ed = Ed25519Adapter(SecureRandomSource());
      expect(ed.publicKeyLength, 32);
      expect(ed.privateKeyLength, 32);
      expect(ed.signatureLength, 64);
    });

    test('generateKeyPair draws exactly one 32-byte value and uses it as the '
        'seed', () async {
      final random = RecordingRandomSource(SeededRandomSource(2));
      final ed = Ed25519Adapter(random);
      final pair = await ed.generateKeyPair();
      expect(random.draws, hasLength(1));
      expect(random.draws.single, hasLength(32));
      expect(pair.privateKey.bytes, random.draws.single);
      final derived = await ed.deriveKeyPair(random.draws.single, '');
      expect(pair.publicKey.bytes, derived.publicKey.bytes);
    });

    test('generateKeyPair draws synchronously, before the first await', () {
      final random = RecordingRandomSource(SeededRandomSource(2));
      final future = Ed25519Adapter(random).generateKeyPair();
      expect(random.draws, hasLength(1));
      return future;
    });
  });

  group('AES-256-GCM', () {
    test('declares a 32-byte key, 12-byte nonce and 16-byte tag', () {
      final aead = Aes256GcmAdapter();
      expect(aead.keyLength, 32);
      expect(aead.nonceLength, 12);
      expect(aead.tagLength, 16);
    });

    test('the Wycheproof selection contains valid and invalid cases', () {
      expect(wycheproofAes256GcmVectors.where((v) => v.valid), isNotEmpty);
      expect(wycheproofAes256GcmVectors.where((v) => !v.valid), isNotEmpty);
    });
  });

  group('SHA-256: Digest and Kdf.hash', () {
    test('agree with each other', () async {
      const digest = Sha256DigestAdapter();
      final kdf = HkdfSha256Adapter();
      expect(digest.length, kdf.hashLength);
      for (final length in [0, 1, 55, 56, 63, 64, 65, 1000]) {
        final data = Uint8List.fromList(
          List<int>.generate(length, (i) => (i * 7 + length) & 0xff),
        );
        expect(await kdf.hash(data), digest.hash(data), reason: '$length B');
      }
    });
  });

  group('StandardCryptoProvider', () {
    final provider = StandardCryptoProvider();
    const unknown = AlgId(0xFFFE);

    test('returns the adapter registered under each id', () {
      expect(provider.diffieHellman(X25519RawAdapter.algId).id, AlgId(0x0181));
      expect(provider.signer(Ed25519Adapter.algId).id, AlgId(0x0201));
      expect(provider.verifier(Ed25519Adapter.algId).id, AlgId(0x0201));
      expect(provider.aead(Aes256GcmAdapter.algId).id, AlgId(0x0301));
      expect(provider.kdf(HkdfSha256Adapter.algId).id, AlgId(0x0401));
      expect(provider.digest(Sha256DigestAdapter.algId).id, AlgId(0x0401));
      expect(provider.random, isA<SecureRandomSource>());
    });

    test('throws UnknownCryptoIdError for an unknown id and for an id of '
        'another role', () {
      final unknownId = throwsA(isA<UnknownCryptoIdError>());
      expect(() => provider.diffieHellman(unknown), unknownId);
      expect(() => provider.signer(unknown), unknownId);
      expect(() => provider.verifier(unknown), unknownId);
      expect(() => provider.aead(unknown), unknownId);
      expect(() => provider.kdf(unknown), unknownId);
      expect(() => provider.digest(unknown), unknownId);
      expect(() => provider.aead(Ed25519Adapter.algId), unknownId);
      expect(() => provider.signer(X25519RawAdapter.algId), unknownId);
    });

    test('hands its random source to key generation', () async {
      final random = RecordingRandomSource(SeededRandomSource(3));
      final seeded = StandardCryptoProvider(random: random);
      expect(seeded.random, same(random));
      await seeded.diffieHellman(X25519RawAdapter.algId).generateKeyPair();
      await seeded.signer(Ed25519Adapter.algId).generateKeyPair();
      expect(random.draws.map((d) => d.length), [32, 32]);
    });
  });
}
