import '../api/api.dart';
import 'limits.dart';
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
  static const AlgId mlDsa87 = AlgId(0x0203);
  static const AlgId slhDsaSha2256s = AlgId(0x0210);
  static const AlgId aes256Gcm = AlgId(0x0301);
  static const AlgId chaCha20Poly1305 = AlgId(0x0302);
  static const AlgId hkdfSha256 = AlgId(0x0401);
  static const AlgId hkdfSha512 = AlgId(0x0402);
  static const AlgId sha256 = AlgId(0x0501);
  static const AlgId sha512 = AlgId(0x0502);

  // Suite ids (spec §2.3).

  /// The protocol-23 link: raw X25519, AES-256-GCM, HKDF-SHA-256.
  ///
  /// It has its own row `0x0100` L-P23 and is not `0x0101` L-C1, which is
  /// defined with the X25519 DHKEM: a suite id is never redefined. L-C1 and
  /// `0x0102` L-C2 stay reserved and are not shipped; protocol 24 uses
  /// [linkH1] and [linkH2] over the hybrid KEM, registered but not yet used
  /// on the wire.
  static const SuiteId linkP23 = SuiteId(0x0100);
  static const SuiteId linkH1 = SuiteId(0x0111);
  static const SuiteId linkH2 = SuiteId(0x0112);
  static const SuiteId onionC1 = SuiteId(0x0201);
  static const SuiteId onionC2 = SuiteId(0x0202);
  static const SuiteId e2eC1 = SuiteId(0x0301);

  /// Name of the raw signature scheme of today's direct identities.
  static const String signatureSchemeC = 'S-C';

  /// Names of the signature sets. Schemes and sets are separate namespaces:
  /// the set [signatureSetC] has the member of the scheme [signatureSchemeC]
  /// and the same name, but signs `rp-sig-v1` bytes.
  static const String signatureSetC = 'S-C';
  static const String signatureSetH = 'S-H';

  /// Name of the node anchor set (spec §3.1).
  static const String anchorSetNodeV1 = 'anchor-node-v1';

  /// Key bundle limits and lifetimes (`values.limits` and `values.lifetimes`
  /// of the registry).
  static final BundleLimits bundleLimits = BundleLimits(
    maxSignedBundleBytes: 57344,
    maxLifetimeSeconds: 30 * _day,
    notAfterToleranceSeconds: _day,
    renewAfterSeconds: 15 * _day,
    powNonceLength: 8,
    powLeadingZeroBits: 8,
    maxKemKeys: 8,
    maxSigKeys: 8,
    maxAnchorSigs: 8,
    maxSuites: 16,
    bundleCacheEntries: 256,
    tombstoneEntries: 65536,
    negativeCacheEntries: 4096,
    negativeCacheSeconds: 600,
    fetchesPerConnectionAndDay: 256,
  );
  static const int _day = 24 * 60 * 60;

  /// Longest lifetime of a return path of protocol 24.
  static const int returnPathMaxLifetimeSeconds = _day;

  /// Policy size and list limits (`values.limits` of the registry).
  static final PolicyLimits policyLimits = PolicyLimits(
    maxSignedPolicyBytes: 40960,
    maxRules: 64,
    maxSigSets: 8,
    maxSigSetAlgorithms: 8,
  );

  /// DHT record sizes of protocol 24 (`values.limits` of the registry).
  static final DhtRecordLimits dhtRecordLimits = DhtRecordLimits(
    channelRecordBytes: 1024,
    mailboxRecordBytes: 256,
  );

  /// Handshake limits and deadline (`values.limits` and `values.lifetimes` of
  /// the registry).
  static final HandshakeLimits handshakeLimits = HandshakeLimits(
    identityMaxBytes: 65536,
    verifyMaxBytes: 65536,
    offerMaxBytes: 49152,
    alertMaxBytes: 49152,
    messageMaxBytes: 4096,
    deadlineSeconds: 10,
  );

  /// The root profiles (`values.rootProfiles` of the registry).
  static const List<RootProfileRow> rootProfiles = [
    RootProfileRow(
      id: 0x0001,
      name: 'root-v1',
      algorithms: [ed25519, slhDsaSha2256s],
    ),
    RootProfileRow(
      id: 0x8001,
      name: 'root-testnet',
      algorithms: [ed25519, slhDsaSha2256s],
    ),
  ];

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
      id: mlDsa87,
      name: 'ML-DSA-87 (FIPS 204)',
      role: AlgorithmRole.sig,
      publicKeyLength: 2592,
      privateKeyLength: 32,
      seedLength: 32,
      signatureLength: 4627,
    ),
    AlgorithmRow(
      id: slhDsaSha2256s,
      name: 'SLH-DSA-SHA2-256s (FIPS 205)',
      role: AlgorithmRole.sig,
      publicKeyLength: 64,
      privateKeyLength: 96,
      seedLength: 96,
      signatureLength: 29792,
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
      id: chaCha20Poly1305,
      name: 'ChaCha20-Poly1305 (RFC 8439)',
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
    AlgorithmRow(
      id: hkdfSha512,
      name: "HKDF-SHA-512 (RFC 5869; SHA-512 is the suite's hash)",
      role: AlgorithmRole.kdf,
      hashLength: 64,
      maxExpandLength: 16320,
    ),
    AlgorithmRow(
      id: sha256,
      name: 'SHA-256 (FIPS 180-4)',
      role: AlgorithmRole.hash,
      hashLength: 32,
    ),
    AlgorithmRow(
      id: sha512,
      name: 'SHA-512 (FIPS 180-4)',
      role: AlgorithmRole.hash,
      hashLength: 64,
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
      id: linkH1,
      name: 'L-H1',
      layer: Layer.link,
      keyAgreement: mlKem1024X25519,
      keyAgreementRole: AlgorithmRole.kem,
      aead: aes256Gcm,
      kdf: hkdfSha512,
    ),
    SuiteRow(
      id: linkH2,
      name: 'L-H2',
      layer: Layer.link,
      keyAgreement: mlKem1024X25519,
      keyAgreementRole: AlgorithmRole.kem,
      aead: chaCha20Poly1305,
      kdf: hkdfSha512,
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
      id: onionC2,
      name: 'O-C2',
      layer: Layer.onion,
      keyAgreement: x25519Raw,
      aead: chaCha20Poly1305,
      kdf: hkdfSha512,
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

  /// The raw signature schemes of protocol 23 (`signatureSchemes` of the
  /// registry).
  static const List<SignatureSchemeRow> signatureSchemes = [
    SignatureSchemeRow(name: signatureSchemeC, algorithms: [ed25519]),
  ];

  /// The signature sets with the `rp-sig-v1` encoding
  /// (`values.signatureSets` of the registry), members ascending by id.
  static const Map<String, List<AlgId>> signatureSets = {
    signatureSetC: [ed25519],
    signatureSetH: [ed25519, mlDsa87],
  };

  /// The anchor sets (`values.anchorSets` of the registry).
  static const Map<String, List<AlgId>> anchorSets = {
    anchorSetNodeV1: [ed25519, mlDsa87, slhDsaSha2256s],
  };

  /// The hash of each fixed purpose (`values.fixedPurpose` of the registry).
  static const Map<FixedPurpose, AlgId> fixedPurpose = {
    FixedPurpose.fingerprint: sha256,
    FixedPurpose.proofOfWork: sha256,
    FixedPurpose.negativeCache: sha256,
    FixedPurpose.updateDigest: sha512,
    FixedPurpose.nodeSeedExpansion: sha256,
  };
}
