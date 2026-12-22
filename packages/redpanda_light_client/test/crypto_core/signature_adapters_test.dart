/// ML-DSA-87 and SLH-DSA-SHA2-256s adapters: draws, keys and every kind of
/// input a peer can send to `verify`, which answers `false` and never throws.
///
/// No test here makes an SLH-DSA signature (seconds in Dart); the signature
/// under attack is a committed one, see `support/signature_fixtures.dart`.
library;

import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/provider/ed25519_adapter.dart';
import 'package:redpanda_light_client/src/crypto/provider/ml_dsa87_adapter.dart';
import 'package:redpanda_light_client/src/crypto/provider/secure_random_source.dart';
import 'package:redpanda_light_client/src/crypto/provider/slh_dsa_sha2_256s_adapter.dart';
import 'package:redpanda_light_client/src/crypto/provider/standard_crypto_provider.dart';
import 'package:test/test.dart';

import 'support/signature_fixtures.dart';
import 'support/test_random_sources.dart';

// Regions of an ML-DSA-87 signature: c̃, z (7 polynomials), then the hints:
// 75 positions and one cumulative count for each of 8 polynomials.
const int _zStart = 64;
const int _hintStart = 64 + 7 * 640;
const int _omega = 75;
const int _countStart = _hintStart + _omega;
const int _mlDsaLength = 4627;

// Regions of an SLH-DSA-SHA2-256s signature: R, FORS, hypertree.
const int _forsStart = 32;
const int _hypertreeStart = 32 + 22 * 15 * 32;
const int _slhDsaLength = 29792;

Uint8List _flip(Uint8List bytes, int index) =>
    Uint8List.fromList(bytes)..[index] ^= 0x01;

Uint8List _set(Uint8List bytes, int index, int value) =>
    Uint8List.fromList(bytes)..[index] = value;

/// Every way of getting the lengths, the key or the message wrong.
void _hostileInput(Verifier Function() create, BcSignature Function() get) {
  late Verifier verifier;
  late BcSignature good;
  late PublicKey key;

  setUp(() {
    verifier = create();
    good = get();
    key = verifier.publicKeyFromBytes(good.publicKey);
  });

  Future<bool> check({
    PublicKey? publicKey,
    List<int>? message,
    List<int>? signature,
  }) => verifier.verify(
    publicKey ?? key,
    message ?? good.message,
    signature ?? good.signature,
  );

  test('the unchanged signature verifies', () async {
    expect(await check(), isTrue);
  });

  // A caller may wipe or reuse its lists as soon as it holds the future.
  test('lists overwritten while verify is pending change nothing', () async {
    final publicKey = Uint8List.fromList(good.publicKey);
    final message = Uint8List.fromList(good.message);
    final signature = Uint8List.fromList(good.signature);
    final pending = verifier.verify(
      PublicKey(verifier.id, publicKey),
      message,
      signature,
    );
    for (final list in [publicKey, message, signature]) {
      list.fillRange(0, list.length, 0);
    }
    expect(await pending, isTrue);
  });

  test('signatures of another length are false', () async {
    final signature = good.signature;
    for (final wrong in [
      <int>[],
      signature.sublist(0, 1),
      signature.sublist(0, signature.length - 1),
      [...signature, 0],
      Uint8List(1 << 22),
    ]) {
      expect(await check(signature: wrong), isFalse, reason: '${wrong.length}');
    }
  });

  test('public keys of another length are false', () async {
    final bytes = good.publicKey;
    for (final wrong in [
      <int>[],
      bytes.sublist(0, bytes.length - 1),
      [...bytes, 0],
      Uint8List(1 << 22),
    ]) {
      final publicKey = verifier.publicKeyFromBytes(wrong);
      expect(
        await check(publicKey: publicKey),
        isFalse,
        reason: '${wrong.length}',
      );
    }
  });

  test('a wrong key, an empty or changed message are false', () async {
    for (final index in [0, good.publicKey.length - 1]) {
      final other = PublicKey(verifier.id, _flip(good.publicKey, index));
      expect(await check(publicKey: other), isFalse);
    }
    expect(await check(message: const []), isFalse);
    expect(await check(message: _flip(good.message, 0)), isFalse);
    expect(await check(message: [...good.message, 0]), isFalse);
  });

  test('a key of another algorithm is false, with the right bytes or its '
      'own', () async {
    final ed25519 = await Ed25519Adapter(
      SecureRandomSource(),
    ).generateKeyPair();
    expect(await check(publicKey: ed25519.publicKey), isFalse);
    expect(
      await check(publicKey: PublicKey(const AlgId(0x0201), good.publicKey)),
      isFalse,
    );
    expect(
      await check(publicKey: PublicKey(verifier.id, ed25519.publicKey.bytes)),
      isFalse,
    );
  });

  test('a signature of all zero or all one bytes is false', () async {
    for (final value in [0x00, 0xff]) {
      final filled = Uint8List(good.signature.length)
        ..fillRange(0, good.signature.length, value);
      expect(await check(signature: filled), isFalse);
      expect(
        await check(
          publicKey: PublicKey(
            verifier.id,
            Uint8List(good.publicKey.length)
              ..fillRange(0, good.publicKey.length, value),
          ),
        ),
        isFalse,
      );
    }
  });
}

/// The signing side's own arguments: the caller's errors.
void _ownArguments(Signer Function(RandomSource) create, int seedLength) {
  test('a private key or seed of another length or algorithm is an '
      'ArgumentError, and nothing is drawn', () async {
    final random = RecordingRandomSource(SeededRandomSource(1));
    final signer = create(random);
    for (final length in [0, seedLength - 1, seedLength + 1]) {
      expect(
        () => signer.privateKeyFromBytes(Uint8List(length)),
        throwsArgumentError,
      );
      await expectLater(
        signer.sign(PrivateKey(signer.id, Uint8List(length)), const [1]),
        throwsArgumentError,
      );
      await expectLater(
        signer.deriveKeyPair(Uint8List(length), ''),
        throwsArgumentError,
      );
    }
    await expectLater(
      signer.sign(
        PrivateKey(const AlgId(0x0201), Uint8List(seedLength)),
        const [1],
      ),
      throwsArgumentError,
    );
    await expectLater(
      signer.deriveKeyPair(Uint8List(seedLength), 'x'),
      throwsArgumentError,
    );
    expect(random.draws, isEmpty);
  });

  test('generateKeyPair draws one seed, before the first await, and keeps a '
      'copy of it', () async {
    final random = RecordingRandomSource(SeededRandomSource(2));
    final signer = create(random);
    final future = signer.generateKeyPair();
    expect(random.draws.map((d) => d.length), [seedLength]);
    final pair = await future;
    expect(random.draws, hasLength(1));
    expect(pair.privateKey.bytes, random.draws.single);
  });
}

void main() {
  test('the provider hands its random source to both signers', () async {
    final random = RecordingRandomSource(SeededRandomSource(4));
    final provider = StandardCryptoProvider(random: random);
    for (final (id, seedLength) in [
      (MlDsa87Adapter.algId, 32),
      (SlhDsaSha2256sAdapter.algId, 96),
    ]) {
      final pair = await provider.signer(id).generateKeyPair();
      expect(random.draws.map((d) => d.length), [seedLength]);
      expect(pair.privateKey.bytes, random.draws.single);
      random.draws.clear();
    }
  });

  group('ML-DSA-87', () {
    MlDsa87Adapter adapter([RandomSource? random]) =>
        MlDsa87Adapter(random ?? SecureRandomSource());
    BcSignature fixture() => bcSignatures('ML-DSA-87').first;

    _hostileInput(adapter, fixture);
    _ownArguments(adapter, 32);

    test('every signature draws one 32-byte rnd, before the first await; the '
        'message is copied', () async {
      final random = RecordingRandomSource(SeededRandomSource(3));
      final signer = adapter(random);
      final privateKey = signer.privateKeyFromBytes(fixture().seed);
      final message = Uint8List.fromList([1, 2, 3]);
      final future = signer.sign(privateKey, message);
      expect(random.draws.map((d) => d.length), [32]);
      message[0] = 9;
      final signature = await future;
      final publicKey = PublicKey(signer.id, fixture().publicKey);
      expect(await signer.verify(publicKey, [1, 2, 3], signature), isTrue);
      // Hedged: the same message again gives another signature.
      expect(await signer.sign(privateKey, [1, 2, 3]), isNot(signature));
      expect(random.draws.map((d) => d.length), [32, 32]);
    });

    group('a signature changed in', () {
      late Uint8List signature;
      late List<int> counts;

      setUp(() {
        signature = fixture().signature;
        counts = signature.sublist(_countStart);
        expect(signature, hasLength(_mlDsaLength));
      });

      Future<bool> check(Uint8List changed) {
        expect(changed, isNot(signature), reason: 'the change must change');
        return adapter().verify(
          PublicKey(MlDsa87Adapter.algId, fixture().publicKey),
          fixture().message,
          changed,
        );
      }

      test('c̃ or z is false', () async {
        for (final index in [
          0,
          _zStart - 1,
          _zStart,
          (_zStart + _hintStart) ~/ 2,
          _hintStart - 1,
        ]) {
          expect(
            await check(_flip(signature, index)),
            isFalse,
            reason: '$index',
          );
        }
      });

      // The following encodings are invalid by FIPS 204 HintBitUnpack. The
      // first two keep the set of hints, so a lenient decoder accepts them.
      test('the order of two hints is false', () async {
        var start = 0;
        final end = counts.firstWhere((count) {
          if (count - start >= 2) return true;
          start = count;
          return false;
        });
        expect(end - start, greaterThanOrEqualTo(2));
        final swapped = Uint8List.fromList(signature)
          ..[_hintStart + start] = signature[_hintStart + start + 1]
          ..[_hintStart + start + 1] = signature[_hintStart + start];
        expect(await check(swapped), isFalse);
      });

      test('non-zero padding after the hints is false', () async {
        expect(counts.last, lessThan(_omega));
        expect(
          await check(_set(signature, _hintStart + counts.last, 1)),
          isFalse,
        );
        expect(await check(_set(signature, _countStart - 1, 255)), isFalse);
      });

      test('a repeated hint is false', () async {
        expect(counts.first, greaterThanOrEqualTo(2));
        expect(
          await check(_set(signature, _hintStart + 1, signature[_hintStart])),
          isFalse,
        );
      });

      test('a count that goes back or exceeds 75 is false', () async {
        expect(counts.first, greaterThan(0));
        expect(await check(_set(signature, _countStart + 1, 0)), isFalse);
        for (var i = 0; i < 8; i++) {
          for (final count in [_omega + 1, 255]) {
            expect(
              await check(_set(signature, _countStart + i, count)),
              isFalse,
            );
          }
        }
      });
    });
  });

  group('SLH-DSA-SHA2-256s', () {
    SlhDsaSha2256sAdapter adapter([RandomSource? random]) =>
        SlhDsaSha2256sAdapter(random ?? SecureRandomSource());
    BcSignature fixture() => bcSignatures('SLH-DSA-SHA2-256s').single;

    test('declares 64-byte public keys, 96-byte seeds and 29792-byte '
        'signatures', () {
      expect(adapter().publicKeyLength, 64);
      expect(adapter().privateKeyLength, 96);
      expect(adapter().signatureLength, _slhDsaLength);
    });

    _hostileInput(adapter, fixture);
    _ownArguments(adapter, 96);

    test(
      'a changed R, FORS signature or hypertree signature is false',
      () async {
        final good = fixture();
        expect(good.signature, hasLength(_slhDsaLength));
        final key = PublicKey(SlhDsaSha2256sAdapter.algId, good.publicKey);
        for (final index in [
          0,
          _forsStart - 1,
          _forsStart,
          (_forsStart + _hypertreeStart) ~/ 2,
          _hypertreeStart - 1,
          _hypertreeStart,
          (_hypertreeStart + _slhDsaLength) ~/ 2,
          _slhDsaLength - 1,
        ]) {
          expect(
            await adapter().verify(
              key,
              good.message,
              _flip(good.signature, index),
            ),
            isFalse,
            reason: 'byte $index',
          );
        }
      },
    );
  });
}
