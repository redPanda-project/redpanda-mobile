import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';

/// The node identity of this light client (MS03): a dual keypair with strict
/// key separation, mirroring the backend `NodeId`.
///
/// - **Signing**: Ed25519 — identity (KademliaId is derived from the verify
///   key) and signatures.
/// - **Encryption**: X25519 — the node's long-term garlic hop key, an
///   ONION-layer key (`crypto.onion.dh`). The TCP v23 link does not use it:
///   its session keys come from ephemeral keys of the LINK suite.
///
/// Public export (sent as `SEND_PUBLIC_KEY` payload):
/// `[32 verifyKey][32 encryptionPubKey]` = 64 bytes.
class KeyPair {
  /// Length of the verify key at the start of the public export (32).
  static int get verifyKeyLength => crypto.signatures.publicKeyLength;

  /// Public export length: 32-byte Ed25519 verify key + 32-byte X25519
  /// garlic hop key (onion layer).
  static int get publicKeyLength =>
      verifyKeyLength + crypto.onion.dh.publicKeyLength;

  /// The signing key pair; its private key is the 32-byte seed.
  final CryptoKeyPair signing;

  /// The garlic hop key pair (onion layer).
  final CryptoKeyPair encryption;

  KeyPair({required this.signing, required this.encryption});

  /// Generates a new random identity.
  ///
  /// No HashCash grinding: the server only enforces the proof-of-work for
  /// full-node identities, not for light clients, and the light-client
  /// identity is ephemeral (regenerated per app run).
  static Future<KeyPair> generate() async {
    final signing = await crypto.signatures.signer.generateKeyPair();
    final encryption = await crypto.onion.dh.generateKeyPair();
    return KeyPair(signing: signing, encryption: encryption);
  }

  /// The 32-byte Ed25519 verify key (identity).
  Uint8List get verifyKeyBytes => signing.publicKey.bytes;

  /// The 64-byte public export `[verifyKey][encryptionPubKey]`.
  Uint8List get publicKeyBytes {
    final out = Uint8List(publicKeyLength);
    out.setRange(0, verifyKeyLength, signing.publicKey.bytes);
    out.setRange(verifyKeyLength, publicKeyLength, encryption.publicKey.bytes);
    return out;
  }
}
