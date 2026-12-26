import '../api/api.dart';

/// What an algorithm does (MS-CA spec §1 "Role"). A `hash` row names a plain
/// hash; the hash of a suite is that of its KDF row.
enum AlgorithmRole { dh, sig, aead, kdf, kem, hash }

/// How a signature scheme puts its signature on the wire. `raw`: the one
/// algorithm signs the message as given and the signature travels without
/// framing. The composite signatures of the signature sets (MS-CA spec §2.4)
/// are not rows of this kind, see `SignatureSet`.
enum SignatureEncoding { raw }

/// A use of a hash that no suite chooses (MS-CA spec §3.3, §8.2); the
/// registry names one algorithm for each. The names are the keys of
/// `values.fixedPurpose` in `crypto-registry.json`.
enum FixedPurpose {
  fingerprint,
  proofOfWork,
  negativeCache,
  updateDigest,
  nodeSeedExpansion,
}

/// An id as `crypto-registry.json` writes it: `0xNNNN`, four upper-case hex
/// digits.
String _id(List<int> bytes) =>
    '0x${((bytes[0] << 8) | bytes[1]).toRadixString(16).toUpperCase().padLeft(4, '0')}';

/// One row of the algorithm table (MS-CA spec §2.2): an id with its sizes in
/// bytes. A size that does not apply to the role is null.
final class AlgorithmRow {
  final AlgId id;
  final String name;
  final AlgorithmRole role;
  final int? publicKeyLength;
  final int? privateKeyLength;

  /// Length of the seed `deriveKeyPair` takes (dh, sig and kem rows).
  final int? seedLength;

  /// Length of what `Kem.encapsulate` puts on the wire (kem rows).
  final int? ciphertextLength;
  final int? sharedSecretLength;
  final int? signatureLength;
  final int? keyLength;
  final int? nonceLength;
  final int? tagLength;
  final int? hashLength;

  /// The most bytes one `Kdf.expand` call returns (kdf rows).
  final int? maxExpandLength;

  const AlgorithmRow({
    required this.id,
    required this.name,
    required this.role,
    this.publicKeyLength,
    this.privateKeyLength,
    this.seedLength,
    this.ciphertextLength,
    this.sharedSecretLength,
    this.signatureLength,
    this.keyLength,
    this.nonceLength,
    this.tagLength,
    this.hashLength,
    this.maxExpandLength,
  });

  /// The row in the shape of an `algorithms` entry of `crypto-registry.json`
  /// (the registry `redpandaj` generates; vendored under
  /// `crypto-registry/`), which `registry_mirror_test.dart` compares it
  /// with. Lengths that do not apply are left out.
  Map<String, Object> toJson() => {
    'id': _id(id.toBytes()),
    'name': name,
    'role': role.name.toUpperCase(),
    'lengths': <String, int>{
      'publicKey': ?publicKeyLength,
      'privateKey': ?privateKeyLength,
      'seed': ?seedLength,
      'ciphertext': ?ciphertextLength,
      'sharedSecret': ?sharedSecretLength,
      'signature': ?signatureLength,
      'key': ?keyLength,
      'nonce': ?nonceLength,
      'tag': ?tagLength,
      'hash': ?hashLength,
      'maxExpand': ?maxExpandLength,
    },
  };
}

/// One row of the suite table (MS-CA spec §2.3): the algorithms one layer
/// uses, plus the cell size for the onion layer.
final class SuiteRow {
  final SuiteId id;
  final String name;
  final Layer layer;

  /// The key agreement: one raw Diffie-Hellman or one KEM, as
  /// [keyAgreementRole] says.
  final AlgId keyAgreement;

  /// The role of the [keyAgreement] row: [AlgorithmRole.dh] or
  /// [AlgorithmRole.kem]. [keyAgreement] alone does not tell, since an id may
  /// name algorithms of different roles.
  final AlgorithmRole keyAgreementRole;
  final AlgId aead;
  final AlgId kdf;

  /// Fixed packet size in bytes; set for [Layer.onion] rows only.
  final int? cellSize;

  const SuiteRow({
    required this.id,
    required this.name,
    required this.layer,
    required this.keyAgreement,
    this.keyAgreementRole = AlgorithmRole.dh,
    required this.aead,
    required this.kdf,
    this.cellSize,
  });

  /// The row in the shape of a `suites` entry, see [AlgorithmRow.toJson].
  Map<String, Object> toJson() => {
    'id': _id(id.toBytes()),
    'name': name,
    'layer': layer.name.toUpperCase(),
    'keyAgreement': <String, Object>{
      'role': keyAgreementRole.name.toUpperCase(),
      'algorithms': [_id(keyAgreement.toBytes())],
    },
    'aead': _id(aead.toBytes()),
    'kdf': _id(kdf.toBytes()),
    'sizes': <String, int>{'cellSize': ?cellSize},
  };
}

/// One root profile (`values.rootProfiles` of the registry, MS-CA spec §7): the
/// algorithms a root signs with, ascending by id.
final class RootProfileRow {
  /// The profile id inside signed policies and updates.
  final int id;
  final String name;
  final List<AlgId> algorithms;

  const RootProfileRow({
    required this.id,
    required this.name,
    required this.algorithms,
  });

  /// Ids above `0x7FFF` are testnet profiles, outside the rotation.
  bool get testnet => id > 0x7FFF;

  /// The entry of `values.rootProfiles` under [name], see
  /// [AlgorithmRow.toJson].
  Map<String, Object> toJson() => {
    'id': _id([id >> 8, id & 0xff]),
    'algorithms': [for (final id in algorithms) _id(id.toBytes())],
    'use': testnet ? 'testnet' : 'rotation',
  };
}

/// One raw signature scheme of protocol 23 (`signatureSchemes` of the
/// registry): the algorithm an identity signs with, over the message as given.
/// Not one of the signature sets (`values.signatureSets`), which have the
/// same names in part.
final class SignatureSchemeRow {
  final String name;
  final List<AlgId> algorithms;
  final SignatureEncoding signatureEncoding;

  const SignatureSchemeRow({
    required this.name,
    required this.algorithms,
    this.signatureEncoding = SignatureEncoding.raw,
  });

  /// The row in the shape of a `signatureSchemes` entry, see
  /// [AlgorithmRow.toJson].
  Map<String, Object> toJson() => {
    'name': name,
    'algorithms': [for (final id in algorithms) _id(id.toBytes())],
    'signatureEncoding': signatureEncoding.name,
  };
}
