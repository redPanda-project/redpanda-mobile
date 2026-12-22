import 'package:meta/meta.dart';

import '../api/api.dart';
import 'registry_rows.dart';
import 'standard_suites.dart';
import 'suites.dart';

/// The suites and signature schemes of this build: registry rows resolved
/// against a [CryptoProvider] (MS-CA spec §8).
///
/// Everything is resolved in the constructor, so a row that names an
/// algorithm the provider lacks fails at start-up, not at first use.
final class SuiteRegistry {
  /// Builds the registry from [suites], [algorithms] and [signatureSets].
  ///
  /// Algorithm rows are addressed by the pair (id, role), so one id may name
  /// algorithms of different roles.
  ///
  /// Throws [UnknownCryptoIdException] when a row names an algorithm that has
  /// no algorithm row of the right role or that [provider] does not implement,
  /// and [ArgumentError] for a duplicate (id, role) pair, suite id or set
  /// name, a suite id whose high byte contradicts its row's layer, a key
  /// agreement that is neither DH nor KEM, a KEM on an onion or e2e row
  /// (only LINK suites take one), an onion row without cell size, or a
  /// test-only suite (`0xFF00`–`0xFFFF`): this constructor always rejects
  /// those (spec §2.3).
  SuiteRegistry({
    required CryptoProvider provider,
    required List<AlgorithmRow> algorithms,
    required List<SuiteRow> suites,
    required List<SignatureSetRow> signatureSets,
  }) : this._(
         provider: provider,
         algorithms: algorithms,
         suites: suites,
         signatureSets: signatureSets,
         allowTestSuites: false,
       );

  /// Like the default constructor, but accepts test-only suites
  /// (`0xFF00`–`0xFFFF`), which carry no layer in their id. For the
  /// conformance test that registers a fake suite; the import rule keeps it
  /// out of shipped code.
  @visibleForTesting
  SuiteRegistry.withTestSuites({
    required CryptoProvider provider,
    required List<AlgorithmRow> algorithms,
    required List<SuiteRow> suites,
    required List<SignatureSetRow> signatureSets,
  }) : this._(
         provider: provider,
         algorithms: algorithms,
         suites: suites,
         signatureSets: signatureSets,
         allowTestSuites: true,
       );

  SuiteRegistry._({
    required this.provider,
    required List<AlgorithmRow> algorithms,
    required List<SuiteRow> suites,
    required List<SignatureSetRow> signatureSets,
    required bool allowTestSuites,
  }) : algorithmRows = List.unmodifiable(algorithms),
       suiteRows = List.unmodifiable(suites),
       signatureSetRows = List.unmodifiable(signatureSets) {
    final rows = <(AlgId, AlgorithmRole)>{};
    for (final row in algorithms) {
      if (!rows.add((row.id, row.role))) {
        throw ArgumentError(
          'duplicate ${row.role.name} algorithm row ${row.id}',
        );
      }
      // Rows that no suite has to name are resolved here; DH, AEAD and KDF
      // adapters are resolved through the suites below.
      switch (row.role) {
        case AlgorithmRole.sig:
          _schemes[row.id] = SignatureScheme(
            id: row.id,
            signer: provider.signer(row.id),
            verifier: provider.verifier(row.id),
          );
        case AlgorithmRole.kem:
          provider.kem(row.id);
        case AlgorithmRole.hash:
          provider.digest(row.id);
        case AlgorithmRole.dh:
        case AlgorithmRole.aead:
        case AlgorithmRole.kdf:
          break;
      }
    }

    void requireRole(AlgId id, AlgorithmRole role, String where) {
      if (!rows.contains((id, role))) {
        throw UnknownCryptoIdException(
          '$where names $id, which is no ${role.name} algorithm row',
        );
      }
    }

    for (final row in suites) {
      final where = 'suite ${row.id} (${row.name})';
      if (_layers.containsKey(row.id)) {
        throw ArgumentError('duplicate suite row ${row.id}');
      }
      if (row.id.isTestOnly) {
        if (!allowTestSuites) {
          throw ArgumentError('$where is test-only');
        }
      } else if (row.id.layer != row.layer) {
        throw ArgumentError('$where is not a ${row.layer.name} id');
      }
      final role = row.keyAgreementRole;
      if (role != AlgorithmRole.dh && role != AlgorithmRole.kem) {
        throw ArgumentError('$where: ${role.name} is no key agreement');
      }
      if (role == AlgorithmRole.kem && row.layer != Layer.link) {
        throw ArgumentError(
          '$where: only a LINK suite takes a KEM, '
          'a ${row.layer.name} suite takes a DiffieHellman',
        );
      }
      requireRole(row.keyAgreement, role, where);
      requireRole(row.aead, AlgorithmRole.aead, where);
      requireRole(row.kdf, AlgorithmRole.kdf, where);
      final aead = provider.aead(row.aead);
      final kdf = provider.kdf(row.kdf);
      _layers[row.id] = row.layer;
      if (role == AlgorithmRole.kem) {
        _link[row.id] = LinkSuite.overKem(
          id: row.id,
          kem: provider.kem(row.keyAgreement),
          aead: aead,
          kdf: kdf,
        );
        continue;
      }
      final dh = provider.diffieHellman(row.keyAgreement);
      switch (row.layer) {
        case Layer.link:
          _link[row.id] = LinkSuite(id: row.id, dh: dh, aead: aead, kdf: kdf);
        case Layer.onion:
          final cellSize = row.cellSize;
          if (cellSize == null) {
            throw ArgumentError('$where has no cell size');
          }
          _onion[row.id] = OnionSuite(
            id: row.id,
            dh: dh,
            aead: aead,
            kdf: kdf,
            cellSize: cellSize,
          );
        case Layer.e2e:
          _e2e[row.id] = E2eSuite(id: row.id, dh: dh, aead: aead, kdf: kdf);
      }
    }

    for (final row in signatureSets) {
      if (_signatureSets.containsKey(row.name)) {
        throw ArgumentError('duplicate signature set ${row.name}');
      }
      _signatureSets[row.name] = List.unmodifiable([
        for (final id in row.algorithms)
          _schemes[id] ??
              (throw UnknownCryptoIdException(
                'signature set ${row.name} names $id, '
                'which is no sig algorithm row',
              )),
      ]);
    }
  }

  /// The registry of the rows in [StandardSuites].
  factory SuiteRegistry.standard(CryptoProvider provider) => SuiteRegistry(
    provider: provider,
    algorithms: StandardSuites.algorithms,
    suites: StandardSuites.suites,
    signatureSets: StandardSuites.signatureSets,
  );

  /// The provider every suite and signature scheme of this registry was
  /// resolved against. Its [CryptoProvider.random] is the source their key
  /// generation draws from.
  final CryptoProvider provider;

  /// The rows this registry was built from, for conformance and mirror
  /// tests.
  final List<AlgorithmRow> algorithmRows;
  final List<SuiteRow> suiteRows;
  final List<SignatureSetRow> signatureSetRows;

  final Map<SuiteId, Layer> _layers = {};
  final Map<SuiteId, LinkSuite> _link = {};
  final Map<SuiteId, OnionSuite> _onion = {};
  final Map<SuiteId, E2eSuite> _e2e = {};
  final Map<AlgId, SignatureScheme> _schemes = {};
  final Map<String, List<SignatureScheme>> _signatureSets = {};

  LinkSuite link(SuiteId id) => _find(_link, id, 'LINK suite');

  OnionSuite onion(SuiteId id) => _find(_onion, id, 'ONION suite');

  E2eSuite e2e(SuiteId id) => _find(_e2e, id, 'E2E suite');

  /// The ids of the suites this build ships for [layer], in registry order.
  List<SuiteId> shipped(Layer layer) => [
    for (final entry in _layers.entries)
      if (entry.value == layer) entry.key,
  ];

  /// The scheme of one signature algorithm.
  SignatureScheme signatureScheme(AlgId id) =>
      _find(_schemes, id, 'signature algorithm');

  /// The schemes of the signature set called [name] (for example `S-C`), in
  /// registry order.
  List<SignatureScheme> signatureSet(String name) =>
      _find(_signatureSets, name, 'signature set');

  static V _find<K, V>(Map<K, V> map, K key, String what) {
    final value = map[key];
    if (value == null) {
      throw UnknownCryptoIdException('no $what with id $key');
    }
    return value;
  }
}
