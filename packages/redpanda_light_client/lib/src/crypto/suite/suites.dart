import '../api/api.dart';

/// The roles the transport layer uses.
final class LinkSuite {
  final SuiteId id;
  final DiffieHellman dh;
  final Aead aead;
  final Kdf kdf;

  const LinkSuite({
    required this.id,
    required this.dh,
    required this.aead,
    required this.kdf,
  });
}

/// The roles the garlic/onion layer uses, plus its fixed packet size.
final class OnionSuite {
  final SuiteId id;
  final DiffieHellman dh;
  final Aead aead;
  final Kdf kdf;

  /// Size of one onion packet in bytes.
  final int cellSize;

  const OnionSuite({
    required this.id,
    required this.dh,
    required this.aead,
    required this.kdf,
    required this.cellSize,
  });
}

/// The roles the end-to-end layer (1:1 ratchet, groups) uses.
final class E2eSuite {
  final SuiteId id;
  final DiffieHellman dh;
  final Aead aead;
  final Kdf kdf;

  const E2eSuite({
    required this.id,
    required this.dh,
    required this.aead,
    required this.kdf,
  });
}

/// One signature algorithm: its signing and verifying half.
final class SignatureScheme {
  final AlgId id;
  final Signer signer;
  final Verifier verifier;

  const SignatureScheme({
    required this.id,
    required this.signer,
    required this.verifier,
  });

  int get publicKeyLength => signer.publicKeyLength;
  int get privateKeyLength => signer.privateKeyLength;
  int get signatureLength => signer.signatureLength;
}
