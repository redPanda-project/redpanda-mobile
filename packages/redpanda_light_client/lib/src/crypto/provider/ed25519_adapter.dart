import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' as c;

import '../api/api.dart';
import 'ed25519_verification.dart';
import 'key_checks.dart';

/// Ed25519 (RFC 8032). Keys and signing over `package:cryptography`, the
/// signature check by [Ed25519Verification]. The private key is the 32-byte
/// seed; signatures are the raw 64 bytes.
final class Ed25519Adapter implements Signer, Verifier {
  Ed25519Adapter(this._random);

  static const AlgId algId = AlgId(0x0201);
  static const int _keyLength = 32;
  static const int _signatureLength = 64;

  final RandomSource _random;
  final c.Ed25519 _ed25519 = c.Ed25519();

  @override
  AlgId get id => algId;

  @override
  int get publicKeyLength => _keyLength;

  @override
  int get privateKeyLength => _keyLength;

  @override
  int get signatureLength => _signatureLength;

  @override
  PublicKey publicKeyFromBytes(List<int> bytes) {
    return PublicKey(algId, Uint8List.fromList(bytes));
  }

  @override
  bool isValidPublicKey(List<int> bytes) =>
      bytes.length == _keyLength &&
      Ed25519Verification.isValidPublicKey(Uint8List.fromList(bytes));

  @override
  PrivateKey privateKeyFromBytes(List<int> bytes) {
    checkLength(bytes, _keyLength, 'Ed25519 seed');
    return PrivateKey(algId, Uint8List.fromList(bytes));
  }

  @override
  Future<CryptoKeyPair> generateKeyPair() {
    return deriveKeyPair(_random.bytes(_keyLength), '');
  }

  @override
  Future<CryptoKeyPair> deriveKeyPair(List<int> seed, String label) async {
    checkDeriveArguments(seed, label, _keyLength, 'Ed25519 seed');
    // Copied before the first await: a caller may reuse its buffer.
    final ownSeed = Uint8List.fromList(seed);
    final keyPair = await _ed25519.newKeyPairFromSeed(ownSeed);
    final publicKey = await keyPair.extractPublicKey();
    return CryptoKeyPair(
      privateKey: PrivateKey(algId, ownSeed),
      publicKey: PublicKey(algId, Uint8List.fromList(publicKey.bytes)),
    );
  }

  @override
  Future<Uint8List> sign(PrivateKey privateKey, List<int> message) async {
    checkAlg(privateKey.alg, algId, 'private key');
    // Copied before the first await: a caller may reuse its buffer.
    final ownMessage = Uint8List.fromList(message);
    final keyPair = await _ed25519.newKeyPairFromSeed(privateKey.bytes);
    final signature = await _ed25519.sign(ownMessage, keyPair: keyPair);
    return Uint8List.fromList(signature.bytes);
  }

  /// Decides by the same rule as the node, see [Ed25519Verification].
  @override
  Future<bool> verify(
    PublicKey publicKey,
    List<int> message,
    List<int> signature,
  ) async {
    if (publicKey.alg != algId ||
        publicKey.bytes.length != _keyLength ||
        signature.length != _signatureLength) {
      return false;
    }
    try {
      // The three copies are taken before the first await.
      return await Ed25519Verification.verify(
        Uint8List.fromList(publicKey.bytes),
        Uint8List.fromList(message),
        Uint8List.fromList(signature),
      );
    } on OutOfMemoryError {
      rethrow;
    } on StackOverflowError {
      rethrow;
    } catch (_) {
      return false;
    }
  }
}
