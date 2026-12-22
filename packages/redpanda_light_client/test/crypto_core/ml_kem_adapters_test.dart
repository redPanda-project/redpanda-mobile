/// What the ML-KEM adapters do beyond the port contract (which
/// `port_contracts_test.dart` runs against them): the random draws, the
/// all-zero check of the hybrid, the modulus boundary and hostile input.
library;

import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' as c;
import 'package:cryptography/dart.dart' as c;
import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/provider/ml_kem1024_adapter.dart';
import 'package:redpanda_light_client/src/crypto/provider/ml_kem1024_x25519_adapter.dart';
import 'package:redpanda_light_client/src/crypto/provider/standard_crypto_provider.dart';
import 'package:test/test.dart';

import 'support/degenerate_kem_keys.dart';
import 'support/hex.dart';
import 'support/test_random_sources.dart';

final Matcher _kemException = throwsA(isA<KemException>());

Future<Uint8List> _x25519Public(List<int> seed) async {
  final pair = await c.X25519().newKeyPairFromSeed(seed);
  return Uint8List.fromList((await pair.extractPublicKey()).bytes);
}

void main() {
  test('the provider resolves 0x0103 and 0x0120', () {
    final provider = StandardCryptoProvider();
    expect(provider.kem(const AlgId(0x0103)), isA<MlKem1024Adapter>());
    expect(provider.kem(const AlgId(0x0120)), isA<MlKem1024X25519Adapter>());
  });

  group('random draws', () {
    test('the provider hands its random source to both KEMs', () async {
      final random = RecordingRandomSource(SeededRandomSource(12));
      final provider = StandardCryptoProvider(random: random);
      for (final (id, seedLength) in [
        (MlKem1024Adapter.algId, 64),
        (MlKem1024X25519Adapter.algId, 32),
      ]) {
        final pair = await provider.kem(id).generateKeyPair();
        expect([for (final d in random.draws) d.length], [seedLength]);
        expect(pair.privateKey.bytes, random.draws.single);
        random.draws.clear();
      }
    });

    test('ML-KEM-1024: 64 bytes d‖z per key pair, 32 bytes m per '
        'encapsulation, none to decapsulate', () async {
      final random = RecordingRandomSource(SeededRandomSource(1));
      final kem = MlKem1024Adapter(random);

      final pair = await kem.generateKeyPair();
      expect([for (final d in random.draws) d.length], [64]);
      expect(pair.privateKey.bytes, random.draws.single);
      random.draws.clear();

      final sent = await kem.encapsulate(pair.publicKey);
      expect([for (final d in random.draws) d.length], [32]);
      final again = await MlKem1024Adapter(
        FixedRandomSource(random.draws),
      ).encapsulate(pair.publicKey);
      expect(again.ciphertext, sent.ciphertext);
      random.draws.clear();

      await kem.decapsulate(pair.privateKey, sent.ciphertext);
      expect(random.draws, isEmpty);
    });

    test('hybrid: 32 bytes per key pair; m, then sk_E per '
        'encapsulation', () async {
      final random = RecordingRandomSource(SeededRandomSource(2));
      final kem = MlKem1024X25519Adapter(random);

      final pair = await kem.generateKeyPair();
      expect([for (final d in random.draws) d.length], [32]);
      expect(pair.privateKey.bytes, random.draws.single);
      random.draws.clear();

      final sent = await kem.encapsulate(pair.publicKey);
      expect([for (final d in random.draws) d.length], [32, 32]);
      final [m, skE] = random.draws;
      // The first draw is the ML-KEM message, the second the X25519 key.
      final mlKem = await MlKem1024Adapter(FixedRandomSource([m])).encapsulate(
        PublicKey(
          MlKem1024Adapter.algId,
          Uint8List.fromList(pair.publicKey.bytes.sublist(0, 1568)),
        ),
      );
      expect(sent.ciphertext.sublist(0, 1568), mlKem.ciphertext);
      expect(sent.ciphertext.sublist(1568), await _x25519Public(skE));
      random.draws.clear();

      await kem.decapsulate(pair.privateKey, sent.ciphertext);
      expect(random.draws, isEmpty);
    });

    test('a source that returns too few bytes is a StateError, so the '
        'library never draws the rest itself', () async {
      for (final kem in <Kem>[
        MlKem1024Adapter(_ShortRandomSource()),
        MlKem1024X25519Adapter(_ShortRandomSource()),
      ]) {
        await expectLater(kem.generateKeyPair(), throwsStateError);
      }
      final pair = await MlKem1024Adapter(
        SeededRandomSource(3),
      ).generateKeyPair();
      await expectLater(
        MlKem1024Adapter(_ShortRandomSource()).encapsulate(pair.publicKey),
        throwsStateError,
      );
    });
  });

  // A caller may wipe or reuse its lists as soon as it holds the future.
  test('hybrid: lists overwritten while a future is pending change '
      'nothing', () async {
    final kem = MlKem1024X25519Adapter(SeededRandomSource(8));
    final original = Uint8List.fromList(List.generate(32, (i) => i + 1));
    final expected = await kem.deriveKeyPair(original, '');

    final seed = Uint8List.fromList(original);
    final derived = kem.deriveKeyPair(seed, '');
    seed.fillRange(0, seed.length, 0);
    final pair = await derived;
    expect(pair.privateKey.bytes, original);
    expect(pair.publicKey.bytes, expected.publicKey.bytes);

    final ek = Uint8List.fromList(expected.publicKey.bytes);
    final encapsulation = kem.encapsulate(PublicKey(kem.id, ek));
    ek.fillRange(0, ek.length, 0);
    final sent = await encapsulation;

    final privateBytes = Uint8List.fromList(original);
    final ciphertext = Uint8List.fromList(sent.ciphertext);
    final decapsulation = kem.decapsulate(
      PrivateKey(kem.id, privateBytes),
      ciphertext,
    );
    privateBytes.fillRange(0, privateBytes.length, 0);
    ciphertext.fillRange(0, ciphertext.length, 0);
    expect(await decapsulation, sent.sharedSecret);
  });

  group('a rejection by the library keeps its cause', () {
    Matcher withCause() => throwsA(
      isA<KemException>()
          .having((e) => e.cause, 'cause', isNotNull)
          .having((e) => '$e', 'toString', contains(', caused by ')),
    );

    test('decapsulating', () {
      expect(
        () => mlKem1024Decapsulate(
          Uint8List(10),
          Uint8List(mlKem1024CiphertextLength),
        ),
        withCause(),
      );
    });

    test('encapsulating', () {
      expect(
        () => mlKem1024Encapsulate(Uint8List(10), SeededRandomSource(9)),
        withCause(),
      );
    });

    test('X25519 of the hybrid', () async {
      final pair = await MlKem1024X25519Adapter(
        SeededRandomSource(9),
      ).generateKeyPair();
      // The adapter takes its X25519 from the library's factory when built.
      final before = c.Cryptography.instance;
      addTearDown(() => c.Cryptography.instance = before);
      c.Cryptography.instance = _FailingX25519Cryptography();
      final kem = MlKem1024X25519Adapter(SeededRandomSource(9));
      await expectLater(kem.encapsulate(pair.publicKey), withCause());
    });

    test('toString does not print the value an error rejected', () {
      final text = KemException(
        'failed',
        cause: ArgumentError.value([222, 173], 'key', 'bad key'),
      ).toString();
      expect(text, 'KemException: failed, caused by ArgumentError: bad key');
    });

    test('toString does not print an error message that is no text', () {
      final text = KemException(
        'failed',
        cause: ArgumentError(Uint8List.fromList([222, 173])),
      ).toString();
      expect(text, 'KemException: failed, caused by ArgumentError');
    });
  });

  group('secret draws are zeroed after use', () {
    void expectZeroed(List<Uint8List> draws) {
      for (final draw in draws) {
        expect(draw, List.filled(draw.length, 0), reason: '${draw.length} B');
      }
    }

    test('the seed, m and sk_E of both adapters', () async {
      for (final (create, keyDraws, encapsulationDraws) in [
        (MlKem1024Adapter.new, 1, 1),
        (MlKem1024X25519Adapter.new, 1, 2),
      ]) {
        final random = _KeepingRandomSource();
        final Kem kem = create(random);
        final pair = await kem.generateKeyPair();
        expect(random.draws, hasLength(keyDraws));
        expectZeroed(random.draws);
        random.draws.clear();

        await kem.encapsulate(pair.publicKey);
        expect(random.draws, hasLength(encapsulationDraws));
        expectZeroed(random.draws);
      }
    });

    test('m of the hybrid, also when drawing sk_E throws', () async {
      final pair = await MlKem1024X25519Adapter(
        SeededRandomSource(10),
      ).generateKeyPair();
      final random = _KeepingRandomSource(limit: 1);
      await expectLater(
        MlKem1024X25519Adapter(random).encapsulate(pair.publicKey),
        throwsStateError,
      );
      expect(random.draws, hasLength(1));
      expectZeroed(random.draws);
    });
  });

  group('hybrid: an all-zero X25519 output', () {
    final kem = MlKem1024X25519Adapter(SeededRandomSource(4));

    // The library answers these points with 32 zero bytes, it does not
    // throw: the rejection is the adapter's own check.
    test('is what the library computes for every listed point', () async {
      final x25519 = c.X25519();
      final own = await x25519.newKeyPairFromSeed(List.filled(32, 7));
      for (final MapEntry(key: name, value: point)
          in smallOrderPoints.entries) {
        final secret = await x25519.sharedSecretKey(
          keyPair: own,
          remotePublicKey: c.SimplePublicKey(
            unhex(point),
            type: c.KeyPairType.x25519,
          ),
        );
        expect(await secret.extractBytes(), List.filled(32, 0), reason: name);
      }
    });

    test('is rejected when encapsulating and when decapsulating', () async {
      final pair = await kem.generateKeyPair();
      final sent = await kem.encapsulate(pair.publicKey);
      final degenerate = throwsA(
        isA<KemException>().having(
          (e) => e.message,
          'message',
          contains('all-zero'),
        ),
      );
      for (final MapEntry(key: name, value: change) in smallOrderTails(
        'X25519',
      ).entries) {
        // publicKeyFromBytes does not compute X25519.
        final ek = kem.publicKeyFromBytes(change(pair.publicKey.bytes));
        await expectLater(kem.encapsulate(ek), degenerate, reason: name);
        await expectLater(
          kem.decapsulate(pair.privateKey, change(sent.ciphertext)),
          degenerate,
          reason: name,
        );
      }
    });
  });

  for (final kem in <Kem>[
    MlKem1024Adapter(SeededRandomSource(5)),
    MlKem1024X25519Adapter(SeededRandomSource(6)),
  ]) {
    group('hostile input, ${kem.id}', () {
      test('coefficient q - 1 is a valid encoding, q is not', () async {
        final ek = (await kem.generateKeyPair()).publicKey.bytes;
        for (final index in [0, 1, 1023]) {
          final accepted = withCoefficient(ek, index, 3328);
          await kem.encapsulate(kem.publicKeyFromBytes(accepted));
          expect(
            () => kem.publicKeyFromBytes(withCoefficient(ek, index, 3329)),
            _kemException,
          );
        }
      });

      test('public keys and ciphertexts of any length are a '
          'KemException', () async {
        final pair = await kem.generateKeyPair();
        for (final length in [0, 1, 32, 1567, 1568, 1599, 1600, 1601, 10000]) {
          final bytes = Uint8List(length);
          if (length != kem.publicKeyLength) {
            expect(() => kem.publicKeyFromBytes(bytes), _kemException);
            await expectLater(
              kem.encapsulate(PublicKey(kem.id, bytes)),
              _kemException,
            );
          }
          if (length != kem.ciphertextLength) {
            await expectLater(
              kem.decapsulate(pair.privateKey, bytes),
              _kemException,
            );
          }
        }
      });

      test('random bytes of the right length never raise an '
          'Error', () async {
        final noise = SeededRandomSource(7);
        final pair = await kem.generateKeyPair();
        for (var i = 0; i < 10; i++) {
          expect(
            () => kem.publicKeyFromBytes(noise.bytes(kem.publicKeyLength)),
            _kemException,
          );
          // Implicit rejection: another secret, no exception.
          expect(
            await kem.decapsulate(
              pair.privateKey,
              noise.bytes(kem.ciphertextLength),
            ),
            hasLength(32),
          );
        }
      });
    });
  }
}

class _ShortRandomSource implements RandomSource {
  @override
  Uint8List bytes(int count) => Uint8List(count ~/ 2);
}

/// Keeps the very lists it hands out, to see what the caller leaves in them.
/// Throws once [limit] draws have been taken.
class _KeepingRandomSource implements RandomSource {
  _KeepingRandomSource({this.limit = 100});

  final int limit;
  final List<Uint8List> draws = [];
  final SeededRandomSource _inner = SeededRandomSource(11);

  @override
  Uint8List bytes(int count) {
    if (draws.length == limit) throw StateError('no more randomness');
    final out = _inner.bytes(count);
    draws.add(out);
    return out;
  }
}

class _FailingX25519Cryptography extends c.DartCryptography {
  @override
  c.X25519 x25519() => _FailingX25519();
}

class _FailingX25519 extends c.DartX25519 {
  @override
  Future<c.SecretKey> sharedSecretKey({
    required c.KeyPair keyPair,
    required c.PublicKey remotePublicKey,
  }) async => throw StateError('broken X25519');
}
