/// Runs the port contracts (`port_contracts.dart`) against the adapters in
/// `lib/src/crypto/provider/`, with known-answer vectors from published
/// sources (see `vectors/`).
///
/// The tests named "today's behaviour" pin what the adapters do at the edges
/// (low-order X25519 peer keys, GCM nonce and key lengths). They are not a
/// statement that this behaviour is desirable.
library;

import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/provider/aes256_gcm_adapter.dart';
import 'package:redpanda_light_client/src/crypto/provider/chacha20_poly1305_adapter.dart';
import 'package:redpanda_light_client/src/crypto/provider/ed25519_adapter.dart';
import 'package:redpanda_light_client/src/crypto/provider/ml_dsa87_adapter.dart';
import 'package:redpanda_light_client/src/crypto/provider/slh_dsa_sha2_256s_adapter.dart';
import 'package:redpanda_light_client/src/crypto/provider/hkdf_sha256_adapter.dart';
import 'package:redpanda_light_client/src/crypto/provider/hkdf_sha512_adapter.dart';
import 'package:redpanda_light_client/src/crypto/provider/ml_kem1024_adapter.dart';
import 'package:redpanda_light_client/src/crypto/provider/ml_kem1024_x25519_adapter.dart';
import 'package:redpanda_light_client/src/crypto/provider/secure_random_source.dart';
import 'package:redpanda_light_client/src/crypto/provider/sha256_digest_adapter.dart';
import 'package:redpanda_light_client/src/crypto/provider/sha512_digest_adapter.dart';
import 'package:redpanda_light_client/src/crypto/provider/standard_crypto_provider.dart';
import 'package:redpanda_light_client/src/crypto/provider/x25519_raw_adapter.dart';
import 'package:test/test.dart';

import '../golden/support/reference_crypto.dart' as ref;
import 'port_contracts.dart';
import 'support/degenerate_kem_keys.dart';
import 'support/hex.dart';
import 'support/test_random_sources.dart';
import 'vectors/generated_vectors.dart';
import 'vectors/published_vectors.dart';

/// The inputs of RFC 5869 A.1–A.3 with HMAC-SHA-512, and a long salt. The RFC
/// gives no SHA-512 outputs; these were computed with Python's `hmac` and
/// `hashlib`.
const List<HkdfVector> _hkdfSha512Vectors = [
  HkdfVector(
    name: 'RFC 5869 A.1 inputs, SHA-512',
    ikm: '0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b',
    salt: '000102030405060708090a0b0c',
    info: 'f0f1f2f3f4f5f6f7f8f9',
    length: 42,
    prk:
        '665799823737ded04a88e47e54a5890bb2c3d247c7a4254a8e61350723590a26'
        'c36238127d8661b88cf80ef802d57e2f7cebcf1e00e083848be19929c61b4237',
    okm:
        '832390086cda71fb47625bb5ceb168e4c8e26a1a16ed34d9fc7fe92c14815793'
        '38da362cb8d9f925d7cb',
  ),
  HkdfVector(
    name: 'RFC 5869 A.2 inputs, SHA-512',
    ikm:
        '000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f'
        '202122232425262728292a2b2c2d2e2f303132333435363738393a3b3c3d3e3f'
        '404142434445464748494a4b4c4d4e4f',
    salt:
        '606162636465666768696a6b6c6d6e6f707172737475767778797a7b7c7d7e7f'
        '808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9f'
        'a0a1a2a3a4a5a6a7a8a9aaabacadaeaf',
    info:
        'b0b1b2b3b4b5b6b7b8b9babbbcbdbebfc0c1c2c3c4c5c6c7c8c9cacbcccdcecf'
        'd0d1d2d3d4d5d6d7d8d9dadbdcdddedfe0e1e2e3e4e5e6e7e8e9eaebecedeeef'
        'f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff',
    length: 82,
    prk:
        '35672542907d4e142c00e84499e74e1de08be86535f924e022804ad775dde27e'
        'c86cd1e5b7d178c74489bdbeb30712beb82d4f97416c5a94ea81ebdf3e629e4a',
    okm:
        'ce6c97192805b346e6161e821ed165673b84f400a2b514b2fe23d84cd189ddf1'
        'b695b48cbd1c8388441137b3ce28f16aa64ba33ba466b24df6cfcb021ecff235'
        'f6a2056ce3af1de44d572097a8505d9e7a93',
  ),
  HkdfVector(
    name: 'RFC 5869 A.3 inputs, SHA-512',
    ikm: '0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b',
    salt: '',
    info: '',
    length: 42,
    prk:
        'fd200c4987ac491313bd4a2a13287121247239e11c9ef82802044b66ef357e5b'
        '194498d0682611382348572a7b1611de54764094286320578a863f36562b0df6',
    okm:
        'f5fa02b18298a72a8c23898a8703472c6eb179dc204c03425c970e3b164bf90f'
        'ff22d04836d0e2343bac',
  ),
  HkdfVector(
    name: 'a salt longer than the HMAC block of 128 bytes',
    ikm: '000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f',
    salt:
        '030a11181f262d343b424950575e656c737a81888f969da4abb2b9c0c7ced5dc'
        'e3eaf1f8ff060d141b222930373e454c535a61686f767d848b9299a0a7aeb5bc'
        'c3cad1d8dfe6edf4fb020910171e252c333a41484f565d646b727980878e959c'
        'a3aab1b8bfc6cdd4dbe2e9f0f7fe050c131a21282f363d444b525960676e757c'
        '838a91989fa6adb4bbc2c9d0d7dee5ecf3fa01080f161d242b323940474e555c'
        '636a71787f868d949ba2a9b0b7bec5ccd3dae1e8eff6fd040b121920272e353c'
        '434a51585f666d74',
    info: '7270206c6f6e672073616c74',
    length: 80,
    prk:
        '8e8346cdb4e72be44a0076772e793abf9a0a68a65925e10d0e5ba85c3a360ed2'
        '98f29aea4bef027a0fe4a6407b8602b0290dd86f7462d9ea9f7ffbf15cdac173',
    okm:
        '622623c400eb3aa54581c474994c2cdd65b364c99078d98ce5de535bb3a6203d'
        '43b201d0bccc19ebd242c3589dc910f39d63d116f1ced42549e8bc58344bc8c0'
        'a89ce8139ea473706a0745a936e55c5b',
  ),
];

void main() {
  kemContract(
    'MlKem1024Adapter',
    () => MlKem1024Adapter(SecureRandomSource()),
    invalidPublicKeys: modulusViolations,
  );

  kemContract(
    'MlKem1024X25519Adapter',
    () => MlKem1024X25519Adapter(SecureRandomSource()),
    invalidPublicKeys: modulusViolations,
    degeneratePublicKeys: smallOrderTails('ek_X'),
    degenerateCiphertexts: smallOrderTails('ct_X'),
  );

  diffieHellmanContract(
    'X25519 raw',
    () => X25519RawAdapter(SecureRandomSource()),
    vectors: rfc7748X25519Vectors,
  );

  signatureContract(
    'Ed25519',
    () {
      final adapter = Ed25519Adapter(SecureRandomSource());
      return (signer: adapter, verifier: adapter);
    },
    vectors: rfc8032Ed25519Vectors,
    verifyVectors: wycheproofEd25519Vectors,
  );

  // SLH-DSA-SHA2-256s cannot run this contract (seconds per signature): see
  // signature_adapters_test.dart and signature_vectors_test.dart.
  signatureContract('ML-DSA-87', () {
    final adapter = MlDsa87Adapter(SecureRandomSource());
    return (signer: adapter, verifier: adapter);
  }, tamperStride: 29);

  aeadContract(
    'AES-256-GCM',
    Aes256GcmAdapter.new,
    vectors: [...gcmSpecAes256Vectors, ...wycheproofAes256GcmVectors],
    // Its edges are pinned by the "today's behaviour" tests below.
    strictLengths: false,
  );

  aeadContract(
    'ChaCha20-Poly1305',
    ChaCha20Poly1305Adapter.new,
    vectors: rfc8439ChaCha20Poly1305Vectors,
  );

  kdfContract(
    'HKDF-SHA-512',
    HkdfSha512Adapter.new,
    vectors: _hkdfSha512Vectors,
    hashVectors: nistSha512Vectors,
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

  digestContract(
    'SHA-512',
    () => const Sha512DigestAdapter(),
    vectors: nistSha512Vectors,
  );

  // A caller may wipe or reuse its lists as soon as it holds the future.
  group('lists overwritten while a future is pending change nothing', () {
    Future<T> overwritten<T>(
      List<List<int>> inputs,
      Future<T> Function(List<Uint8List> lists) call,
    ) {
      final lists = [for (final input in inputs) Uint8List.fromList(input)];
      final future = call(lists);
      for (final list in lists) {
        list.fillRange(0, list.length, 0xaa);
      }
      return future;
    }

    test('AES-256-GCM', () async {
      final aead = Aes256GcmAdapter();
      final key = ref.pattern(32, 1);
      final nonce = ref.pattern(12, 40);
      final plaintext = ref.pattern(100, 60);
      final aad = ref.pattern(20, 90);
      final expected = await aead.seal(key, nonce, plaintext, aad);

      expect(
        await overwritten([
          key,
          nonce,
          plaintext,
          aad,
        ], (l) => aead.seal(l[0], l[1], l[2], l[3])),
        expected,
      );
      expect(
        await overwritten([
          key,
          nonce,
          expected,
          aad,
        ], (l) => aead.open(l[0], l[1], l[2], l[3])),
        plaintext,
      );
    });

    test('X25519', () async {
      final dh = X25519RawAdapter(SecureRandomSource());
      final seed = ref.pattern(32, 1);
      final expected = await dh.deriveKeyPair(seed, '');
      final pair = await overwritten([seed], (l) => dh.deriveKeyPair(l[0], ''));
      expect(pair.privateKey.bytes, seed);
      expect(pair.publicKey.bytes, expected.publicKey.bytes);

      final peer = await dh.deriveKeyPair(ref.pattern(32, 40), '');
      expect(
        await overwritten(
          [seed, peer.publicKey.bytes],
          (l) => dh.agree(
            dh.privateKeyFromBytes(l[0]),
            dh.publicKeyFromBytes(l[1]),
          ),
        ),
        await dh.agree(expected.privateKey, peer.publicKey),
      );
    });

    test('Ed25519', () async {
      final signer = Ed25519Adapter(SecureRandomSource());
      final seed = ref.pattern(32, 1);
      final message = ref.pattern(100, 60);
      final expected = await signer.deriveKeyPair(seed, '');
      final pair = await overwritten([
        seed,
      ], (l) => signer.deriveKeyPair(l[0], ''));
      expect(pair.privateKey.bytes, seed);
      expect(pair.publicKey.bytes, expected.publicKey.bytes);

      expect(
        await overwritten([
          message,
        ], (l) => signer.sign(expected.privateKey, l[0])),
        await signer.sign(expected.privateKey, message),
      );
    });

    for (final (name, kdf) in <(String, Kdf)>[
      ('HKDF-SHA-256', HkdfSha256Adapter()),
      ('HKDF-SHA-512', HkdfSha512Adapter()),
    ]) {
      test(name, () async {
        final salt = ref.pattern(32, 1);
        final ikm = ref.pattern(100, 40);
        final info = ref.pattern(20, 90);
        // More than two blocks: `info` goes into each of them.
        final length = 2 * kdf.hashLength + 1;

        final prk = await kdf.extract(salt, ikm);
        expect(
          await overwritten([salt, ikm], (l) => kdf.extract(l[0], l[1])),
          prk,
        );
        final okm = await kdf.expand(prk, info, length);
        expect(
          await overwritten([prk, info], (l) => kdf.expand(l[0], l[1], length)),
          okm,
        );
        expect(
          await overwritten(
            [salt, ikm, info],
            (l) =>
                kdf.derive(salt: l[0], ikm: l[1], info: l[2], length: length),
          ),
          okm,
        );
        expect(
          await overwritten([ikm], (l) => kdf.hash(l[0])),
          await kdf.hash(ikm),
        );
      });
    }
  });

  group('ChaCha20-Poly1305', () {
    test('lists overwritten while a future is pending change '
        'nothing', () async {
      final aead = ChaCha20Poly1305Adapter();
      final inputs = [
        ref.pattern(32, 1),
        ref.pattern(12, 40),
        ref.pattern(100, 60),
        ref.pattern(20, 90),
      ];
      List<Uint8List> copies() => [
        for (final input in inputs) Uint8List.fromList(input),
      ];
      void overwrite(List<Uint8List> lists) {
        for (final list in lists) {
          list.fillRange(0, list.length, 0xaa);
        }
      }

      final [key, nonce, plaintext, aad] = inputs;
      final expected = await aead.seal(key, nonce, plaintext, aad);

      final forSeal = copies();
      final sealing = aead.seal(forSeal[0], forSeal[1], forSeal[2], forSeal[3]);
      overwrite(forSeal);
      expect(await sealing, expected);

      final forOpen = [...copies(), Uint8List.fromList(expected)];
      final opening = aead.open(forOpen[0], forOpen[1], forOpen[4], forOpen[3]);
      overwrite(forOpen);
      expect(await opening, plaintext);
    });

    test('a key or nonce of another length is an ArgumentError through the '
        'future, for seal and open, even with an input shorter than the '
        'tag', () async {
      final aead = ChaCha20Poly1305Adapter();
      for (final (key, nonce) in [
        for (final length in [0, 16, 31, 33, 64]) (length, 12),
        for (final length in [0, 8, 11, 13, 24]) (32, length),
      ]) {
        final reason = 'key $key B, nonce $nonce B';
        final sealing = aead.seal(Uint8List(key), Uint8List(nonce), [
          1,
        ], const []);
        await expectLater(sealing, throwsArgumentError, reason: reason);
        for (final input in [3, 20]) {
          final opening = aead.open(
            Uint8List(key),
            Uint8List(nonce),
            Uint8List(input),
            const [],
          );
          await expectLater(opening, throwsArgumentError, reason: reason);
        }
      }
    });
  });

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

    // TODAY'S BEHAVIOUR, pinned on purpose. Protocol behaviour depends on it:
    // a peer's X25519 key is checked for its length only, so sealing to an
    // all-zero or low-order key yields a box instead of an error. Making
    // `agree` reject such keys is a wire/behaviour change, not a clean-up.
    test("today's behaviour: agree with an all-zero or low-order peer key "
        'returns the all-zero secret and does not throw', () async {
      final dh = X25519RawAdapter(SecureRandomSource());
      final privateKey = ref.pattern(32, 1);
      final peers = {
        'all zero': Uint8List(32),
        'u = 1': Uint8List(32)..[0] = 1,
        'low-order point e0eb7a7c..': unhex(
          'e0eb7a7c3b41b8ae1656e3faf19fc46ada098deb9c32b1fd866205165f49b800',
        ),
        'u = p - 1': unhex(
          'ecffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f',
        ),
        'u = p (non-canonical zero)': unhex(
          'edffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f',
        ),
      };
      for (final MapEntry(key: name, value: peer) in peers.entries) {
        final secret = await dh.agree(
          dh.privateKeyFromBytes(privateKey),
          dh.publicKeyFromBytes(peer),
        );
        expect(secret, Uint8List(32), reason: name);
        expect(secret, await ref.refX25519(privateKey, peer), reason: name);
      }
    });

    // TODAY'S BEHAVIOUR: a non-canonical peer key (u >= p) is reduced, not
    // rejected. Same remark as above: changing it is a behaviour change.
    test("today's behaviour: agree accepts the non-canonical peer key "
        '0xff..ff', () async {
      final dh = X25519RawAdapter(SecureRandomSource());
      final privateKey = ref.pattern(32, 1);
      final peer = Uint8List.fromList(List.filled(32, 0xff));
      final secret = await dh.agree(
        dh.privateKeyFromBytes(privateKey),
        dh.publicKeyFromBytes(peer),
      );
      expect(
        hex(secret),
        'bc1a5eacfb62da8bffcf2bb301bd98686b9b43b694db9d62ef9440c2332ce759',
      );
      expect(secret, await ref.refX25519(privateKey, peer));
    });
  });

  group('Ed25519', () {
    // Review finding 2-13: negative published vectors. The cases themselves
    // run in the signature contract above.
    test('the Wycheproof selection contains every kind of invalid signature, '
        'including non-canonical S', () {
      final invalid = wycheproofEd25519Vectors.where((v) => !v.valid);
      expect(invalid, hasLength(62));
      expect(wycheproofEd25519Vectors.where((v) => v.valid), hasLength(18));
      for (final flag in [
        'SignatureMalleability',
        'InvalidEncoding',
        'InvalidSignature',
        'TruncatedSignature',
        'SignatureWithGarbage',
        'CompressedSignature',
        'InvalidKtv',
      ]) {
        expect(
          invalid.where((v) => v.name.endsWith('[$flag]')),
          isNotEmpty,
          reason: flag,
        );
      }
    });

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

    // RFC 8032 §7.1 TEST 2 (one-byte message 0x72), with the keys wrapped
    // from raw bytes the way protocol code does it.
    test('RFC 8032 TEST 2 from raw bytes; another message does not '
        'verify', () async {
      final ed = Ed25519Adapter(SecureRandomSource());
      final seed = unhex(
        '4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb',
      );
      final pair = await ed.deriveKeyPair(seed, '');
      expect(
        hex(pair.publicKey.bytes),
        '3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c',
      );
      final signature = await ed.sign(ed.privateKeyFromBytes(seed), [0x72]);
      expect(
        hex(signature),
        '92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da'
        '085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00',
      );
      final publicKey = ed.publicKeyFromBytes(pair.publicKey.bytes);
      expect(await ed.verify(publicKey, [0x72], signature), isTrue);
      expect(await ed.verify(publicKey, [0x73], signature), isFalse);
    });
  });

  group('HKDF-SHA-256', () {
    final ikm = unhex('0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b');
    final salt = unhex('000102030405060708090a0b0c');

    // RFC 5869 A.1 with the info given as a protocol label string: info is
    // 0xf0..0xf9, one byte per char (Latin-1).
    test('derive with a Latin-1 label string: RFC 5869 A.1', () async {
      final label = String.fromCharCodes(unhex('f0f1f2f3f4f5f6f7f8f9'));
      final okm = await HkdfSha256Adapter().derive(
        ikm: ikm,
        salt: salt,
        info: latin1Bytes(label),
        length: 42,
      );
      expect(
        hex(okm),
        '3cb25f25faacd57a90434f64d0362f2a'
        '2d2d0a90cf1a5a4c5db02d56ecc4c5bf'
        '34007208d5b887185865',
      );
    });

    test('per-direction label strings derive distinct keys', () async {
      final kdf = HkdfSha256Adapter();
      final client = await kdf.derive(
        ikm: ikm,
        salt: salt,
        info: latin1Bytes('tcp-client'),
        length: 32,
      );
      final server = await kdf.derive(
        ikm: ikm,
        salt: salt,
        info: latin1Bytes('tcp-server'),
        length: 32,
      );
      expect(client, hasLength(32));
      expect(server, hasLength(32));
      expect(client, isNot(equals(server)));
    });
  });

  group('AES-256-GCM', () {
    test('declares a 32-byte key, 12-byte nonce and 16-byte tag', () {
      final aead = Aes256GcmAdapter();
      expect(aead.keyLength, 32);
      expect(aead.nonceLength, 12);
      expect(aead.tagLength, 16);
    });

    // TODAY'S BEHAVIOUR, pinned on purpose (review finding 6-3): the order
    // of the two checks in `open`. The input is checked against the tag
    // length before the key is looked at, so a wrong key length AND an input
    // shorter than the tag is an authentication failure, not an
    // ArgumentError. Callers that tell the two apart (drop the message vs.
    // programming error) depend on it.
    test("today's behaviour: open with a key of another length than 32 AND "
        'an input shorter than the tag throws AeadAuthenticationException, '
        'not ArgumentError', () async {
      final aead = Aes256GcmAdapter();
      final nonce = Uint8List(12);
      final tooShort = throwsA(
        isA<AeadAuthenticationException>().having(
          (e) => e.message,
          'message',
          startsWith('ciphertext too short for GCM tag: '),
        ),
      );
      for (final keyLength in [0, 16, 24, 31, 33, 64]) {
        for (final inputLength in [0, 3, 15]) {
          final opening = aead.open(
            Uint8List(keyLength),
            nonce,
            Uint8List(inputLength),
            const [1],
          );
          await expectLater(
            opening,
            tooShort,
            reason: 'key $keyLength B, input $inputLength B',
          );
        }
      }
      // The case of the finding, spelled out.
      await expectLater(
        aead.open(Uint8List(31), nonce, Uint8List(3), const [1]),
        tooShort,
      );
      // From 16 bytes on (a bare tag) the key length is what fails.
      await expectLater(
        aead.open(Uint8List(31), nonce, Uint8List(16), const [1]),
        throwsArgumentError,
      );
    });

    test('the Wycheproof selection contains valid and invalid cases', () {
      expect(wycheproofAes256GcmVectors.where((v) => v.valid), isNotEmpty);
      expect(wycheproofAes256GcmVectors.where((v) => !v.valid), isNotEmpty);
    });

    // TODAY'S BEHAVIOUR, pinned on purpose. Protocol behaviour depends on it:
    // the adapter does not check the nonce length (`nonceLength` is what the
    // call sites use, it is not enforced here). Starting to reject other
    // lengths, or mapping them differently, is a wire/behaviour change.
    test("today's behaviour: seal and open accept a nonce of another length "
        'than 12', () async {
      final aead = Aes256GcmAdapter();
      final key = ref.pattern(32, 0x40);
      const plaintext = [1, 2, 3];
      const aad = [9];
      const expected = {
        0: '26a1773434d7e128ef2663fa4b375658e59a81',
        8: '5976f22dff15d58212578dccb13f6b824ae6ef',
        16: 'a1ef65e42a8484b125d873e9c382a05e2c93e5',
        33: '0a85bcb8450e24ada3eb5f3ab6a07e68a940c5',
      };
      for (final MapEntry(key: length, value: sealedHex) in expected.entries) {
        final nonce = ref.pattern(length, 0x90);
        final sealed = await aead.seal(key, nonce, plaintext, aad);
        expect(hex(sealed), sealedHex, reason: 'nonce $length B');
        expect(
          sealed,
          await ref.refGcmSeal(
            key: key,
            nonce: nonce,
            plaintext: plaintext,
            aad: aad,
          ),
          reason: 'nonce $length B',
        );
        expect(
          await aead.open(key, nonce, sealed, aad),
          plaintext,
          reason: 'nonce $length B',
        );
      }
    });

    // TODAY'S BEHAVIOUR, pinned on purpose. Protocol behaviour depends on the
    // error class and on where it surfaces: a key of another length fails
    // with ArgumentError through the returned future, never synchronously
    // and never as AeadAuthenticationException. Changing it is a behaviour
    // change for every caller that tells the two apart.
    test("today's behaviour: a key of another length than 32 throws "
        'ArgumentError through the future, for seal and open', () async {
      final aead = Aes256GcmAdapter();
      final nonce = Uint8List(12);
      for (final length in [0, 16, 24, 31, 33, 64]) {
        final key = Uint8List(length);
        final sealing = aead.seal(key, nonce, [1], const []);
        await expectLater(sealing, throwsArgumentError, reason: '$length B');
        final opening = aead.open(key, nonce, Uint8List(20), const []);
        await expectLater(opening, throwsArgumentError, reason: '$length B');
      }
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
      expect(provider.signer(MlDsa87Adapter.algId).id, AlgId(0x0203));
      expect(provider.verifier(MlDsa87Adapter.algId).id, AlgId(0x0203));
      expect(provider.signer(SlhDsaSha2256sAdapter.algId).id, AlgId(0x0210));
      expect(provider.verifier(SlhDsaSha2256sAdapter.algId).id, AlgId(0x0210));
      expect(provider.aead(Aes256GcmAdapter.algId).id, AlgId(0x0301));
      expect(provider.aead(ChaCha20Poly1305Adapter.algId).id, AlgId(0x0302));
      expect(provider.kdf(HkdfSha256Adapter.algId).id, AlgId(0x0401));
      expect(provider.kdf(HkdfSha512Adapter.algId).id, AlgId(0x0402));
      expect(provider.digest(Sha256DigestAdapter.algId).id, AlgId(0x0501));
      expect(provider.digest(Sha512DigestAdapter.algId).id, AlgId(0x0502));
      expect(provider.random, isA<SecureRandomSource>());
    });

    test('throws UnknownCryptoIdException for an unknown id and for an id of '
        'another role', () {
      final unknownId = throwsA(isA<UnknownCryptoIdException>());
      expect(() => provider.diffieHellman(unknown), unknownId);
      expect(() => provider.signer(unknown), unknownId);
      expect(() => provider.verifier(unknown), unknownId);
      expect(() => provider.aead(unknown), unknownId);
      expect(() => provider.kdf(unknown), unknownId);
      expect(() => provider.digest(unknown), unknownId);
      expect(() => provider.kem(unknown), unknownId);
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

  // TODAY'S BEHAVIOUR once more, but through the composition root instead of
  // the adapter classes: the tests above construct `X25519RawAdapter` and
  // `Aes256GcmAdapter` themselves and would stay green if the provider or
  // the registry handed protocol code another implementation. These run on
  // what `CryptoRoot.standard()` wires for every layer, so that swapping an
  // adapter cannot change the edge behaviour unnoticed (review findings 2-4
  // and 6-3). The literals are the same as above.
  group("today's edge behaviour of the suites the root hands out", () {
    final root = CryptoRoot.standard();
    final suites = {
      'link': (root.link.dh, root.link.aead),
      'onion': (root.onion.dh, root.onion.aead),
      'e2e': (root.e2e.dh, root.e2e.aead),
    };

    for (final MapEntry(key: layer, value: (dh, aead)) in suites.entries) {
      test('$layer: agree with an all-zero, low-order or non-canonical peer '
          'key returns a value and never throws', () async {
        final privateKey = dh.privateKeyFromBytes(ref.pattern(32, 1));
        Future<String> agree(List<int> peer) async =>
            hex(await dh.agree(privateKey, dh.publicKeyFromBytes(peer)));
        final zeroSecret = '00' * 32;
        expect(await agree(Uint8List(32)), zeroSecret);
        expect(await agree(Uint8List(32)..[0] = 1), zeroSecret);
        expect(
          await agree(
            unhex(
              'e0eb7a7c3b41b8ae1656e3faf19fc46a'
              'da098deb9c32b1fd866205165f49b800',
            ),
          ),
          zeroSecret,
        );
        expect(
          await agree(List.filled(32, 0xff)),
          'bc1a5eacfb62da8bffcf2bb301bd98686b9b43b694db9d62ef9440c2332ce759',
        );
      });

      test('$layer: seal and open accept nonces of 0, 8, 16 and 33 '
          'bytes', () async {
        final key = ref.pattern(32, 0x40);
        const expected = {
          0: '26a1773434d7e128ef2663fa4b375658e59a81',
          8: '5976f22dff15d58212578dccb13f6b824ae6ef',
          16: 'a1ef65e42a8484b125d873e9c382a05e2c93e5',
          33: '0a85bcb8450e24ada3eb5f3ab6a07e68a940c5',
        };
        for (final MapEntry(key: length, value: sealedHex)
            in expected.entries) {
          final nonce = ref.pattern(length, 0x90);
          final sealed = await aead.seal(
            key,
            nonce,
            const [1, 2, 3],
            const [9],
          );
          expect(hex(sealed), sealedHex, reason: 'nonce $length B');
          expect(await aead.open(key, nonce, sealed, const [9]), [1, 2, 3]);
        }
      });

      test('$layer: a key of another length is an ArgumentError through '
          'the future; with an input shorter than the tag it is an '
          'AeadAuthenticationException', () async {
        final nonce = Uint8List(12);
        for (final length in [0, 16, 24, 31, 33, 64]) {
          final key = Uint8List(length);
          final sealing = aead.seal(key, nonce, const [1], const []);
          await expectLater(sealing, throwsArgumentError, reason: '$length B');
          final opening = aead.open(key, nonce, Uint8List(20), const []);
          await expectLater(opening, throwsArgumentError, reason: '$length B');
          final openingShort = aead.open(key, nonce, Uint8List(3), const []);
          await expectLater(
            openingShort,
            throwsA(isA<AeadAuthenticationException>()),
            reason: '$length B',
          );
        }
      });
    }
  });
}
