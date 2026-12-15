import 'dart:typed_data';

import 'ids.dart';

/// A public key as an opaque handle: the algorithm it belongs to plus its
/// encoded bytes (MS-CA spec §8).
///
/// Protocol code obtains handles from a port (`publicKeyFromBytes`,
/// `generateKeyPair`, `deriveKeyPair`), not by naming an [AlgId].
///
/// The constructor does not copy: whoever constructs a handle (the adapters
/// in `provider/`, which copy what they are given) must not keep a
/// modifiable reference to the list. Holders cannot change the key:
/// [bytes] is an unmodifiable view.
final class PublicKey {
  final AlgId alg;
  final Uint8List _bytes;

  const PublicKey(this.alg, Uint8List bytes) : _bytes = bytes;

  /// The encoded key as an unmodifiable view (no copy). Writing to it
  /// throws [UnsupportedError]; copy it (`Uint8List.fromList`) to get a
  /// list of your own.
  Uint8List get bytes => _bytes.asUnmodifiableView();

  @override
  String toString() => 'PublicKey($alg, ${_bytes.length} bytes)';
}

/// A private key as an opaque handle: the algorithm it belongs to plus its
/// encoded bytes. [toString] never prints the bytes.
///
/// Like [PublicKey]: the constructor does not copy, and [bytes] is an
/// unmodifiable view.
final class PrivateKey {
  final AlgId alg;
  final Uint8List _bytes;

  const PrivateKey(this.alg, Uint8List bytes) : _bytes = bytes;

  /// The encoded key as an unmodifiable view (no copy).
  Uint8List get bytes => _bytes.asUnmodifiableView();

  @override
  String toString() => 'PrivateKey($alg, ${_bytes.length} bytes)';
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
