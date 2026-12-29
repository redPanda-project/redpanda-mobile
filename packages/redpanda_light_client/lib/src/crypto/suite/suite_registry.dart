import 'package:meta/meta.dart';

import '../api/api.dart';
import 'limits.dart';
import 'registry_rows.dart';
import 'signature_set.dart';
import 'standard_suites.dart';
import 'suites.dart';

/// The suites, signature schemes and signature sets of this build: registry rows resolved
/// against a [CryptoProvider] (MS-CA spec §8).
///
/// Every algorithm row, suite row and fixed purpose is resolved in the
/// constructor, so one that names an algorithm the provider lacks fails at
/// start-up, not at first use.
final class SuiteRegistry {
  /// Builds the registry from [suites], [algorithms], [signatureSchemes],
  /// [signatureSets], [anchorSets] and [fixedPurpose].
  ///
  /// Algorithm rows are addressed by the pair (id, role), so one id may name
  /// algorithms of different roles.
  ///
  /// A registry that cannot be built is a programming error: the constructor
  /// throws [ArgumentError] when a row names an algorithm that has no
  /// algorithm row of the right role or that [provider] does not implement,
  /// for a duplicate (id, role) pair, suite id, scheme name or set name (one
  /// name space for signature and anchor sets), a suite id whose
  /// high byte contradicts its row's layer, a key agreement that is neither DH
  /// nor KEM, a KEM on an onion or e2e row (only LINK suites take one), an
  /// onion row without cell size, a signature scheme that is empty or names an
  /// algorithm twice, a signature or anchor set that is empty or does not name
  /// its algorithms once each in ascending id order, a fixed purpose whose algorithm has no hash row, or a
  /// test-only suite (`0xFF00`–`0xFFFF`): this
  /// constructor always rejects those (spec §2.3).
  /// [UnknownCryptoIdException] is left to the lookups.
  SuiteRegistry({
    required CryptoProvider provider,
    required List<AlgorithmRow> algorithms,
    required List<SuiteRow> suites,
    required List<SignatureSchemeRow> signatureSchemes,
    Map<String, List<AlgId>> signatureSets = const {},
    Map<String, List<AlgId>> anchorSets = const {},
    Map<FixedPurpose, AlgId> fixedPurpose = const {},
    BundleLimits? bundleLimits,
    PolicyLimits? policyLimits,
    HandshakeLimits? handshakeLimits,
    DhtRecordLimits? dhtRecordLimits,
    List<RootProfileRow> rootProfiles = const [],
  }) : this._(
         provider: provider,
         algorithms: algorithms,
         suites: suites,
         signatureSchemes: signatureSchemes,
         signatureSets: signatureSets,
         anchorSets: anchorSets,
         fixedPurpose: fixedPurpose,
         bundleLimits: bundleLimits,
         policyLimits: policyLimits,
         handshakeLimits: handshakeLimits,
         dhtRecordLimits: dhtRecordLimits,
         rootProfiles: rootProfiles,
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
    required List<SignatureSchemeRow> signatureSchemes,
    Map<String, List<AlgId>> signatureSets = const {},
    Map<String, List<AlgId>> anchorSets = const {},
    Map<FixedPurpose, AlgId> fixedPurpose = const {},
    BundleLimits? bundleLimits,
    PolicyLimits? policyLimits,
    HandshakeLimits? handshakeLimits,
    DhtRecordLimits? dhtRecordLimits,
    List<RootProfileRow> rootProfiles = const [],
  }) : this._(
         provider: provider,
         algorithms: algorithms,
         suites: suites,
         signatureSchemes: signatureSchemes,
         signatureSets: signatureSets,
         anchorSets: anchorSets,
         fixedPurpose: fixedPurpose,
         bundleLimits: bundleLimits,
         policyLimits: policyLimits,
         handshakeLimits: handshakeLimits,
         dhtRecordLimits: dhtRecordLimits,
         rootProfiles: rootProfiles,
         allowTestSuites: true,
       );

  SuiteRegistry._({
    required this.provider,
    required List<AlgorithmRow> algorithms,
    required List<SuiteRow> suites,
    required List<SignatureSchemeRow> signatureSchemes,
    required Map<String, List<AlgId>> signatureSets,
    required Map<String, List<AlgId>> anchorSets,
    required Map<FixedPurpose, AlgId> fixedPurpose,
    required this._bundleLimits,
    required this._policyLimits,
    required this._handshakeLimits,
    required this._dhtRecordLimits,
    required List<RootProfileRow> rootProfiles,
    required bool allowTestSuites,
  }) : algorithmRows = List.unmodifiable(algorithms),
       suiteRows = List.unmodifiable(suites),
       signatureSchemeRows = List.unmodifiable(signatureSchemes) {
    try {
      _resolve(allowTestSuites, fixedPurpose);
      _resolveSets(signatureSets, _signatureSets);
      _resolveSets(anchorSets, _anchorSets);
      _resolveRootProfiles(rootProfiles);
    } on UnknownCryptoIdException catch (e, stackTrace) {
      // From the provider or a suite id without a layer: here it is the
      // rows that are wrong, not an id the peer sent.
      Error.throwWithStackTrace(ArgumentError(e.message), stackTrace);
    }
  }

  void _resolve(bool allowTestSuites, Map<FixedPurpose, AlgId> fixedPurpose) {
    final rows = <(AlgId, AlgorithmRole)>{};
    for (final row in algorithmRows) {
      if (!rows.add((row.id, row.role))) {
        throw ArgumentError(
          'duplicate ${row.role.name} algorithm row ${row.id}',
        );
      }
      // Every row, whether a suite names it or not.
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
          provider.diffieHellman(row.id);
        case AlgorithmRole.aead:
          provider.aead(row.id);
        case AlgorithmRole.kdf:
          provider.kdf(row.id);
      }
    }

    void requireRole(AlgId id, AlgorithmRole role, String where) {
      if (!rows.contains((id, role))) {
        throw UnknownCryptoIdException(
          '$where names $id, which is no ${role.name} algorithm row',
        );
      }
    }

    for (final row in suiteRows) {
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

    for (final MapEntry(key: purpose, value: id) in fixedPurpose.entries) {
      requireRole(id, AlgorithmRole.hash, 'fixed purpose ${purpose.name}');
      _fixedPurpose[purpose] = provider.digest(id);
    }

    final schemeNames = <String>{};
    for (final row in signatureSchemeRows) {
      if (!schemeNames.add(row.name)) {
        throw ArgumentError('duplicate signature scheme ${row.name}');
      }
      if (row.algorithms.isEmpty ||
          row.algorithms.toSet().length != row.algorithms.length) {
        throw ArgumentError(
          'signature scheme ${row.name} needs at least one algorithm, '
          'each named once',
        );
      }
      for (final id in row.algorithms) {
        requireRole(id, AlgorithmRole.sig, 'signature scheme ${row.name}');
      }
    }
  }

  void _resolveSets(
    Map<String, List<AlgId>> rows,
    Map<String, SignatureSet> into,
  ) {
    for (final MapEntry(key: name, value: algorithms) in rows.entries) {
      if (_signatureSets.containsKey(name) || _anchorSets.containsKey(name)) {
        throw ArgumentError('duplicate signature or anchor set $name');
      }
      into[name] = SignatureSet(
        name: name,
        members: [
          for (final id in algorithms)
            _schemes[id] ??
                (throw UnknownCryptoIdException(
                  'signature set $name names $id, '
                  'which is no sig algorithm row',
                )),
        ],
      );
    }
  }

  void _resolveRootProfiles(List<RootProfileRow> rows) {
    for (final row in rows) {
      if (_rootProfiles.containsKey(row.id) ||
          _rootProfiles.values.any((profile) => profile.name == row.name)) {
        throw ArgumentError('duplicate root profile ${row.id} ${row.name}');
      }
      _rootProfiles[row.id] = RootSignatureSet(row, [
        for (final id in row.algorithms)
          _schemes[id] ??
              (throw UnknownCryptoIdException(
                'root profile ${row.name} names $id, '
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
    signatureSchemes: StandardSuites.signatureSchemes,
    signatureSets: StandardSuites.signatureSets,
    anchorSets: StandardSuites.anchorSets,
    fixedPurpose: StandardSuites.fixedPurpose,
    bundleLimits: StandardSuites.bundleLimits,
    policyLimits: StandardSuites.policyLimits,
    handshakeLimits: StandardSuites.handshakeLimits,
    dhtRecordLimits: StandardSuites.dhtRecordLimits,
    rootProfiles: StandardSuites.rootProfiles,
  );

  /// The provider every suite, signature scheme and set of this registry was
  /// resolved against. Its [CryptoProvider.random] is the source their key
  /// generation draws from.
  final CryptoProvider provider;

  /// The rows this registry was built from, for conformance and mirror
  /// tests.
  final List<AlgorithmRow> algorithmRows;
  final List<SuiteRow> suiteRows;
  final List<SignatureSchemeRow> signatureSchemeRows;

  final Map<SuiteId, Layer> _layers = {};
  final Map<SuiteId, LinkSuite> _link = {};
  final Map<SuiteId, OnionSuite> _onion = {};
  final Map<SuiteId, E2eSuite> _e2e = {};
  final Map<AlgId, SignatureScheme> _schemes = {};
  final Map<String, SignatureSet> _signatureSets = {};
  final Map<String, SignatureSet> _anchorSets = {};
  final Map<FixedPurpose, Digest> _fixedPurpose = {};
  final Map<int, RootSignatureSet> _rootProfiles = {};
  final BundleLimits? _bundleLimits;
  final PolicyLimits? _policyLimits;
  final HandshakeLimits? _handshakeLimits;
  final DhtRecordLimits? _dhtRecordLimits;

  /// The key bundle limits. Throws [StateError] if none are registered.
  BundleLimits get bundleLimits =>
      _bundleLimits ?? (throw StateError('no bundle limits registered'));

  /// The policy limits. Throws [StateError] if none are registered.
  PolicyLimits get policyLimits =>
      _policyLimits ?? (throw StateError('no policy limits registered'));

  /// The handshake limits. Throws [StateError] if none are registered.
  HandshakeLimits get handshakeLimits =>
      _handshakeLimits ?? (throw StateError('no handshake limits registered'));

  /// The DHT record sizes. Throws [StateError] if none are registered.
  DhtRecordLimits get dhtRecordLimits =>
      _dhtRecordLimits ?? (throw StateError('no DHT record limits registered'));

  /// The longest lifetime of a return path of protocol 24, in seconds.
  int get returnPathMaxLifetimeSeconds =>
      StandardSuites.returnPathMaxLifetimeSeconds;

  // The lookups for what a peer names: null for what this build lacks.

  LinkSuite? findLink(SuiteId id) => _link[id];

  OnionSuite? findOnion(SuiteId id) => _onion[id];

  E2eSuite? findE2e(SuiteId id) => _e2e[id];

  /// The verifier of [id], if a signature or anchor set has it as a member.
  Verifier? findVerifier(AlgId id) {
    for (final set in _signatureSets.values.followedBy(_anchorSets.values)) {
      for (final member in set.members) {
        if (member.id == id) return member.verifier;
      }
    }
    return null;
  }

  /// The key agreement [id], if an ONION suite uses it.
  DiffieHellman? findOnionKeyAgreement(AlgId id) {
    for (final suite in _onion.values) {
      if (suite.dh.id == id) return suite.dh;
    }
    return null;
  }

  /// The signature set with exactly [ascendingAlgIds], if one is registered.
  SignatureSet? signatureSetOf(List<AlgId> ascendingAlgIds) =>
      _setOf(_signatureSets, ascendingAlgIds);

  /// The anchor set with exactly [ascendingAlgIds], if one is registered.
  SignatureSet? anchorSetOf(List<AlgId> ascendingAlgIds) =>
      _setOf(_anchorSets, ascendingAlgIds);

  static SignatureSet? _setOf(Map<String, SignatureSet> sets, List<AlgId> ids) {
    for (final set in sets.values) {
      final members = set.members;
      if (members.length != ids.length) continue;
      var same = true;
      for (var i = 0; i < ids.length; i++) {
        same = same && members[i].id == ids[i];
      }
      if (same) return set;
    }
    return null;
  }

  /// The root profile [id]; null if this build does not know it.
  RootSignatureSet? rootProfile(int id) => _rootProfiles[id];

  /// The LINK suite [id], over a DiffieHellman or a KEM. For an id the peer
  /// chose where a KEM is required, use [linkWithKem].
  LinkSuite link(SuiteId id) => _find(_link, id, 'LINK suite');

  /// The LINK suite [id] if it has a KEM, the lookup for a suite id from the
  /// peer in a KEM handshake: an unknown id and a LINK suite without a KEM
  /// (L-P23) are both an [UnknownCryptoIdException].
  LinkSuite linkWithKem(SuiteId id) {
    final suite = link(id);
    if (!suite.usesKem) {
      throw UnknownCryptoIdException('LINK suite $id has no KEM');
    }
    return suite;
  }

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

  /// The signature set called [name] (for example `S-H`).
  SignatureSet signatureSet(String name) =>
      _find(_signatureSets, name, 'signature set');

  /// The anchor set called [name] (for example `anchor-node-v1`).
  SignatureSet anchorSet(String name) => _find(_anchorSets, name, 'anchor set');

  /// The names of [signatureSet], in registry order.
  List<String> get signatureSetNames => _signatureSets.keys.toList();

  /// The names of [anchorSet], in registry order.
  List<String> get anchorSetNames => _anchorSets.keys.toList();

  /// The hash of one fixed purpose.
  Digest fixedPurposeDigest(FixedPurpose purpose) =>
      _find(_fixedPurpose, purpose, 'fixed purpose');

  static V _find<K, V>(Map<K, V> map, K key, String what) {
    final value = map[key];
    if (value == null) {
      throw UnknownCryptoIdException('no $what with id $key');
    }
    return value;
  }
}
