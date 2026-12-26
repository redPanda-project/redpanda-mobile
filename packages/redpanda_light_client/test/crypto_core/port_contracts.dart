/// One contract per crypto port, as reusable functions taking a factory
/// (MS-CA spec §8.3 "Liskov"): every adapter — and later `HybridKem` and
/// composite signatures — must pass the contract of its port unchanged.
///
/// Each contract checks round trip, wrong key, tampering, declared lengths
/// and the known-answer vectors handed in by the caller. [kemContract] takes
/// none: the KEM vectors are checked by test files of their own.
library;

import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:test/test.dart';

import 'support/hex.dart';
import 'vectors/generated_vectors.dart';
import 'vectors/published_vectors.dart';

const AlgId _foreignAlg = AlgId(0xFFFE);

Uint8List _pattern(int length, [int start = 0]) =>
    Uint8List.fromList(List<int>.generate(length, (i) => (start + i) & 0xff));

/// Contract of [DiffieHellman].
void diffieHellmanContract(
  String name,
  DiffieHellman Function() create, {
  List<DhVector> vectors = const [],
}) {
  group('DiffieHellman contract: $name', () {
    late DiffieHellman dh;
    setUp(() => dh = create());

    test('generated keys have the declared lengths and algorithm', () async {
      final pair = await dh.generateKeyPair();
      expect(pair.publicKey.alg, dh.id);
      expect(pair.privateKey.alg, dh.id);
      expect(pair.publicKey.bytes, hasLength(dh.publicKeyLength));
      expect(pair.privateKey.bytes, hasLength(dh.privateKeyLength));
    });

    test('generated key pairs differ', () async {
      final a = await dh.generateKeyPair();
      final b = await dh.generateKeyPair();
      expect(a.privateKey.bytes, isNot(b.privateKey.bytes));
      expect(a.publicKey.bytes, isNot(b.publicKey.bytes));
    });

    test('round trip: both sides agree on a secret of the declared '
        'length', () async {
      final a = await dh.generateKeyPair();
      final b = await dh.generateKeyPair();
      final ab = await dh.agree(a.privateKey, b.publicKey);
      final ba = await dh.agree(b.privateKey, a.publicKey);
      expect(ab, ba);
      expect(ab, hasLength(dh.sharedSecretLength));
    });

    test('wrong key: a third party derives a different secret', () async {
      final a = await dh.generateKeyPair();
      final b = await dh.generateKeyPair();
      final c = await dh.generateKeyPair();
      final ab = await dh.agree(a.privateKey, b.publicKey);
      expect(await dh.agree(c.privateKey, b.publicKey), isNot(ab));
      expect(await dh.agree(a.privateKey, c.publicKey), isNot(ab));
    });

    test('deriveKeyPair with label "" is deterministic and uses the seed as '
        'the private key', () async {
      final seed = _pattern(dh.privateKeyLength, 1);
      final first = await dh.deriveKeyPair(seed, '');
      final second = await dh.deriveKeyPair(seed, '');
      expect(first.privateKey.bytes, seed);
      expect(first.publicKey.bytes, second.publicKey.bytes);
      expect(first.publicKey.bytes, hasLength(dh.publicKeyLength));
      final other = await dh.deriveKeyPair(
        _pattern(dh.privateKeyLength, 2),
        '',
      );
      expect(other.publicKey.bytes, isNot(first.publicKey.bytes));
    });

    test('deriveKeyPair rejects a non-empty label and a wrong seed '
        'length', () async {
      final seed = _pattern(dh.privateKeyLength, 1);
      expect(() => dh.deriveKeyPair(seed, 'label'), throwsArgumentError);
      expect(
        () => dh.deriveKeyPair(_pattern(dh.privateKeyLength - 1), ''),
        throwsArgumentError,
      );
      expect(
        () => dh.deriveKeyPair(_pattern(dh.privateKeyLength + 1), ''),
        throwsArgumentError,
      );
    });

    test('keys from bytes are length-checked and copy their input', () async {
      final pair = await dh.generateKeyPair();
      final publicBytes = Uint8List.fromList(pair.publicKey.bytes);
      final wrapped = dh.publicKeyFromBytes(publicBytes);
      expect(wrapped.alg, dh.id);
      expect(wrapped.bytes, pair.publicKey.bytes);
      publicBytes[0] ^= 0xff;
      expect(wrapped.bytes, pair.publicKey.bytes);
      final privateKey = dh.privateKeyFromBytes(pair.privateKey.bytes);
      expect(privateKey.alg, dh.id);
      expect(privateKey.bytes, pair.privateKey.bytes);

      for (final delta in [-1, 1]) {
        expect(
          () => dh.publicKeyFromBytes(_pattern(dh.publicKeyLength + delta)),
          throwsArgumentError,
        );
        expect(
          () => dh.privateKeyFromBytes(_pattern(dh.privateKeyLength + delta)),
          throwsArgumentError,
        );
      }
      expect(() => dh.publicKeyFromBytes(const []), throwsArgumentError);
    });

    test('agree rejects keys of another algorithm', () async {
      final pair = await dh.generateKeyPair();
      expect(
        () => dh.agree(
          PrivateKey(_foreignAlg, pair.privateKey.bytes),
          pair.publicKey,
        ),
        throwsArgumentError,
      );
      expect(
        () => dh.agree(
          pair.privateKey,
          PublicKey(_foreignAlg, pair.publicKey.bytes),
        ),
        throwsArgumentError,
      );
    });

    for (final vector in vectors) {
      test('known answer: ${vector.name}', () async {
        final privateKey = dh.privateKeyFromBytes(unhex(vector.privateKey));
        final ownPublicKey = vector.publicKey;
        if (ownPublicKey != null) {
          final pair = await dh.deriveKeyPair(unhex(vector.privateKey), '');
          expect(hex(pair.publicKey.bytes), ownPublicKey);
        }
        final shared = await dh.agree(
          privateKey,
          dh.publicKeyFromBytes(unhex(vector.peerPublicKey)),
        );
        expect(hex(shared), vector.sharedSecret);
      });
    }
  });
}

/// Turns a valid encoding into one the adapter must reject.
typedef Degenerate = Uint8List Function(Uint8List valid);

/// Contract of [Kem]. [degeneratePublicKeys] and [degenerateCiphertexts] are
/// the encodings of the right length the algorithm must reject, each built
/// from a valid one.
///
/// [invalidPublicKeys] are no encodings of a public key: already
/// `publicKeyFromBytes` must reject them. [degeneratePublicKeys] may also be
/// rejected only by `encapsulate`.
void kemContract(
  String name,
  Kem Function() create, {
  Map<String, Degenerate> invalidPublicKeys = const {},
  Map<String, Degenerate> degeneratePublicKeys = const {},
  Map<String, Degenerate> degenerateCiphertexts = const {},
}) {
  group('Kem contract: $name', () {
    late Kem kem;
    setUp(() => kem = create());

    final kemError = throwsA(isA<KemException>());

    /// First, middle and last byte.
    List<int> positions(int length) => [0, length ~/ 2, length - 1];

    /// Decapsulation of [ciphertext] never yields [secret].
    Future<void> expectNotTheSecret(
      PrivateKey privateKey,
      List<int> ciphertext,
      Uint8List secret,
      String reason,
    ) async {
      try {
        final other = await kem.decapsulate(privateKey, ciphertext);
        expect(other, hasLength(kem.sharedSecretLength), reason: reason);
        expect(other, isNot(secret), reason: reason);
      } on KemException {
        // Explicit rejection.
      }
    }

    test('generated keys have the declared lengths and algorithm, and '
        'differ', () async {
      final a = await kem.generateKeyPair();
      final b = await kem.generateKeyPair();
      expect(a.publicKey.alg, kem.id);
      expect(a.privateKey.alg, kem.id);
      expect(a.publicKey.bytes, hasLength(kem.publicKeyLength));
      expect(a.privateKey.bytes, hasLength(kem.privateKeyLength));
      expect(a.publicKey.bytes, isNot(b.publicKey.bytes));
      expect(a.privateKey.bytes, isNot(b.privateKey.bytes));
    });

    test('round trip through the encoded key and ciphertext', () async {
      final pair = await kem.generateKeyPair();
      final sent = await kem.encapsulate(
        kem.publicKeyFromBytes(pair.publicKey.bytes),
      );
      expect(sent.ciphertext, hasLength(kem.ciphertextLength));
      expect(sent.sharedSecret, hasLength(kem.sharedSecretLength));
      expect(
        await kem.decapsulate(
          kem.privateKeyFromBytes(pair.privateKey.bytes),
          Uint8List.fromList(sent.ciphertext),
        ),
        sent.sharedSecret,
      );
    });

    test('every encapsulation is fresh', () async {
      final pair = await kem.generateKeyPair();
      final a = await kem.encapsulate(pair.publicKey);
      final b = await kem.encapsulate(pair.publicKey);
      expect(a.ciphertext, isNot(b.ciphertext));
      expect(a.sharedSecret, isNot(b.sharedSecret));
    });

    test('wrong key: another private key does not get the secret', () async {
      final pair = await kem.generateKeyPair();
      final other = await kem.generateKeyPair();
      final sent = await kem.encapsulate(pair.publicKey);
      await expectNotTheSecret(
        other.privateKey,
        sent.ciphertext,
        sent.sharedSecret,
        'wrong key',
      );
    });

    test('a modified ciphertext does not yield the secret', () async {
      final pair = await kem.generateKeyPair();
      final sent = await kem.encapsulate(pair.publicKey);
      for (final index in positions(kem.ciphertextLength)) {
        await expectNotTheSecret(
          pair.privateKey,
          flipBit(sent.ciphertext, index),
          sent.sharedSecret,
          'ciphertext byte $index',
        );
      }
    });

    test('a modified public key does not yield the recipient\'s '
        'secret', () async {
      final pair = await kem.generateKeyPair();
      for (final index in positions(kem.publicKeyLength)) {
        try {
          final sent = await kem.encapsulate(
            kem.publicKeyFromBytes(flipBit(pair.publicKey.bytes, index)),
          );
          await expectNotTheSecret(
            pair.privateKey,
            sent.ciphertext,
            sent.sharedSecret,
            'public key byte $index',
          );
        } on KemException {
          // Rejected as an encoding.
        }
      }
    });

    test('deriveKeyPair with label "" is deterministic and uses the seed as '
        'the private key', () async {
      expect(kem.seedLength, kem.privateKeyLength);
      final seed = _pattern(kem.seedLength, 1);
      final first = await kem.deriveKeyPair(seed, '');
      final second = await kem.deriveKeyPair(seed, '');
      expect(first.privateKey.bytes, seed);
      expect(first.publicKey.bytes, second.publicKey.bytes);
      final other = await kem.deriveKeyPair(_pattern(kem.seedLength, 2), '');
      expect(other.publicKey.bytes, isNot(first.publicKey.bytes));
    });

    test('own arguments of the wrong length or label are an '
        'ArgumentError', () async {
      final seed = _pattern(kem.seedLength, 1);
      await expectLater(
        () => kem.deriveKeyPair(seed, 'label'),
        throwsArgumentError,
      );
      final pair = await kem.generateKeyPair();
      final sent = await kem.encapsulate(pair.publicKey);
      for (final delta in [-1, 1]) {
        await expectLater(
          () => kem.decapsulate(
            PrivateKey(kem.id, _pattern(kem.privateKeyLength + delta)),
            sent.ciphertext,
          ),
          throwsArgumentError,
        );
        await expectLater(
          () => kem.deriveKeyPair(_pattern(kem.seedLength + delta), ''),
          throwsArgumentError,
        );
        expect(
          () => kem.privateKeyFromBytes(_pattern(kem.privateKeyLength + delta)),
          throwsArgumentError,
        );
      }
    });

    test('a public key or ciphertext of the wrong length is a '
        'KemException', () async {
      final pair = await kem.generateKeyPair();
      final sent = await kem.encapsulate(pair.publicKey);
      for (final bytes in [
        Uint8List(0),
        pair.publicKey.bytes.sublist(0, kem.publicKeyLength - 1),
        Uint8List.fromList([...pair.publicKey.bytes, 0]),
      ]) {
        expect(() => kem.publicKeyFromBytes(bytes), kemError);
        // A handle built around the bytes does not get through either.
        await expectLater(
          () => kem.encapsulate(PublicKey(kem.id, bytes)),
          kemError,
        );
      }
      for (final bytes in [
        Uint8List(0),
        sent.ciphertext.sublist(0, kem.ciphertextLength - 1),
        Uint8List.fromList([...sent.ciphertext, 0]),
      ]) {
        await expectLater(
          () => kem.decapsulate(pair.privateKey, bytes),
          kemError,
        );
      }
    });

    test('a key of another algorithm: public is a KemException, private an '
        'ArgumentError', () async {
      final pair = await kem.generateKeyPair();
      final sent = await kem.encapsulate(pair.publicKey);
      await expectLater(
        () => kem.encapsulate(PublicKey(_foreignAlg, pair.publicKey.bytes)),
        kemError,
      );
      await expectLater(
        () => kem.decapsulate(
          PrivateKey(_foreignAlg, pair.privateKey.bytes),
          sent.ciphertext,
        ),
        throwsArgumentError,
      );
    });

    test('keys from bytes copy their input', () async {
      final pair = await kem.generateKeyPair();
      final publicBytes = Uint8List.fromList(pair.publicKey.bytes);
      final privateBytes = Uint8List.fromList(pair.privateKey.bytes);
      final publicKey = kem.publicKeyFromBytes(publicBytes);
      final privateKey = kem.privateKeyFromBytes(privateBytes);
      expect(publicKey.alg, kem.id);
      expect(privateKey.alg, kem.id);
      publicBytes[0] ^= 0xff;
      privateBytes[0] ^= 0xff;
      expect(publicKey.bytes, pair.publicKey.bytes);
      expect(privateKey.bytes, pair.privateKey.bytes);
    });

    for (final MapEntry(key: label, value: invalid)
        in invalidPublicKeys.entries) {
      test('invalid public key encoding is rejected: $label', () async {
        final pair = await kem.generateKeyPair();
        final bytes = invalid(Uint8List.fromList(pair.publicKey.bytes));
        expect(bytes, hasLength(kem.publicKeyLength));
        expect(() => kem.publicKeyFromBytes(bytes), kemError);
        await expectLater(
          () => kem.encapsulate(PublicKey(kem.id, bytes)),
          kemError,
        );
      });
    }

    for (final MapEntry(key: label, value: degenerate)
        in degeneratePublicKeys.entries) {
      test('degenerate public key is rejected: $label', () async {
        final pair = await kem.generateKeyPair();
        final bytes = degenerate(Uint8List.fromList(pair.publicKey.bytes));
        expect(bytes, hasLength(kem.publicKeyLength));
        await expectLater(
          () async => kem.encapsulate(kem.publicKeyFromBytes(bytes)),
          kemError,
        );
        await expectLater(
          () => kem.encapsulate(PublicKey(kem.id, bytes)),
          kemError,
        );
      });
    }

    for (final MapEntry(key: label, value: degenerate)
        in degenerateCiphertexts.entries) {
      test('degenerate ciphertext is rejected: $label', () async {
        final pair = await kem.generateKeyPair();
        final sent = await kem.encapsulate(pair.publicKey);
        final bytes = degenerate(Uint8List.fromList(sent.ciphertext));
        expect(bytes, hasLength(kem.ciphertextLength));
        await expectLater(
          () => kem.decapsulate(pair.privateKey, bytes),
          kemError,
        );
      });
    }
  });
}

/// Contract of [Signer] and [Verifier] of one signature algorithm.
///
/// [tamperStride] spaces the flipped signature bytes: every byte by default,
/// a sample for signatures of several kilobytes.
///
/// The known-answer [vectors] require a deterministic signature algorithm.
/// [verifyVectors] are published verification cases: the valid ones must
/// verify, the invalid ones (modified, truncated or extended signatures,
/// invalid encodings, non-canonical S) must be answered with `false` —
/// never with an exception.
void signatureContract(
  String name,
  ({Signer signer, Verifier verifier}) Function() create, {
  List<Ed25519Vector> vectors = const [],
  List<SignatureVerifyVector> verifyVectors = const [],
  int tamperStride = 1,
}) {
  group('Signer/Verifier contract: $name', () {
    late Signer signer;
    late Verifier verifier;
    final message = _pattern(100, 7);

    setUp(() {
      final scheme = create();
      signer = scheme.signer;
      verifier = scheme.verifier;
    });

    test('both halves declare the same algorithm and lengths', () {
      expect(verifier.id, signer.id);
      expect(verifier.publicKeyLength, signer.publicKeyLength);
      expect(verifier.signatureLength, signer.signatureLength);
    });

    test('accepts its own public keys and no other length', () async {
      final pair = await signer.generateKeyPair();
      final bytes = pair.publicKey.bytes;
      expect(verifier.isValidPublicKey(bytes), isTrue);
      expect(verifier.isValidPublicKey(const []), isFalse);
      expect(
        verifier.isValidPublicKey(bytes.sublist(0, bytes.length - 1)),
        isFalse,
      );
      expect(verifier.isValidPublicKey([...bytes, 0]), isFalse);
    });

    test('generated keys have the declared lengths and algorithm', () async {
      final pair = await signer.generateKeyPair();
      expect(pair.publicKey.alg, signer.id);
      expect(pair.privateKey.alg, signer.id);
      expect(pair.publicKey.bytes, hasLength(signer.publicKeyLength));
      expect(pair.privateKey.bytes, hasLength(signer.privateKeyLength));
      final other = await signer.generateKeyPair();
      expect(other.publicKey.bytes, isNot(pair.publicKey.bytes));
    });

    test('round trip: a signature of the declared length verifies', () async {
      final pair = await signer.generateKeyPair();
      for (final msg in [Uint8List(0), _pattern(1), message, _pattern(5000)]) {
        final signature = await signer.sign(pair.privateKey, msg);
        expect(signature, hasLength(signer.signatureLength));
        expect(await verifier.verify(pair.publicKey, msg, signature), isTrue);
      }
    });

    test('verifies with a public key wrapped from bytes', () async {
      final pair = await signer.generateKeyPair();
      final signature = await signer.sign(
        signer.privateKeyFromBytes(pair.privateKey.bytes),
        message,
      );
      final publicKey = verifier.publicKeyFromBytes(pair.publicKey.bytes);
      expect(publicKey.alg, verifier.id);
      expect(await verifier.verify(publicKey, message, signature), isTrue);
    });

    test('wrong key fails', () async {
      final pair = await signer.generateKeyPair();
      final other = await signer.generateKeyPair();
      final signature = await signer.sign(pair.privateKey, message);
      expect(
        await verifier.verify(other.publicKey, message, signature),
        isFalse,
      );
    });

    test('tampered message fails', () async {
      final pair = await signer.generateKeyPair();
      final signature = await signer.sign(pair.privateKey, message);
      for (final index in [0, message.length ~/ 2, message.length - 1]) {
        expect(
          await verifier.verify(
            pair.publicKey,
            flipBit(message, index),
            signature,
          ),
          isFalse,
          reason: 'message byte $index',
        );
      }
      expect(
        await verifier.verify(
          pair.publicKey,
          message.sublist(0, message.length - 1),
          signature,
        ),
        isFalse,
      );
      expect(
        await verifier.verify(pair.publicKey, [...message, 0], signature),
        isFalse,
      );
    });

    test('tampered signature fails', () async {
      final pair = await signer.generateKeyPair();
      final signature = await signer.sign(pair.privateKey, message);
      for (final index in [
        for (var i = 0; i < signature.length; i += tamperStride) i,
        signature.length - 1,
      ]) {
        expect(
          await verifier.verify(
            pair.publicKey,
            message,
            flipBit(signature, index),
          ),
          isFalse,
          reason: 'signature byte $index',
        );
      }
    });

    test('malformed input answers false instead of throwing', () async {
      final pair = await signer.generateKeyPair();
      final signature = await signer.sign(pair.privateKey, message);
      Future<bool> check(PublicKey key, List<int> sig) =>
          verifier.verify(key, message, sig);

      expect(await check(pair.publicKey, const []), isFalse);
      expect(
        await check(pair.publicKey, signature.sublist(0, signature.length - 1)),
        isFalse,
      );
      expect(await check(pair.publicKey, [...signature, 0]), isFalse);
      expect(
        await check(verifier.publicKeyFromBytes(const []), signature),
        isFalse,
      );
      expect(
        await check(
          verifier.publicKeyFromBytes(
            pair.publicKey.bytes.sublist(0, signer.publicKeyLength - 1),
          ),
          signature,
        ),
        isFalse,
      );
      expect(
        await check(
          verifier.publicKeyFromBytes([...pair.publicKey.bytes, 0]),
          signature,
        ),
        isFalse,
      );
      expect(
        await check(PublicKey(_foreignAlg, pair.publicKey.bytes), signature),
        isFalse,
      );
    });

    test('deriveKeyPair with label "" is deterministic and uses the seed as '
        'the private key', () async {
      final seed = _pattern(signer.privateKeyLength, 1);
      final first = await signer.deriveKeyPair(seed, '');
      final second = await signer.deriveKeyPair(seed, '');
      expect(first.privateKey.bytes, seed);
      expect(first.publicKey.bytes, second.publicKey.bytes);
      final signature = await signer.sign(first.privateKey, message);
      expect(
        await verifier.verify(second.publicKey, message, signature),
        isTrue,
      );
    });

    test('deriveKeyPair rejects a non-empty label and a wrong seed '
        'length', () async {
      final seed = _pattern(signer.privateKeyLength, 1);
      expect(() => signer.deriveKeyPair(seed, 'label'), throwsArgumentError);
      for (final delta in [-1, 1]) {
        expect(
          () => signer.deriveKeyPair(
            _pattern(signer.privateKeyLength + delta),
            '',
          ),
          throwsArgumentError,
        );
        expect(
          () => signer.privateKeyFromBytes(
            _pattern(signer.privateKeyLength + delta),
          ),
          throwsArgumentError,
        );
      }
    });

    test('sign rejects a key of another algorithm', () async {
      final pair = await signer.generateKeyPair();
      expect(
        () => signer.sign(
          PrivateKey(_foreignAlg, pair.privateKey.bytes),
          message,
        ),
        throwsArgumentError,
      );
    });

    for (final vector in vectors) {
      test('known answer: ${vector.name}', () async {
        final msg = unhex(vector.message);
        final pair = await signer.deriveKeyPair(unhex(vector.secretKey), '');
        expect(hex(pair.publicKey.bytes), vector.publicKey);
        final signature = await signer.sign(pair.privateKey, msg);
        expect(hex(signature), vector.signature);
        final publicKey = verifier.publicKeyFromBytes(unhex(vector.publicKey));
        expect(
          await verifier.verify(publicKey, msg, unhex(vector.signature)),
          isTrue,
        );
        expect(
          await verifier.verify(publicKey, [
            ...msg,
            0,
          ], unhex(vector.signature)),
          isFalse,
        );
      });
    }

    for (final vector in verifyVectors) {
      test('published verify vector: ${vector.name} is '
          '${vector.valid ? 'accepted' : 'rejected'}', () async {
        expect(
          await verifier.verify(
            verifier.publicKeyFromBytes(unhex(vector.publicKey)),
            unhex(vector.message),
            unhex(vector.signature),
          ),
          vector.valid,
        );
      });
    }
  });
}

/// Contract of [Aead]. [strictLengths] is false for an adapter that does not
/// reject every key or nonce of another length than it declares.
void aeadContract(
  String name,
  Aead Function() create, {
  List<AeadVector> vectors = const [],
  bool strictLengths = true,
}) {
  group('Aead contract: $name', () {
    late Aead aead;
    late Uint8List key;
    late Uint8List nonce;
    final plaintext = _pattern(100, 3);
    final aad = _pattern(20, 200);

    setUp(() {
      aead = create();
      key = _pattern(aead.keyLength, 10);
      nonce = _pattern(aead.nonceLength, 50);
    });

    test('round trip; the output is plaintext length plus the declared tag '
        'length', () async {
      for (final pt in [Uint8List(0), _pattern(1), plaintext, _pattern(4000)]) {
        for (final ad in [Uint8List(0), aad]) {
          final sealed = await aead.seal(key, nonce, pt, ad);
          expect(sealed, hasLength(pt.length + aead.tagLength));
          expect(await aead.open(key, nonce, sealed, ad), pt);
        }
      }
    });

    test('sealing is deterministic and depends on key, nonce and '
        'AAD', () async {
      final sealed = await aead.seal(key, nonce, plaintext, aad);
      expect(await aead.seal(key, nonce, plaintext, aad), sealed);
      expect(
        await aead.seal(flipBit(key, 0), nonce, plaintext, aad),
        isNot(sealed),
      );
      expect(
        await aead.seal(key, flipBit(nonce, 0), plaintext, aad),
        isNot(sealed),
      );
      expect(
        await aead.seal(key, nonce, plaintext, flipBit(aad, 0)),
        isNot(sealed),
      );
    });

    Matcher throwsAuth() => throwsA(isA<AeadAuthenticationException>());

    if (strictLengths) {
      test('a key or nonce of another length is an '
          'ArgumentError', () async {
        final sealed = await aead.seal(key, nonce, plaintext, aad);
        for (final (badKey, badNonce) in [
          (Uint8List(aead.keyLength - 1), nonce),
          (Uint8List(aead.keyLength + 1), nonce),
          (key, Uint8List(aead.nonceLength - 1)),
          (key, Uint8List(aead.nonceLength + 1)),
        ]) {
          final reason = 'key ${badKey.length} B, nonce ${badNonce.length} B';
          await expectLater(
            aead.seal(badKey, badNonce, plaintext, aad),
            throwsArgumentError,
            reason: reason,
          );
          await expectLater(
            aead.open(badKey, badNonce, sealed, aad),
            throwsArgumentError,
            reason: reason,
          );
        }
      });
    }

    test('wrong key fails', () async {
      final sealed = await aead.seal(key, nonce, plaintext, aad);
      for (final index in [0, aead.keyLength - 1]) {
        expect(
          () => aead.open(flipBit(key, index), nonce, sealed, aad),
          throwsAuth(),
        );
      }
    });

    test('tampered ciphertext fails', () async {
      final sealed = await aead.seal(key, nonce, plaintext, aad);
      for (final index in [0, plaintext.length ~/ 2, plaintext.length - 1]) {
        expect(
          () => aead.open(key, nonce, flipBit(sealed, index), aad),
          throwsAuth(),
          reason: 'ciphertext byte $index',
        );
      }
    });

    test('tampered tag fails', () async {
      final sealed = await aead.seal(key, nonce, plaintext, aad);
      for (var i = 0; i < aead.tagLength; i++) {
        expect(
          () =>
              aead.open(key, nonce, flipBit(sealed, plaintext.length + i), aad),
          throwsAuth(),
          reason: 'tag byte $i',
        );
      }
    });

    test('tampered nonce fails', () async {
      final sealed = await aead.seal(key, nonce, plaintext, aad);
      for (final index in [0, aead.nonceLength - 1]) {
        expect(
          () => aead.open(key, flipBit(nonce, index), sealed, aad),
          throwsAuth(),
        );
      }
    });

    test('tampered AAD fails', () async {
      final sealed = await aead.seal(key, nonce, plaintext, aad);
      expect(
        () => aead.open(key, nonce, sealed, flipBit(aad, 0)),
        throwsAuth(),
      );
      expect(() => aead.open(key, nonce, sealed, aad.sublist(1)), throwsAuth());
      expect(() => aead.open(key, nonce, sealed, const []), throwsAuth());
      final withoutAad = await aead.seal(key, nonce, plaintext, const []);
      expect(() => aead.open(key, nonce, withoutAad, aad), throwsAuth());
    });

    test('truncated and too-short input fails', () async {
      final sealed = await aead.seal(key, nonce, plaintext, aad);
      expect(
        () => aead.open(key, nonce, sealed.sublist(0, sealed.length - 1), aad),
        throwsAuth(),
      );
      expect(() => aead.open(key, nonce, sealed.sublist(1), aad), throwsAuth());
      for (final length in [0, 1, aead.tagLength - 1]) {
        expect(
          () => aead.open(key, nonce, Uint8List(length), aad),
          throwsAuth(),
          reason: '$length bytes',
        );
      }
    });

    for (final vector in vectors) {
      test('known answer: ${vector.name}', () async {
        final sealed = unhex(vector.ciphertext + vector.tag);
        Future<Uint8List> open() => aead.open(
          unhex(vector.key),
          unhex(vector.nonce),
          sealed,
          unhex(vector.aad),
        );
        if (!vector.valid) {
          await expectLater(open, throwsAuth());
          return;
        }
        expect(
          hex(
            await aead.seal(
              unhex(vector.key),
              unhex(vector.nonce),
              unhex(vector.plaintext),
              unhex(vector.aad),
            ),
          ),
          vector.ciphertext + vector.tag,
        );
        expect(hex(await open()), vector.plaintext);
      });
    }
  });
}

/// Contract of [Kdf].
void kdfContract(
  String name,
  Kdf Function() create, {
  List<HkdfVector> vectors = const [],
  List<HashVector> hashVectors = const [],
}) {
  group('Kdf contract: $name', () {
    late Kdf kdf;
    final ikm = _pattern(32, 1);
    final salt = _pattern(16, 100);
    final info = _pattern(10, 200);

    setUp(() => kdf = create());

    test('extract and hash return the declared hash length', () async {
      expect(await kdf.extract(salt, ikm), hasLength(kdf.hashLength));
      expect(await kdf.extract(const [], ikm), hasLength(kdf.hashLength));
      expect(await kdf.hash(ikm), hasLength(kdf.hashLength));
      expect(await kdf.hash(const []), hasLength(kdf.hashLength));
    });

    test('expand returns the requested length, shorter outputs are prefixes '
        'of longer ones', () async {
      final prk = await kdf.extract(salt, ikm);
      final h = kdf.hashLength;
      final longest = await kdf.expand(prk, info, 255 * h);
      expect(longest, hasLength(255 * h));
      for (final n in [0, 1, h - 1, h, h + 1, 2 * h, 3 * h + 5]) {
        final out = await kdf.expand(prk, info, n);
        expect(out, hasLength(n));
        expect(out, longest.sublist(0, n), reason: 'length $n');
      }
    });

    test('expand rejects a length above 255 hash lengths', () async {
      final prk = await kdf.extract(salt, ikm);
      expect(
        () => kdf.expand(prk, info, 255 * kdf.hashLength + 1),
        throwsArgumentError,
      );
      expect(() => kdf.expand(prk, info, -1), throwsArgumentError);
    });

    test('deterministic; output depends on salt, ikm and info', () async {
      final prk = await kdf.extract(salt, ikm);
      expect(await kdf.extract(salt, ikm), prk);
      expect(await kdf.extract(flipBit(salt, 0), ikm), isNot(prk));
      expect(await kdf.extract(salt, flipBit(ikm, 0)), isNot(prk));
      final okm = await kdf.expand(prk, info, 48);
      expect(await kdf.expand(prk, info, 48), okm);
      expect(await kdf.expand(prk, flipBit(info, 0), 48), isNot(okm));
      expect(await kdf.expand(prk, const [], 48), isNot(okm));
      expect(await kdf.expand(flipBit(prk, 0), info, 48), isNot(okm));
    });

    test('an empty salt equals a salt of hash-length zero bytes', () async {
      expect(
        await kdf.extract(const [], ikm),
        await kdf.extract(Uint8List(kdf.hashLength), ikm),
      );
    });

    test('derive is extract-then-expand', () async {
      final prk = await kdf.extract(salt, ikm);
      expect(
        await kdf.derive(ikm: ikm, salt: salt, info: info, length: 77),
        await kdf.expand(prk, info, 77),
      );
    });

    for (final vector in vectors) {
      test('known answer: ${vector.name}', () async {
        final prk = await kdf.extract(unhex(vector.salt), unhex(vector.ikm));
        expect(hex(prk), vector.prk, reason: 'PRK');
        final okm = await kdf.expand(
          unhex(vector.prk),
          unhex(vector.info),
          vector.length,
        );
        expect(hex(okm), vector.okm, reason: 'OKM');
        expect(
          hex(
            await kdf.derive(
              ikm: unhex(vector.ikm),
              salt: unhex(vector.salt),
              info: unhex(vector.info),
              length: vector.length,
            ),
          ),
          vector.okm,
        );
      });
    }

    for (final vector in hashVectors) {
      test('hash known answer: ${vector.name}', () async {
        expect(hex(await kdf.hash(vector.message.codeUnits)), vector.digest);
      });
    }
  });
}

/// Contract of [Digest].
void digestContract(
  String name,
  Digest Function() create, {
  List<HashVector> vectors = const [],
}) {
  group('Digest contract: $name', () {
    late Digest digest;
    setUp(() => digest = create());

    test('returns the declared length and is deterministic', () {
      for (final data in [Uint8List(0), _pattern(1), _pattern(1000)]) {
        final out = digest.hash(data);
        expect(out, hasLength(digest.length));
        expect(digest.hash(data), out);
      }
    });

    test('different inputs give different digests', () {
      final data = _pattern(64);
      final out = digest.hash(data);
      expect(digest.hash(flipBit(data, 0)), isNot(out));
      expect(digest.hash(data.sublist(1)), isNot(out));
      expect(digest.hash([...data, 0]), isNot(out));
    });

    for (final vector in vectors) {
      test('known answer: ${vector.name}', () {
        expect(hex(digest.hash(vector.message.codeUnits)), vector.digest);
      });
    }
  });
}

/// Contract of [RandomSource]: length and non-constancy only — a test cannot
/// establish randomness.
void randomSourceContract(String name, RandomSource Function() create) {
  group('RandomSource contract: $name', () {
    late RandomSource random;
    setUp(() => random = create());

    test('returns the requested number of bytes', () {
      for (final count in [0, 1, 12, 32, 1000]) {
        expect(random.bytes(count), hasLength(count));
      }
    });

    test('consecutive draws differ and are not constant', () {
      final a = random.bytes(32);
      final b = random.bytes(32);
      expect(a, isNot(b));
      expect(random.bytes(1000).toSet().length, greaterThan(100));
    });

    test('a draw is a fresh buffer', () {
      final a = random.bytes(16);
      final copy = Uint8List.fromList(a);
      random.bytes(16);
      expect(a, copy);
    });
  });
}
