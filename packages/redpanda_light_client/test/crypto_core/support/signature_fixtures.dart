import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/api/api.dart';

import 'hex.dart';

/// One key and signature (empty context) made by BouncyCastle, see
/// `../vectors/bc/README.md`.
typedef BcSignature = ({
  bool deterministic,
  Uint8List seed,
  Uint8List publicKey,
  Uint8List message,
  Uint8List signature,
});

/// The committed BouncyCastle signatures of the algorithm called [alg]
/// (`ML-DSA-87` or `SLH-DSA-SHA2-256s`).
///
/// Tests that need *a valid signature* of SLH-DSA take it from here: one
/// signature takes seconds in Dart.
List<BcSignature> bcSignatures(String alg) {
  final file =
      jsonDecode(
            File(
              'test/crypto_core/vectors/bc/signatures-bc.json',
            ).readAsStringSync(),
          )
          as Map<String, dynamic>;
  return [
    for (final c in (file['cases'] as List).cast<Map<String, dynamic>>())
      if (c['alg'] == alg)
        (
          deterministic: c['deterministic'] as bool,
          seed: unhex(c['seed'] as String),
          publicKey: unhex(c['pk'] as String),
          message: unhex(c['msg'] as String),
          signature: base64Decode(c['sigBase64'] as String),
        ),
  ];
}

/// The key derivation and the signature contract of [signer] and [verifier]
/// on a committed signature instead of a fresh one: for SLH-DSA.
Future<bool> fixtureRoundTrip(
  Signer signer,
  Verifier verifier,
  BcSignature fixture,
) async {
  final pair = await signer.deriveKeyPair(fixture.seed, '');
  if (hex(pair.publicKey.bytes) != hex(fixture.publicKey)) return false;
  return verifier.verify(
    verifier.publicKeyFromBytes(pair.publicKey.bytes),
    fixture.message,
    fixture.signature,
  );
}
