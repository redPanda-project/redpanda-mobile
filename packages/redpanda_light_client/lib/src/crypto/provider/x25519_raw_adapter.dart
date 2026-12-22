import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' as c;

import '../api/api.dart';
import 'key_checks.dart';

/// Raw X25519 Diffie-Hellman (RFC 7748) over `package:cryptography`.
final class X25519RawAdapter implements DiffieHellman {
  X25519RawAdapter(this._random);

  static const AlgId algId = AlgId(0x0181);
  static const int _keyLength = 32;

  final RandomSource _random;
  final c.X25519 _x25519 = c.X25519();

  @override
  AlgId get id => algId;

  @override
  int get publicKeyLength => _keyLength;

  @override
  int get privateKeyLength => _keyLength;

  @override
  int get sharedSecretLength => _keyLength;

  @override
  PublicKey publicKeyFromBytes(List<int> bytes) {
    checkLength(bytes, _keyLength, 'X25519 public key');
    return PublicKey(algId, Uint8List.fromList(bytes));
  }

  @override
  PrivateKey privateKeyFromBytes(List<int> bytes) {
    checkLength(bytes, _keyLength, 'X25519 private key');
    return PrivateKey(algId, Uint8List.fromList(bytes));
  }

  @override
  Future<CryptoKeyPair> generateKeyPair() {
    return deriveKeyPair(_random.bytes(_keyLength), '');
  }

  @override
  Future<CryptoKeyPair> deriveKeyPair(List<int> seed, String label) async {
    checkDeriveArguments(seed, label, _keyLength, 'X25519 private key');
    // Copied before the first await: a caller may reuse its buffer.
    final ownSeed = Uint8List.fromList(seed);
    final keyPair = await _x25519.newKeyPairFromSeed(ownSeed);
    final publicKey = await keyPair.extractPublicKey();
    return CryptoKeyPair(
      privateKey: PrivateKey(algId, ownSeed),
      publicKey: PublicKey(algId, Uint8List.fromList(publicKey.bytes)),
    );
  }

  @override
  Future<Uint8List> agree(
    PrivateKey privateKey,
    PublicKey peerPublicKey,
  ) async {
    checkAlg(privateKey.alg, algId, 'private key');
    checkAlg(peerPublicKey.alg, algId, 'public key');
    final keyPair = await _x25519.newKeyPairFromSeed(privateKey.bytes);
    final shared = await _x25519.sharedSecretKey(
      keyPair: keyPair,
      remotePublicKey: c.SimplePublicKey(
        peerPublicKey.bytes,
        type: c.KeyPairType.x25519,
      ),
    );
    return Uint8List.fromList(await shared.extractBytes());
  }
}
