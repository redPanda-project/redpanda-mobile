import 'dart:typed_data';

import 'ids.dart';

/// A public key as an opaque handle: the algorithm it belongs to plus its
/// encoded bytes (MS-CA spec §8).
///
/// Protocol code obtains handles from a port (`publicKeyFromBytes`,
/// `generateKeyPair`, `deriveKeyPair`), not by naming an [AlgId].
final class PublicKey {
  final AlgId alg;
  final Uint8List bytes;

  const PublicKey(this.alg, this.bytes);

  @override
  String toString() => 'PublicKey($alg, ${bytes.length} bytes)';
}

/// A private key as an opaque handle: the algorithm it belongs to plus its
/// encoded bytes. [toString] never prints the bytes.
final class PrivateKey {
  final AlgId alg;
  final Uint8List bytes;

  const PrivateKey(this.alg, this.bytes);

  @override
  String toString() => 'PrivateKey($alg, ${bytes.length} bytes)';
}

/// A private key with its public key.
///
/// Named `CryptoKeyPair` because `KeyPair` is the client identity model
/// (`models/key_pair.dart`).
final class CryptoKeyPair {
  final PrivateKey privateKey;
  final PublicKey publicKey;

  const CryptoKeyPair({required this.privateKey, required this.publicKey});
}
