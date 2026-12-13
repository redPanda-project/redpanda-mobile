import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' as c;

import '../api/api.dart';
import 'key_checks.dart';

/// Ed25519 (RFC 8032) over `package:cryptography`. The private key is the
/// 32-byte seed; signatures are the raw 64 bytes.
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
    final keyPair = await _ed25519.newKeyPairFromSeed(seed);
    final publicKey = await keyPair.extractPublicKey();
    return CryptoKeyPair(
      privateKey: PrivateKey(algId, Uint8List.fromList(seed)),
      publicKey: PublicKey(algId, Uint8List.fromList(publicKey.bytes)),
    );
  }

  @override
  Future<Uint8List> sign(PrivateKey privateKey, List<int> message) async {
    checkAlg(privateKey.alg, algId, 'private key');
    final keyPair = await _ed25519.newKeyPairFromSeed(privateKey.bytes);
    final signature = await _ed25519.sign(message, keyPair: keyPair);
    return Uint8List.fromList(signature.bytes);
  }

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
      return await _ed25519.verify(
        message,
        signature: c.Signature(
          signature,
          publicKey: c.SimplePublicKey(
            publicKey.bytes,
            type: c.KeyPairType.ed25519,
          ),
        ),
      );
    } catch (_) {
      return false;
    }
  }
}
