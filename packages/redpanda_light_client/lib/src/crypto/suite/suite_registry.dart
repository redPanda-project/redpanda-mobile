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
  /// Throws [UnknownCryptoIdError] when a row names an algorithm that has no
  /// algorithm row of the right role or that [provider] does not implement,
  /// and [ArgumentError] for a duplicate id, a suite id whose high byte
  /// contradicts its row's layer, an onion row without cell size, or a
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
    final roles = <AlgId, AlgorithmRole>{};
    for (final row in algorithms) {
      if (roles.containsKey(row.id)) {
        throw ArgumentError('duplicate algorithm row ${row.id}');
      }
      roles[row.id] = row.role;
      if (row.role == AlgorithmRole.sig) {
        _schemes[row.id] = SignatureScheme(
          id: row.id,
          signer: provider.signer(row.id),
          verifier: provider.verifier(row.id),
        );
      }
    }

    void requireRole(AlgId id, AlgorithmRole role, String where) {
      if (roles[id] != role) {
        throw UnknownCryptoIdError(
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
      requireRole(row.keyAgreement, AlgorithmRole.dh, where);
      requireRole(row.aead, AlgorithmRole.aead, where);
      requireRole(row.kdf, AlgorithmRole.kdf, where);
      final dh = provider.diffieHellman(row.keyAgreement);
      final aead = provider.aead(row.aead);
      final kdf = provider.kdf(row.kdf);
      _layers[row.id] = row.layer;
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
              (throw UnknownCryptoIdError(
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
      throw UnknownCryptoIdError('no $what with id $key');
    }
    return value;
  }
}
