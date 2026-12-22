import '../api/api.dart';
import 'registry_rows.dart';

/// Dart mirror of the registry in `redpandaj`
/// (`im.redpanda.crypto.suite.StandardSuites`, MS-CA spec §2): pure data,
/// only the rows Dart implements. A registered row need not be used on the
/// wire yet.
///
/// `test/crypto_core/registry_mirror_test.dart` compares these rows with the
/// vendored `crypto-registry/crypto-registry.json` that `redpandaj`
/// generates; a change here without the same change there turns it red.
///
/// The id constants here must not be referenced by protocol code (spec
/// §8.2); it gets suites from the registry and the composition root.
abstract final class StandardSuites {
  // Algorithm ids (spec §2.2).
  static const AlgId mlKem1024X25519 = AlgId(0x0120);
  static const AlgId x25519Raw = AlgId(0x0181);
  static const AlgId ed25519 = AlgId(0x0201);
  static const AlgId aes256Gcm = AlgId(0x0301);
  static const AlgId hkdfSha256 = AlgId(0x0401);

  // Suite ids (spec §2.3).

  /// The protocol-23 link: raw X25519, AES-256-GCM, HKDF-SHA-256.
  ///
  /// It has its own row `0x0100` L-P23 and is not `0x0101` L-C1, which is
  /// defined with the X25519 DHKEM: a suite id is never redefined. L-C1 and
  /// `0x0102` L-C2 stay reserved and are not shipped; protocol 24 uses
  /// `0x0111` L-H1 and `0x0112` L-H2 over the hybrid KEM, which the registry
  /// lists (phase 2) but Dart does not implement yet.
  static const SuiteId linkP23 = SuiteId(0x0100);
  static const SuiteId onionC1 = SuiteId(0x0201);
  static const SuiteId e2eC1 = SuiteId(0x0301);

  /// Name of the signature set of today's direct identities.
  static const String signatureSetC = 'S-C';

  static const List<AlgorithmRow> algorithms = [
    AlgorithmRow(
      id: mlKem1024X25519,
      name: 'RP-MLKEM1024-X25519 (named hybrid KEM, ML-KEM-1024 + raw X25519)',
      role: AlgorithmRole.kem,
      publicKeyLength: 1600,
      privateKeyLength: 32,
      seedLength: 32,
      ciphertextLength: 1600,
      sharedSecretLength: 32,
    ),
    AlgorithmRow(
      id: x25519Raw,
      name: 'X25519 Diffie-Hellman (raw, RFC 7748)',
      role: AlgorithmRole.dh,
      publicKeyLength: 32,
      privateKeyLength: 32,
      seedLength: 32,
      sharedSecretLength: 32,
    ),
    AlgorithmRow(
      id: ed25519,
      name: 'Ed25519 (RFC 8032)',
      role: AlgorithmRole.sig,
      publicKeyLength: 32,
      privateKeyLength: 32,
      seedLength: 32,
      signatureLength: 64,
    ),
    AlgorithmRow(
      id: aes256Gcm,
      name: 'AES-256-GCM',
      role: AlgorithmRole.aead,
      keyLength: 32,
      nonceLength: 12,
      tagLength: 16,
    ),
    AlgorithmRow(
      id: hkdfSha256,
      name: "HKDF-SHA-256 (RFC 5869; SHA-256 is the suite's hash)",
      role: AlgorithmRole.kdf,
      hashLength: 32,
      maxExpandLength: 8160,
    ),
  ];

  static const List<SuiteRow> suites = [
    SuiteRow(
      id: linkP23,
      name: 'L-P23',
      layer: Layer.link,
      keyAgreement: x25519Raw,
      aead: aes256Gcm,
      kdf: hkdfSha256,
    ),
    SuiteRow(
      id: onionC1,
      name: 'O-C1',
      layer: Layer.onion,
      keyAgreement: x25519Raw,
      aead: aes256Gcm,
      kdf: hkdfSha256,
      cellSize: 2048,
    ),
    SuiteRow(
      id: e2eC1,
      name: 'E-C1',
      layer: Layer.e2e,
      keyAgreement: x25519Raw,
      aead: aes256Gcm,
      kdf: hkdfSha256,
    ),
  ];

  static const List<SignatureSetRow> signatureSets = [
    SignatureSetRow(name: signatureSetC, algorithms: [ed25519]),
  ];
}
