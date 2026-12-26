import 'dart:typed_data';

import 'package:pqcrypto/pqcrypto.dart' as pq;

import '../api/api.dart';
import 'key_checks.dart';
import 'ml_kem1024_adapter.dart' show drawExactly, wipe;

/// SLH-DSA-SHA2-256s (FIPS 205), pure, external interface, empty context,
/// over `package:pqcrypto`. Domain separation is the caller's prefix in the
/// message, not a FIPS 205 context.
///
/// The private key is the 96-byte seed `SK.seed ‖ SK.prf ‖ PK.seed` and
/// nothing else: `PK.root` is computed from it whenever the key is used. All
/// randomness comes from the injected [RandomSource] (one 96-byte draw per
/// key pair, one 32-byte `opt_rand` per signature); the library is never left
/// to draw its own.
///
/// **Cost.** A signature takes seconds in Dart and a key derivation a good
/// part of one, both on the calling isolate despite the futures. Verification
/// takes milliseconds.
final class SlhDsaSha2256sAdapter implements Signer, Verifier {
  SlhDsaSha2256sAdapter(this._random);

  static const AlgId algId = AlgId(0x0210);
  static const int _n = 32;
  static const int _publicKeyLength = 2 * _n;
  static const int _seedLength = 3 * _n;
  static const int _signatureLength = 29792;

  final RandomSource _random;

  @override
  AlgId get id => algId;

  @override
  int get publicKeyLength => _publicKeyLength;

  @override
  int get privateKeyLength => _seedLength;

  @override
  int get signatureLength => _signatureLength;

  @override
  PublicKey publicKeyFromBytes(List<int> bytes) {
    return PublicKey(algId, Uint8List.fromList(bytes));
  }

  @override
  bool isValidPublicKey(List<int> bytes) => bytes.length == _publicKeyLength;

  @override
  PrivateKey privateKeyFromBytes(List<int> bytes) {
    checkLength(bytes, _seedLength, 'SLH-DSA-SHA2-256s seed');
    return PrivateKey(algId, Uint8List.fromList(bytes));
  }

  @override
  Future<CryptoKeyPair> generateKeyPair() async {
    final seed = drawExactly(_random, _seedLength);
    try {
      return await deriveKeyPair(seed, '');
    } finally {
      wipe(seed);
    }
  }

  @override
  Future<CryptoKeyPair> deriveKeyPair(List<int> seed, String label) async {
    checkDeriveArguments(seed, label, _seedLength, 'SLH-DSA-SHA2-256s seed');
    final privateKey = Uint8List.fromList(seed);
    final (publicKey, expanded) = _expand(privateKey);
    wipe(expanded);
    return CryptoKeyPair(
      privateKey: PrivateKey(algId, privateKey),
      publicKey: PublicKey(algId, publicKey),
    );
  }

  @override
  Future<Uint8List> sign(PrivateKey privateKey, List<int> message) async {
    checkAlg(privateKey.alg, algId, 'private key');
    checkLength(privateKey.bytes, _seedLength, 'SLH-DSA-SHA2-256s seed');
    final copy = Uint8List.fromList(message);
    final optRand = drawExactly(_random, _n);
    final (_, expanded) = _expand(privateKey.bytes);
    try {
      return pq.SlhDsa.sign(
        expanded,
        copy,
        pq.SlhDsaParams.sha2256s,
        additionalRandomness: optRand,
        // The library refuses the "s" parameter sets without this opt-in.
        allowSlowSigning: true,
      );
    } finally {
      wipe(expanded);
      wipe(optRand);
    }
  }

  @override
  Future<bool> verify(
    PublicKey publicKey,
    List<int> message,
    List<int> signature,
  ) async {
    if (publicKey.alg != algId ||
        publicKey.bytes.length != _publicKeyLength ||
        signature.length != _signatureLength) {
      return false;
    }
    try {
      return pq.SlhDsa.verify(
        Uint8List.fromList(publicKey.bytes),
        Uint8List.fromList(message),
        Uint8List.fromList(signature),
        pq.SlhDsaParams.sha2256s,
      );
    } on OutOfMemoryError {
      // Passed on if they get this far. The library catches
      // within the verification and answers `false` itself, so a `false` can
      // also stem from a shortage of resources: do not record it as lasting
      // proof of an invalid signature.
      rethrow;
    } on StackOverflowError {
      rethrow;
    } catch (_) {
      return false;
    }
  }

  /// `slh_keygen_internal(SK.seed, SK.prf, PK.seed)`: the public key and the
  /// expanded secret key.
  static (Uint8List, Uint8List) _expand(List<int> seed) {
    final parts = [
      for (var i = 0; i < 3; i++)
        Uint8List.fromList(seed.sublist(i * _n, (i + 1) * _n)),
    ];
    try {
      return pq.SlhDsa.generateKeyPairSeeded(
        pq.SlhDsaParams.sha2256s,
        parts[0],
        parts[1],
        parts[2],
      );
    } finally {
      parts.forEach(wipe);
    }
  }
}
