import '../api/api.dart';

/// What an algorithm does (MS-CA spec §1 "Role"). `hash` has no row of its
/// own: the KDF row is also the suite's hash.
enum AlgorithmRole { dh, sig, aead, kdf }

int _u16(List<int> bytes) => (bytes[0] << 8) | bytes[1];

/// One row of the algorithm table (MS-CA spec §2.2): an id with its sizes in
/// bytes. A size that does not apply to the role is null.
final class AlgorithmRow {
  final AlgId id;
  final String name;
  final AlgorithmRole role;
  final int? publicKeyLength;
  final int? privateKeyLength;
  final int? sharedSecretLength;
  final int? signatureLength;
  final int? keyLength;
  final int? nonceLength;
  final int? tagLength;
  final int? hashLength;

  const AlgorithmRow({
    required this.id,
    required this.name,
    required this.role,
    this.publicKeyLength,
    this.privateKeyLength,
    this.sharedSecretLength,
    this.signatureLength,
    this.keyLength,
    this.nonceLength,
    this.tagLength,
    this.hashLength,
  });

  /// Plain-data view for the registry mirror test, which today compares
  /// with literals written out in the test; a later step compares with a
  /// vendored copy of `crypto-registry.json` (not produced yet). Ids are
  /// numbers; sizes that do not apply are left out.
  Map<String, Object> toJson() => {
    'id': _u16(id.toBytes()),
    'name': name,
    'role': role.name,
    'publicKeyLength': ?publicKeyLength,
    'privateKeyLength': ?privateKeyLength,
    'sharedSecretLength': ?sharedSecretLength,
    'signatureLength': ?signatureLength,
    'keyLength': ?keyLength,
    'nonceLength': ?nonceLength,
    'tagLength': ?tagLength,
    'hashLength': ?hashLength,
  };
}

/// One row of the suite table (MS-CA spec §2.3): the algorithms one layer
/// uses, plus the cell size for the onion layer.
final class SuiteRow {
  final SuiteId id;
  final String name;
  final Layer layer;
  final AlgId keyAgreement;
  final AlgId aead;
  final AlgId kdf;

  /// Fixed packet size in bytes; set for [Layer.onion] rows only.
  final int? cellSize;

  const SuiteRow({
    required this.id,
    required this.name,
    required this.layer,
    required this.keyAgreement,
    required this.aead,
    required this.kdf,
    this.cellSize,
  });

  /// Plain-data view, see [AlgorithmRow.toJson].
  Map<String, Object> toJson() => {
    'id': _u16(id.toBytes()),
    'name': name,
    'layer': layer.name,
    'keyAgreement': _u16(keyAgreement.toBytes()),
    'aead': _u16(aead.toBytes()),
    'kdf': _u16(kdf.toBytes()),
    'cellSize': ?cellSize,
  };
}

/// One signature set (MS-CA spec §2.3): the algorithms an identity signs
/// with, always all of them.
final class SignatureSetRow {
  final String name;
  final List<AlgId> algorithms;

  const SignatureSetRow({required this.name, required this.algorithms});

  /// Plain-data view, see [AlgorithmRow.toJson].
  Map<String, Object> toJson() => {
    'name': name,
    'algorithms': [for (final id in algorithms) _u16(id.toBytes())],
  };
}
