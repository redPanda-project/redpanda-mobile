import 'dart:typed_data';

import 'package:pqcrypto/pqcrypto.dart' as pq;

import '../api/api.dart';
import 'key_checks.dart';
import 'ml_kem1024_adapter.dart' show drawExactly, wipe;

/// ML-DSA-87 (FIPS 204), pure, external interface, empty context, over
/// `package:pqcrypto`. Domain separation is the caller's prefix in the
/// message, not a FIPS 204 context.
///
/// The private key is the 32-byte seed `ξ` and nothing else: the expanded
/// signing key is derived from it for every signature. All randomness comes
/// from the injected [RandomSource] (one 32-byte draw per key pair, one
/// 32-byte `rnd` per signature, which is hedged); the library is never left
/// to draw its own.
final class MlDsa87Adapter implements Signer, Verifier {
  MlDsa87Adapter(this._random);

  static const AlgId algId = AlgId(0x0203);
  static const int _publicKeyLength = 2592;
  static const int _seedLength = 32;
  static const int _signatureLength = 4627;
  static const int _randomizerLength = 32;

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
    checkLength(bytes, _seedLength, 'ML-DSA-87 seed');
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
    checkDeriveArguments(seed, label, _seedLength, 'ML-DSA-87 seed');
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
    checkLength(privateKey.bytes, _seedLength, 'ML-DSA-87 seed');
    final copy = Uint8List.fromList(message);
    final rnd = drawExactly(_random, _randomizerLength);
    final (_, expanded) = _expand(privateKey.bytes);
    try {
      return pq.MlDsa.sign(
        expanded,
        copy,
        pq.DilithiumParams.mlDsa87,
        rnd: rnd,
      );
    } finally {
      wipe(expanded);
      wipe(rnd);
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
      return pq.MlDsa.verify(
        Uint8List.fromList(publicKey.bytes),
        Uint8List.fromList(message),
        Uint8List.fromList(signature),
        pq.DilithiumParams.mlDsa87,
      );
    } on OutOfMemoryError {
      // Passed on if they get this far. The library catches while unpacking
      // and answers `false` itself, so a `false` can also stem from a shortage
      // of resources: do not record it as lasting proof of an invalid
      // signature.
      rethrow;
    } on StackOverflowError {
      rethrow;
    } catch (_) {
      return false;
    }
  }

  /// `ML-DSA.KeyGen_internal(ξ)`: the public key and the expanded signing key.
  static (Uint8List, Uint8List) _expand(List<int> seed) {
    final copy = Uint8List.fromList(seed);
    try {
      return pq.MlDsa.generateKeyPairSeeded(pq.DilithiumParams.mlDsa87, copy);
    } finally {
      wipe(copy);
    }
  }
}
