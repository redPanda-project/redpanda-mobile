/// Mirror test (MS-CA spec acceptance criterion "the Dart mirror test fails
/// on divergence"): the Dart registry — the rows in
/// `lib/src/crypto/suite/standard_suites.dart` and what the port
/// implementations behind them really do — against
/// `crypto-registry/crypto-registry.json`, the registry `redpandaj`
/// generates from `im.redpanda.crypto.suite.StandardSuites`, vendored by
/// `tool/sync_crypto_registry.sh`.
///
/// Any difference in either direction is a failure: an id, a role, a length,
/// a layer, an algorithm of a suite, a size, a signature scheme or set, a row that
/// only one side has, and any key or format version this test does not know
/// (so that an upstream schema extension cannot pass unnoticed).
///
/// Every row of the registry is either implemented in Dart (the rows of
/// `StandardSuites`, compared and, for the algorithms, exercised through the
/// ports) or listed below as "not implemented in Dart yet" with its complete
/// expected content, so a changed number there is red as well. A registry row
/// in neither place is red. Nothing is skipped silently: when Dart implements
/// a row, it moves from the list to `StandardSuites`. The same holds for each
/// entry of `values.limits` and `values.lifetimes`; the other sections of
/// `values` are computed from `StandardSuites` as a whole.
///
/// Not compared — the registry's own prose, listed in the `_ignored…`
/// constants below. Every other key must be known here, so a new field is
/// never ignored by accident. `phase` must be [_mirroredPhase],
/// and `generatedFrom` must name the Java class the mirror follows.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256, sha512;
import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/provider/standard_crypto_provider.dart';
import 'package:redpanda_light_client/src/crypto/suite/suite.dart';
import 'package:test/test.dart';

import 'support/hex.dart';
import 'support/signature_fixtures.dart';
import 'vectors/generated_vectors.dart';

/// The `formatVersion` whose schema the key sets below describe.
const _understoodFormatVersion = 2;

/// The MS-CA phase whose registry this test knows.
const _mirroredPhase = 2;

/// The redpandaj class that generates the registry and that the Dart rows
/// mirror (`generatedFrom`).
const _generatedFrom = 'im.redpanda.crypto.suite.StandardSuites';

const _topLevelKeys = {
  'formatVersion',
  'generatedFrom',
  'phase',
  'notes',
  'testOnlySuiteIds',
  'algorithms',
  'suites',
  'signatureSchemes',
  'values',
};
const _valuesKeys = {
  'limits',
  'lifetimes',
  'signatureSets',
  'anchorSets',
  'fixedPurpose',
  'rootProfiles',
};
const _testOnlyKeys = {'first', 'last'};
const _algorithmKeys = {'id', 'name', 'role', 'lengths'};
const _suiteKeys = {
  'id',
  'name',
  'layer',
  'keyAgreement',
  'aead',
  'kdf',
  'sizes',
  'purpose',
};
const _keyAgreementKeys = {'role', 'algorithms'};
const _sizeKeys = {'cellSize'};
const _signatureSchemeKeys = {
  'name',
  'algorithms',
  'signatureEncoding',
  'usedFor',
};

/// The length keys per role. Each is checked against the Dart row and
/// against the port implementation (see the port tests below).
const _lengthKeysByRole = {
  'DH': {'publicKey', 'privateKey', 'seed', 'sharedSecret'},
  'SIG': {'publicKey', 'privateKey', 'seed', 'signature'},
  'AEAD': {'key', 'nonce', 'tag'},
  'KDF': {'hash', 'maxExpand'},
  'KEM': {'publicKey', 'privateKey', 'seed', 'ciphertext', 'sharedSecret'},
  'HASH': {'hash'},
};

/// The roles with a port test below. A role gets a port test with its first
/// implemented row.
const _rolesWithPortTest = {'DH', 'SIG', 'AEAD', 'KDF', 'KEM', 'HASH'};

/// Adapters the provider resolves although the registry has no row for their
/// (id, role). `0x0103` ML-KEM-1024 has an adapter in the Java provider too,
/// and no row: the registry lists the hybrid KEM `0x0120` built on it. An
/// entry is red once the registry gets the row, and once the adapter is gone.
const _adaptersWithoutRegistryRow = {'0x0103 KEM'};

// --- Registry content Dart does not implement yet -----------------------
//
// Each entry is the complete expected row (prose left out), compared exactly
// with the registry row of the same address. Removing an entry without
// implementing the row in `StandardSuites` is red, and so is a row in the
// registry that is in neither place.

/// Algorithm rows without a Dart adapter (none).
const List<Map<String, Object?>> _notImplementedAlgorithms = [];

/// Suite rows without a Dart implementation (none).
const List<Map<String, Object?>> _notImplementedSuites = [];

/// The registry order of all rows, implemented or not. The whole table's
/// order counts, so a reordering upstream is red.
const _algorithmOrder = [
  '0x0120 KEM',
  '0x0181 DH',
  '0x0201 SIG',
  '0x0203 SIG',
  '0x0210 SIG',
  '0x0301 AEAD',
  '0x0302 AEAD',
  '0x0401 KDF',
  '0x0402 KDF',
  '0x0501 HASH',
  '0x0502 HASH',
];
const _suiteOrder = [
  '0x0100',
  '0x0111',
  '0x0112',
  '0x0201',
  '0x0202',
  '0x0301',
];

/// Signature scheme rows without a Dart implementation (none).
const List<Map<String, Object?>> _notImplementedSignatureSchemes = [];

/// Entries of `values.limits` and `values.lifetimes` Dart does not use yet:
/// the room for early frames, which only an accepting node needs.
const Map<String, int> _notImplementedLimits = {
  'handshakeEarlyFramesMaxBytes': 65536,
};
const Map<String, int> _notImplementedLifetimes = {};

Map<String, int> _limits() {
  final bundle = StandardSuites.bundleLimits;
  final policy = StandardSuites.policyLimits;
  final handshake = StandardSuites.handshakeLimits;
  return {
    'signedKeyBundleMaxBytes': bundle.maxSignedBundleBytes,
    'powNonceBytes': bundle.powNonceLength,
    'powLeadingZeroBits': bundle.powLeadingZeroBits,
    'bundleMaxKemKeys': bundle.maxKemKeys,
    'bundleMaxSigKeys': bundle.maxSigKeys,
    'bundleMaxAnchorSigs': bundle.maxAnchorSigs,
    'bundleMaxSuites': bundle.maxSuites,
    'nodeBundleCacheMaxEntries': bundle.bundleCacheEntries,
    'nodeBundleTombstoneMaxEntries': bundle.tombstoneEntries,
    'nodeBundleNegativeCacheMaxEntries': bundle.negativeCacheEntries,
    'signedPolicyMaxBytes': policy.maxSignedPolicyBytes,
    'policyMaxRules': policy.maxRules,
    'policyMaxSigSets': policy.maxSigSets,
    'policyMaxSigSetAlgorithms': policy.maxSigSetAlgorithms,
    'handshakeIdentityMaxBytes': handshake.identityMaxBytes,
    'handshakeVerifyMaxBytes': handshake.verifyMaxBytes,
    'handshakeOfferMaxBytes': handshake.offerMaxBytes,
    'handshakeAlertMaxBytes': handshake.alertMaxBytes,
    'handshakeMessageMaxBytes': handshake.messageMaxBytes,
    'bundleFetchesPerConnectionAndDay': bundle.fetchesPerConnectionAndDay,
    'dhtChannelRecordBytes': StandardSuites.dhtRecordLimits.channelRecordBytes,
    'dhtMailboxRecordBytes': StandardSuites.dhtRecordLimits.mailboxRecordBytes,
  };
}

Map<String, int> _lifetimes() {
  final bundle = StandardSuites.bundleLimits;
  return {
    'bundleMaxLifetimeSeconds': bundle.maxLifetimeSeconds,
    'bundleNotAfterToleranceSeconds': bundle.notAfterToleranceSeconds,
    'bundleRenewAfterSeconds': bundle.renewAfterSeconds,
    'nodeBundleNegativeCacheSeconds': bundle.negativeCacheSeconds,
    'handshakeDeadlineSeconds': StandardSuites.handshakeLimits.deadlineSeconds,
    'returnPathMaxLifetimeSeconds': StandardSuites.returnPathMaxLifetimeSeconds,
  };
}

Map<String, List<String>> _setsJson(Map<String, List<AlgId>> sets) => {
  for (final MapEntry(key: name, value: ids) in sets.entries)
    name: [for (final id in ids) '0x${hex(id.toBytes()).toUpperCase()}'],
};

/// The `values` Dart implements, computed from `StandardSuites`. The
/// `rp-sig-v1` encoding of the sets is described only in the registry's
/// `notes`, which this test ignores; `signature_block_vectors_test.dart` pins
/// it.
final Map<String, Object?> _dartValues = {
  'limits': _limits(),
  'lifetimes': _lifetimes(),
  'rootProfiles': {
    for (final row in StandardSuites.rootProfiles) row.name: row.toJson(),
  },
  'signatureSets': _setsJson(StandardSuites.signatureSets),
  'anchorSets': _setsJson(StandardSuites.anchorSets),
  'fixedPurpose': {
    for (final MapEntry(key: purpose, value: id)
        in StandardSuites.fixedPurpose.entries)
      purpose.name: '0x${hex(id.toBytes()).toUpperCase()}',
  },
};

// Descriptive text that is NOT compared — exactly the fields the registry's
// own note names as prose: top-level `notes`, `suites[].purpose` and
// `signatureSchemes[].usedFor`.
//
// Everything else is compared. `algorithms[].name` in particular says which
// algorithm an id is: AES-256-GCM and ChaCha20-Poly1305, or HKDF-SHA-256 and
// HKDF-BLAKE2s-256, have the same lengths, so (id, role) and the lengths
// alone would let a redefined id pass. The Dart rows carry the upstream names
// verbatim. `generatedFrom` must be [_generatedFrom], `phase` must be
// [_mirroredPhase].
const _ignoredTopLevelKeys = {'notes'};
const _ignoredAlgorithmKeys = <String>{};
const _ignoredSuiteKeys = {'purpose'};
const _ignoredSignatureSchemeKeys = {'usedFor'};

typedef _Json = Map<String, dynamic>;

/// The vendored directory. Run the tests from the package root.
Directory _vendorDirectory() {
  final directory = Directory('crypto-registry');
  if (directory.existsSync()) return directory;
  throw StateError(
    'crypto-registry/ not found from ${Directory.current.path} — run the '
    'tests from the package root',
  );
}

_Json _loadRegistry() =>
    jsonDecode(
          File(
            '${_vendorDirectory().path}/crypto-registry.json',
          ).readAsStringSync(),
        )
        as _Json;

_Json _deepCopy(_Json json) => jsonDecode(jsonEncode(json)) as _Json;

/// Parses `0xNNNN` (four upper-case hex digits), the only id spelling the
/// registry uses.
int _id(Object? text, String where) {
  if (text is! String || !RegExp(r'^0x[0-9A-F]{4}$').hasMatch(text)) {
    fail('$where: "$text" is not an id of the form 0xNNNN');
  }
  return int.parse(text.substring(2), radix: 16);
}

void _expectKeys(
  Map<String, dynamic> map,
  Set<String> known,
  String where, {
  bool allRequired = true,
}) {
  final unknown = map.keys.toSet().difference(known);
  expect(
    unknown,
    isEmpty,
    reason:
        '$where has keys this mirror test does not know. Decide for each '
        'whether Dart must mirror it or it is descriptive text, then extend '
        'registry_mirror_test.dart (and the Dart rows)',
  );
  if (allRequired) {
    expect(
      known.difference(map.keys.toSet()),
      isEmpty,
      reason: '$where lacks keys of format version $_understoodFormatVersion',
    );
  }
}

List<_Json> _rows(_Json registry, String key) => [
  for (final row in registry[key] as List<dynamic>) row as _Json,
];

Map<String, Object?> _without(Map<String, Object?> row, Set<String> ignored) =>
    {
      for (final entry in row.entries)
        if (!ignored.contains(entry.key)) entry.key: entry.value,
    };

/// The address of an algorithm row: its (id, role) pair.
String _algorithmKey(Map<String, Object?> row) => '${row['id']} ${row['role']}';

/// Row by row. Every registry row is either a Dart row ([dart]) or listed
/// as not implemented in Dart ([notInDart], complete expected content); both
/// lists together must name exactly the registry's rows, no row twice, and
/// the Dart rows must appear in the registry in the order Dart lists them.
/// Then every compared field of every row is checked. [identifier] names a
/// row.
void _expectSameRows(
  String what,
  Object? Function(Map<String, Object?> row) identifier,
  List<Map<String, Object?>> dart,
  List<Map<String, Object?>> notInDart,
  List<_Json> json,
  Set<String> ignored, {
  List<Object?>? order,
}) {
  final dartIds = [for (final row in dart) identifier(row)];
  final notInDartIds = [for (final row in notInDart) identifier(row)];
  final jsonIds = [for (final row in json) identifier(row)];
  expect(
    {...dartIds, ...notInDartIds},
    hasLength(dartIds.length + notInDartIds.length),
    reason:
        '$what: a row is both implemented in Dart and listed as not '
        'implemented, or listed twice',
  );
  expect(
    {...jsonIds},
    hasLength(jsonIds.length),
    reason: '$what: crypto-registry.json lists a row twice',
  );
  expect(
    jsonIds.toSet(),
    {...dartIds, ...notInDartIds},
    reason:
        '$what: crypto-registry.json (actual) has rows that are neither '
        'Dart rows nor listed as not implemented in Dart in '
        'registry_mirror_test.dart, or the Dart side has rows the registry '
        'lacks (expected = Dart rows + the not-implemented list)',
  );
  expect(
    [
      for (final id in jsonIds)
        if (dartIds.contains(id)) id,
    ],
    dartIds,
    reason:
        '$what: crypto-registry.json (actual) and the Dart StandardSuites '
        '(expected) do not list the Dart rows in the same order',
  );
  expect(
    jsonIds,
    order ?? [...dartIds, ...notInDartIds],
    reason:
        '$what: crypto-registry.json (actual) lists the rows in another '
        'order than the expected registry order (expected) — the order of '
        'the whole table counts',
  );
  final expectedById = {
    for (final row in [...dart, ...notInDart]) identifier(row): row,
  };
  for (final row in json) {
    final id = identifier(row);
    expect(
      _without(row, ignored),
      _without(expectedById[id]!, ignored),
      reason:
          '$what $id: crypto-registry.json (actual) differs from the '
          '${dartIds.contains(id) ? 'Dart row' : 'not-implemented list'} '
          '(expected)',
    );
  }
}

/// The `values` section, compared exactly and deeply. Each section named in
/// [notInDart] is the Dart entries ([dartValues]) plus the listed ones; no
/// entry may be in both.
void _expectSameValues(
  _Json registry,
  Map<String, Object?> dartValues,
  Map<String, Map<String, int>> notInDart,
) {
  final expected = {...dartValues};
  for (final MapEntry(key: section, value: listed) in notInDart.entries) {
    final implemented =
        dartValues[section] as Map<String, int>? ?? const <String, int>{};
    expect(
      listed.keys.toSet().intersection(implemented.keys.toSet()),
      isEmpty,
      reason:
          'values.$section: an entry is both implemented in Dart and listed '
          'as not implemented',
    );
    expected[section] = {...implemented, ...listed};
  }
  final values = registry['values'];
  expect(
    values,
    isA<Map<String, dynamic>>(),
    reason: 'crypto-registry.json has no values section (format 2)',
  );
  final json = values as _Json;
  _expectKeys(json, _valuesKeys, 'values');
  expect(
    json,
    expected,
    reason:
        'crypto-registry.json values (actual) differ from the Dart values '
        'plus the not-implemented lists (expected)',
  );
}

/// Everything that needs no port call: schema, rows, ids and the test-only
/// range. Fails the test on the first difference.
void _checkMirror(
  _Json registry, {
  List<AlgorithmRow> algorithms = StandardSuites.algorithms,
  List<SuiteRow> suites = StandardSuites.suites,
  List<SignatureSchemeRow> signatureSchemes = StandardSuites.signatureSchemes,
  List<Map<String, Object?>> notImplementedAlgorithms =
      _notImplementedAlgorithms,
  List<Map<String, Object?>> notImplementedSuites = _notImplementedSuites,
  List<Map<String, Object?>> notImplementedSignatureSchemes =
      _notImplementedSignatureSchemes,
  Map<String, Object?>? dartValues,
  Map<String, int> notImplementedLimits = _notImplementedLimits,
  Map<String, int> notImplementedLifetimes = _notImplementedLifetimes,
  List<String> algorithmOrder = _algorithmOrder,
  List<String> suiteOrder = _suiteOrder,
}) {
  // --- schema ---------------------------------------------------------
  expect(
    registry['formatVersion'],
    _understoodFormatVersion,
    reason:
        'crypto-registry.json has a formatVersion this mirror test does '
        'not understand. Read the new schema in redpandaj, then update '
        'registry_mirror_test.dart (and the Dart rows) to it',
  );
  expect(
    registry['phase'],
    _mirroredPhase,
    reason:
        'crypto-registry.json is the registry of another MS-CA phase. The '
        'Dart rows mirror phase $_mirroredPhase: update the mirror '
        '(lib/src/crypto/suite/standard_suites.dart and '
        'registry_mirror_test.dart) to the new phase before syncing it',
  );
  expect(
    registry['generatedFrom'],
    _generatedFrom,
    reason:
        'crypto-registry.json is generated from another redpandaj class than '
        'the one the Dart rows mirror',
  );
  _expectKeys(registry, _topLevelKeys, 'crypto-registry.json');
  expect(
    _topLevelKeys.containsAll(_ignoredTopLevelKeys),
    isTrue,
    reason: 'an ignored key must be a known key',
  );
  final jsonAlgorithms = _rows(registry, 'algorithms');
  final jsonSuites = _rows(registry, 'suites');
  final jsonSchemes = _rows(registry, 'signatureSchemes');

  // Algorithms are addressed by the pair (id, role), suites by id (the
  // registry's note): one id may name algorithms of different roles.
  final idRoles = <String>{};
  for (final row in jsonAlgorithms) {
    final where = 'algorithm ${row['id']}';
    _expectKeys(row, _algorithmKeys, where);
    _id(row['id'], where);
    final lengthKeys = _lengthKeysByRole[row['role']];
    if (lengthKeys == null) {
      fail('$where has the role "${row['role']}", which Dart does not know');
    }
    _expectKeys(row['lengths'] as _Json, lengthKeys, '$where lengths');
    expect(
      idRoles.add(_algorithmKey(row)),
      isTrue,
      reason: 'duplicate algorithm ${_algorithmKey(row)}',
    );
  }

  void expectRole(Object? id, String role, String where) => expect(
    idRoles.contains('$id $role'),
    isTrue,
    reason: '$where names $id, which is no $role algorithm of the registry',
  );

  for (final row in jsonSuites) {
    final where = 'suite ${row['id']}';
    _expectKeys(row, _suiteKeys, where);
    final keyAgreement = row['keyAgreement'] as _Json;
    _expectKeys(keyAgreement, _keyAgreementKeys, '$where keyAgreement');
    _expectKeys(
      row['sizes'] as _Json,
      _sizeKeys,
      '$where sizes',
      allRequired: false,
    );
    for (final id in keyAgreement['algorithms'] as List<dynamic>) {
      expectRole(id, keyAgreement['role'] as String, where);
    }
    expectRole(row['aead'], 'AEAD', where);
    expectRole(row['kdf'], 'KDF', where);

    // The layer is the high byte of the id — as Dart derives it.
    final id = SuiteId(_id(row['id'], where));
    expect(id.isTestOnly, isFalse, reason: '$where is in the test-only range');
    expect(
      id.layer.name.toUpperCase(),
      row['layer'],
      reason: '$where: layer from the high byte of the id',
    );
  }

  for (final row in jsonSchemes) {
    final where = 'signature scheme ${row['name']}';
    _expectKeys(row, _signatureSchemeKeys, where);
    for (final id in row['algorithms'] as List<dynamic>) {
      expectRole(id, 'SIG', where);
    }
  }

  // --- rows: Dart toJson() == JSON without the descriptive text ---------
  _expectSameRows(
    'algorithm',
    _algorithmKey,
    [for (final row in algorithms) row.toJson()],
    notImplementedAlgorithms,
    jsonAlgorithms,
    _ignoredAlgorithmKeys,
    order: algorithmOrder,
  );
  _expectSameRows(
    'suite',
    (row) => row['id'],
    [for (final row in suites) row.toJson()],
    notImplementedSuites,
    jsonSuites,
    _ignoredSuiteKeys,
    order: suiteOrder,
  );
  _expectSameRows(
    'signature scheme',
    (row) => row['name'],
    [for (final row in signatureSchemes) row.toJson()],
    notImplementedSignatureSchemes,
    jsonSchemes,
    _ignoredSignatureSchemeKeys,
  );
  _expectSameValues(registry, dartValues ?? _dartValues, {
    'limits': notImplementedLimits,
    'lifetimes': notImplementedLifetimes,
  });

  // --- test-only range = SuiteId.isTestOnly -----------------------------
  final testOnly = registry['testOnlySuiteIds'] as _Json;
  _expectKeys(testOnly, _testOnlyKeys, 'testOnlySuiteIds');
  final first = _id(testOnly['first'], 'testOnlySuiteIds.first');
  final last = _id(testOnly['last'], 'testOnlySuiteIds.last');
  for (var value = 0; value <= 0xFFFF; value++) {
    if (SuiteId(value).isTestOnly != (value >= first && value <= last)) {
      fail(
        'SuiteId(0x${value.toRadixString(16)}).isTestOnly is '
        '${SuiteId(value).isTestOnly}, but testOnlySuiteIds is '
        '${testOnly['first']}-${testOnly['last']}',
      );
    }
  }
}

/// Every id lookup of [CryptoProvider], with the registry role whose ids it
/// must resolve. Pinned against the interface by the test 'the probe table lists every
/// lookup of CryptoProvider'.
Map<String, ({String role, Object Function(AlgId) of})> _providerLookups(
  CryptoProvider provider,
) => {
  'diffieHellman': (role: 'DH', of: provider.diffieHellman),
  'signer': (role: 'SIG', of: provider.signer),
  'verifier': (role: 'SIG', of: provider.verifier),
  'aead': (role: 'AEAD', of: provider.aead),
  'kdf': (role: 'KDF', of: provider.kdf),
  'digest': (role: 'HASH', of: provider.digest),
  'kem': (role: 'KEM', of: provider.kem),
};

/// Members of [CryptoProvider] that are no id lookup.
const _providerNonLookups = {'random'};

const _portsPath = 'lib/src/crypto/api/ports.dart';

/// The member names declared in the body of
/// `abstract interface class CryptoProvider` in [source] — a text scan, like
/// the import rule. Each member must be one line of the form
/// `Type name(AlgId id);` (an id lookup) or `Type get name;`; any other
/// line in the body fails, so a member cannot slip past the scan.
({Set<String> lookups, Set<String> others}) _scanCryptoProvider(String source) {
  final lines = const LineSplitter().convert(source);
  final start = lines.indexWhere(
    (l) => l.trim() == 'abstract interface class CryptoProvider {',
  );
  if (start < 0) {
    fail('$_portsPath declares no `abstract interface class CryptoProvider {`');
  }
  final lookup = RegExp(r'^\s+[\w<>?]+\s+(\w+)\(AlgId \w+\);$');
  final getter = RegExp(r'^\s+[\w<>?]+\s+get\s+(\w+);$');
  final lookups = <String>{};
  final others = <String>{};
  for (var i = start + 1; i < lines.length; i++) {
    final line = lines[i];
    if (line == '}') return (lookups: lookups, others: others);
    final trimmed = line.trim();
    if (trimmed.isEmpty || trimmed.startsWith('//')) continue;
    final asLookup = lookup.firstMatch(line);
    final asGetter = getter.firstMatch(line);
    if (asLookup != null) {
      lookups.add(asLookup.group(1)!);
    } else if (asGetter != null) {
      others.add(asGetter.group(1)!);
    } else {
      fail(
        '$_portsPath, CryptoProvider, line ${i + 1}: "$trimmed" is neither '
        '`Type name(AlgId id);` nor `Type get name;` — extend the scan in '
        'registry_mirror_test.dart',
      );
    }
  }
  fail('$_portsPath: the body of CryptoProvider has no closing `}` line');
}

void _expectProbeTableCoversProvider(String portsSource) {
  final declared = _scanCryptoProvider(portsSource);
  final probed = _providerLookups(StandardCryptoProvider()).keys.toSet();
  expect(
    declared.lookups,
    probed,
    reason:
        'CryptoProvider declares these id lookups, the probe table '
        '_providerLookups lists these: a new lookup needs a row there (with '
        'the registry role it resolves), so the provider-coverage probe sees '
        'its adapters',
  );
  expect(
    declared.others,
    _providerNonLookups,
    reason: 'CryptoProvider declares these members that are no id lookup',
  );
}

/// The registry has no row for any entry of [adapters].
void _expectNoRowFor(_Json registry, Set<String> adapters) {
  expect(
    {
      for (final row in _rows(registry, 'algorithms')) _algorithmKey(row),
    }.intersection(adapters),
    isEmpty,
    reason:
        'the registry now has a row for an adapter listed as having none: '
        'add the Dart row and remove the entry',
  );
}

Uint8List _pattern(int length, int start) =>
    Uint8List.fromList(List<int>.generate(length, (i) => (start + i) & 0xff));

void main() {
  final registry = _loadRegistry();
  final provider = StandardCryptoProvider();
  final argumentError = throwsA(isA<ArgumentError>());

  AlgId algId(_Json row) => AlgId(_id(row['id'], 'algorithm'));
  final implementedAlgorithms = {
    for (final row in StandardSuites.algorithms) _algorithmKey(row.toJson()),
  };
  // The registry rows of [role] that Dart implements (and exercises through
  // the ports below); the others are in [_notImplementedAlgorithms], which
  // the row comparison pins.
  List<_Json> algorithmsOf(String role) => [
    for (final row in _rows(registry, 'algorithms'))
      if (row['role'] == role &&
          implementedAlgorithms.contains(_algorithmKey(row)))
        row,
  ];

  group('vendored crypto-registry.json', () {
    test('still hashes to UPSTREAM.lock, which pins a redpandaj commit', () {
      final directory = _vendorDirectory();
      final lock = File('${directory.path}/UPSTREAM.lock').readAsLinesSync();
      final pin = lock
          .firstWhere((l) => l.startsWith('# upstream-commit:'))
          .replaceFirst('# upstream-commit:', '')
          .trim();
      expect(pin, matches(RegExp(r'^[0-9a-f]{40}$')));
      final entries = [
        for (final line in lock)
          if (!line.startsWith('#') && line.trim().isNotEmpty) line,
      ];
      final file = File('${directory.path}/crypto-registry.json');
      expect(
        '${sha256.convert(file.readAsBytesSync())}  crypto-registry.json',
        entries.single,
        reason:
            'crypto-registry.json was edited after the last run of '
            'tool/sync_crypto_registry.sh (the registry is generated by '
            'redPanda-project/redpandaj — change it there)',
      );
    });
  });

  group('Dart registry rows = crypto-registry.json', () {
    test('format version, keys, algorithms, suites, signature schemes and '
        'the test-only range agree', () {
      _checkMirror(registry);
    });

    test('test-only boundaries: 0xFEFF is not, 0xFF00 and 0xFFFF are', () {
      expect(registry['testOnlySuiteIds'], {
        'first': '0xFF00',
        'last': '0xFFFF',
      });
      expect(const SuiteId(0xFEFF).isTestOnly, isFalse);
      expect(const SuiteId(0xFF00).isTestOnly, isTrue);
      expect(const SuiteId(0xFFFF).isTestOnly, isTrue);
    });
  });

  group('crypto-registry.json = what the Dart ports really do', () {
    test('every role of the registry is covered by a port test below, or '
        'has only not-implemented rows', () {
      final roles = {
        for (final row in _rows(registry, 'algorithms')) row['role'],
      };
      expect(roles, {
        for (final role in AlgorithmRole.values) role.name.toUpperCase(),
      });
      for (final row in _rows(registry, 'algorithms')) {
        if (!_rolesWithPortTest.contains(row['role'])) {
          expect(
            implementedAlgorithms.contains(_algorithmKey(row)),
            isFalse,
            reason: '${_algorithmKey(row)} is implemented without a port test',
          );
        }
      }
    });

    test('the probe table lists every lookup of CryptoProvider', () {
      _expectProbeTableCoversProvider(File(_portsPath).readAsStringSync());
    });

    test('a new lookup in CryptoProvider fails the probe-table pin', () {
      final source = File(_portsPath).readAsStringSync();
      const anchor = '  Digest digest(AlgId id);\n';
      expect(source, contains(anchor));
      expect(
        () => _expectProbeTableCoversProvider(
          source.replaceFirst(anchor, '$anchor  Kem other(AlgId id);\n'),
        ),
        throwsA(isA<TestFailure>()),
      );
      expect(
        () => _expectProbeTableCoversProvider(
          source.replaceFirst(anchor, '$anchor  Kem other(AlgId id, int n);\n'),
        ),
        throwsA(isA<TestFailure>()),
      );
    });

    // The production provider has no enumeration API, so every u16 id is
    // probed in every lookup role: an id counts as resolvable when the lookup
    // returns instead of throwing UnknownCryptoIdException. The resolvable
    // (id, role) pairs must be exactly the registry's algorithm rows plus
    // [_adaptersWithoutRegistryRow], so an adapter wired into the provider
    // without a registry row or an entry there (or a row or entry without an
    // adapter) is red.
    test('the provider resolves exactly the registry\'s (id, role) pairs '
        'and the listed adapters without a row, probed over all 65536 ids '
        'per lookup', () {
      _expectNoRowFor(registry, _adaptersWithoutRegistryRow);
      final lookups = _providerLookups(provider);
      for (final MapEntry(key: name, value: lookup) in lookups.entries) {
        final resolvable = <String>{};
        for (var id = 0; id <= 0xffff; id++) {
          try {
            lookup.of(AlgId(id));
          } on UnknownCryptoIdException {
            continue;
          }
          resolvable.add(
            '0x${id.toRadixString(16).toUpperCase().padLeft(4, '0')}',
          );
        }
        expect(
          resolvable,
          {
            for (final row in algorithmsOf(lookup.role)) row['id'],
            for (final entry in _adaptersWithoutRegistryRow)
              if (entry.endsWith(' ${lookup.role}')) entry.split(' ').first,
          },
          reason:
              'provider.$name resolves these ids; the registry lists these '
              'ids with role ${lookup.role}',
        );
      }
    });

    test('a registry row for an adapter listed as having none is red', () {
      final changed = _deepCopy(registry);
      (changed['algorithms'] as List<dynamic>).add({
        'id': '0x0103',
        'name': 'ML-KEM-1024 (FIPS 203)',
        'role': 'KEM',
      });
      expect(
        () => _expectNoRowFor(changed, _adaptersWithoutRegistryRow),
        throwsA(isA<TestFailure>()),
      );
    });

    test('KEM: declared lengths, and real keys, ciphertext and '
        'secret', () async {
      for (final row in algorithmsOf('KEM')) {
        final lengths = row['lengths'] as _Json;
        final reason = 'algorithm ${row['id']}';
        final kem = provider.kem(algId(row));
        expect(lengths, {
          'publicKey': kem.publicKeyLength,
          'privateKey': kem.privateKeyLength,
          'seed': kem.seedLength,
          'ciphertext': kem.ciphertextLength,
          'sharedSecret': kem.sharedSecretLength,
        }, reason: reason);
        final seed = lengths['seed'] as int;
        final pair = await kem.deriveKeyPair(_pattern(seed, 1), '');
        expect(pair.publicKey.bytes, hasLength(lengths['publicKey'] as int));
        expect(pair.privateKey.bytes, hasLength(lengths['privateKey'] as int));
        final sent = await kem.encapsulate(pair.publicKey);
        expect(sent.ciphertext, hasLength(lengths['ciphertext'] as int));
        final received = await kem.decapsulate(
          pair.privateKey,
          sent.ciphertext,
        );
        expect(received, hasLength(lengths['sharedSecret'] as int));
        expect(received, sent.sharedSecret, reason: reason);
        await expectLater(
          kem.deriveKeyPair(_pattern(seed - 1, 1), ''),
          argumentError,
        );
        await expectLater(
          kem.deriveKeyPair(_pattern(seed + 1, 1), ''),
          argumentError,
        );
      }
    });

    test('DH: declared lengths, and real keys and shared secret', () async {
      for (final row in algorithmsOf('DH')) {
        final lengths = row['lengths'] as _Json;
        final reason = 'algorithm ${row['id']}';
        final dh = provider.diffieHellman(algId(row));
        expect(lengths, {
          'publicKey': dh.publicKeyLength,
          'privateKey': dh.privateKeyLength,
          'seed': lengths['seed'], // no port getter; behaviour below
          'sharedSecret': dh.sharedSecretLength,
        }, reason: reason);
        final seed = lengths['seed'] as int;
        final a = await dh.deriveKeyPair(_pattern(seed, 1), '');
        final b = await dh.deriveKeyPair(_pattern(seed, 101), '');
        expect(a.publicKey.bytes, hasLength(lengths['publicKey'] as int));
        expect(a.privateKey.bytes, hasLength(lengths['privateKey'] as int));
        expect(
          await dh.agree(a.privateKey, b.publicKey),
          hasLength(lengths['sharedSecret'] as int),
          reason: reason,
        );
        await expectLater(
          dh.deriveKeyPair(_pattern(seed - 1, 1), ''),
          argumentError,
        );
        await expectLater(
          dh.deriveKeyPair(_pattern(seed + 1, 1), ''),
          argumentError,
        );
      }
    });

    test('SIG: declared lengths, and real keys and signature', () async {
      for (final row in algorithmsOf('SIG')) {
        final lengths = row['lengths'] as _Json;
        final reason = 'algorithm ${row['id']}';
        final signer = provider.signer(algId(row));
        final verifier = provider.verifier(algId(row));
        expect(lengths, {
          'publicKey': signer.publicKeyLength,
          'privateKey': signer.privateKeyLength,
          'seed': lengths['seed'], // no port getter; behaviour below
          'signature': signer.signatureLength,
        }, reason: reason);
        expect(verifier.publicKeyLength, lengths['publicKey'], reason: reason);
        expect(verifier.signatureLength, lengths['signature'], reason: reason);
        final seed = lengths['seed'] as int;
        // One SLH-DSA signature takes seconds in Dart: for this row alone a
        // committed BouncyCastle key and signature stand in for fresh ones.
        final fixture = algId(row) == StandardSuites.slhDsaSha2256s
            ? bcSignatures('SLH-DSA-SHA2-256s').single
            : null;
        final pair = await signer.deriveKeyPair(
          fixture?.seed ?? _pattern(seed, 1),
          '',
        );
        expect(pair.publicKey.bytes, hasLength(lengths['publicKey'] as int));
        expect(pair.privateKey.bytes, hasLength(lengths['privateKey'] as int));
        final message = fixture?.message ?? _pattern(5, 0);
        final signature =
            fixture?.signature ?? await signer.sign(pair.privateKey, message);
        expect(
          signature,
          hasLength(lengths['signature'] as int),
          reason: reason,
        );
        expect(
          await verifier.verify(pair.publicKey, message, signature),
          isTrue,
          reason: reason,
        );
        await expectLater(
          signer.deriveKeyPair(_pattern(seed - 1, 1), ''),
          argumentError,
        );
        await expectLater(
          signer.deriveKeyPair(_pattern(seed + 1, 1), ''),
          argumentError,
        );
      }
    });

    test('AEAD: declared lengths, and the real tag', () async {
      for (final row in algorithmsOf('AEAD')) {
        final lengths = row['lengths'] as _Json;
        final aead = provider.aead(algId(row));
        expect(lengths, {
          'key': aead.keyLength,
          'nonce': aead.nonceLength,
          'tag': aead.tagLength,
        }, reason: 'algorithm ${row['id']}');
        final sealed = await aead.seal(
          _pattern(lengths['key'] as int, 1),
          _pattern(lengths['nonce'] as int, 2),
          const <int>[],
          const <int>[],
        );
        expect(sealed, hasLength(lengths['tag'] as int));
      }
    });

    test('KDF: declared hash length, real hash, and expand works up to '
        'maxExpand and not beyond', () async {
      for (final row in algorithmsOf('KDF')) {
        final lengths = row['lengths'] as _Json;
        final reason = 'algorithm ${row['id']}';
        final kdf = provider.kdf(algId(row));
        final hash = lengths['hash'] as int;
        final maxExpand = lengths['maxExpand'] as int;
        expect(kdf.hashLength, hash, reason: reason);
        expect(await kdf.hash(const [1, 2, 3]), hasLength(hash));
        final prk = await kdf.extract(const <int>[], _pattern(hash, 1));
        expect(prk, hasLength(hash));
        expect(
          await kdf.expand(prk, const <int>[], maxExpand),
          hasLength(maxExpand),
          reason: reason,
        );
        await expectLater(
          kdf.expand(prk, const <int>[], maxExpand + 1),
          argumentError,
        );
      }
    });

    test('HASH: declared length, and the digest of the named function', () {
      final expected = {
        'SHA-256 (FIPS 180-4)': sha256,
        'SHA-512 (FIPS 180-4)': sha512,
      };
      final rows = algorithmsOf('HASH');
      expect(rows, hasLength(expected.length));
      for (final row in rows) {
        final lengths = row['lengths'] as _Json;
        final reason = 'algorithm ${row['id']}';
        final digest = provider.digest(algId(row));
        expect(lengths, {'hash': digest.length}, reason: reason);
        final data = _pattern(100, 1);
        expect(
          digest.hash(data),
          expected[row['name']]!.convert(data).bytes,
          reason: reason,
        );
      }
    });

    test('fixed purposes: the registry hands out the listed hash for every '
        'purpose of the vendored registry', () {
      final suites = SuiteRegistry.standard(provider);
      final listed =
          (registry['values'] as _Json)['fixedPurpose'] as Map<String, dynamic>;
      expect(listed.keys.toSet(), {
        for (final purpose in FixedPurpose.values) purpose.name,
      });
      for (final purpose in FixedPurpose.values) {
        expect(
          suites.fixedPurposeDigest(purpose).id,
          AlgId(_id(listed[purpose.name], purpose.name)),
          reason: purpose.name,
        );
      }
    });

    test('suites: the registry resolves every id to ports with the listed '
        'algorithms and sizes, and ships nothing else', () {
      final suites = SuiteRegistry.standard(provider);
      final implementedSuites = {
        for (final row in StandardSuites.suites) row.toJson()['id'],
      };
      final jsonSuites = [
        for (final row in _rows(registry, 'suites'))
          if (implementedSuites.contains(row['id'])) row,
      ];
      for (final row in jsonSuites) {
        final id = SuiteId(_id(row['id'], 'suite'));
        final sizes = row['sizes'] as _Json;
        final AlgId agreement;
        var agreementRole = 'DH';
        final Aead aead;
        final Kdf kdf;
        switch (row['layer']) {
          case 'LINK':
            final suite = suites.link(id);
            (aead, kdf) = (suite.aead, suite.kdf);
            if (suite.usesKem) {
              (agreement, agreementRole) = (suite.kem.id, 'KEM');
            } else {
              agreement = suite.dh.id;
            }
            expect(sizes, isEmpty, reason: '${row['name']} sizes');
          case 'ONION':
            final suite = suites.onion(id);
            (agreement, aead, kdf) = (suite.dh.id, suite.aead, suite.kdf);
            expect(sizes, {
              'cellSize': suite.cellSize,
            }, reason: '${row['name']} sizes');
          case 'E2E':
            final suite = suites.e2e(id);
            (agreement, aead, kdf) = (suite.dh.id, suite.aead, suite.kdf);
            expect(sizes, isEmpty, reason: '${row['name']} sizes');
          default:
            fail('suite ${row['id']} has the unknown layer ${row['layer']}');
        }
        final keyAgreement = row['keyAgreement'] as _Json;
        expect(keyAgreement['role'], agreementRole, reason: '${row['name']}');
        expect(
          [
            for (final id in keyAgreement['algorithms'] as List<dynamic>)
              AlgId(_id(id, 'key agreement')),
          ],
          [agreement],
          reason: '${row['name']} key agreement',
        );
        expect(AlgId(_id(row['aead'], 'aead')), aead.id);
        expect(AlgId(_id(row['kdf'], 'kdf')), kdf.id);
      }
      expect(
        {
          for (final layer in Layer.values)
            layer.name.toUpperCase(): suites.shipped(layer),
        },
        {
          for (final layer in Layer.values)
            layer.name.toUpperCase(): [
              for (final row in jsonSuites)
                if (row['layer'] == layer.name.toUpperCase())
                  SuiteId(_id(row['id'], 'suite')),
            ],
        },
      );
    });

    test('signature and anchor sets: the registry resolves every listed name '
        'to the listed algorithms, and no other name', () {
      final suites = SuiteRegistry.standard(provider);
      final values = registry['values'] as _Json;
      for (final (key, names, lookup) in [
        ('signatureSets', suites.signatureSetNames, suites.signatureSet),
        ('anchorSets', suites.anchorSetNames, suites.anchorSet),
      ]) {
        final listed = values[key] as Map<String, dynamic>;
        expect(names, listed.keys, reason: key);
        for (final MapEntry(key: name, value: ids) in listed.entries) {
          expect(lookup(name).name, name);
          expect(lookup(name).algIds, [
            for (final id in ids as List<dynamic>) AlgId(_id(id, name)),
          ], reason: name);
        }
      }
    });

    test('limits and root profiles: the registry hands out what the vendored '
        'registry lists, and no other profile', () {
      final suites = SuiteRegistry.standard(provider);
      final values = registry['values'] as _Json;
      expect(suites.bundleLimits, same(StandardSuites.bundleLimits));
      expect(suites.policyLimits, same(StandardSuites.policyLimits));
      expect(suites.handshakeLimits, same(StandardSuites.handshakeLimits));
      expect(suites.dhtRecordLimits, same(StandardSuites.dhtRecordLimits));
      final listed = values['rootProfiles'] as Map<String, dynamic>;
      final ids = <int>{};
      for (final MapEntry(key: name, value: row) in listed.entries) {
        final json = row as _Json;
        final id = _id(json['id'], name);
        ids.add(id);
        final profile = suites.rootProfile(id)!;
        expect(profile.name, name);
        expect(profile.testnet, json['use'] == 'testnet', reason: name);
        expect(profile.algIds, [
          for (final alg in json['algorithms'] as List<dynamic>)
            AlgId(_id(alg, name)),
        ], reason: name);
      }
      for (var id = -1; id <= 0x10000; id++) {
        if (!ids.contains(id)) expect(suites.rootProfile(id), isNull);
      }
    });

    test('signature schemes: the registry resolves every name to the listed '
        'algorithms; "raw" = the RFC 8032 signature over the message as '
        'given', () async {
      final suites = SuiteRegistry.standard(provider);
      for (final row in _rows(registry, 'signatureSchemes')) {
        final name = row['name'] as String;
        final dartRow = suites.signatureSchemeRows.singleWhere(
          (r) => r.name == name,
        );
        final schemes = [
          for (final id in dartRow.algorithms) suites.signatureScheme(id),
        ];
        expect(
          [for (final scheme in schemes) scheme.id],
          [
            for (final id in row['algorithms'] as List<dynamic>)
              AlgId(_id(id, name)),
          ],
          reason: name,
        );
        if (row['signatureEncoding'] != 'raw') {
          fail(
            '$name has the signature encoding "${row['signatureEncoding']}", '
            'which this mirror test cannot check yet',
          );
        }
        // Raw: one algorithm, no prefix, no framing. Only Ed25519 has
        // published vectors here; another algorithm needs its own.
        expect(schemes, hasLength(1), reason: '$name: raw = one algorithm');
        final scheme = schemes.single;
        expect(scheme.id, StandardSuites.ed25519, reason: name);
        final vector = rfc8032Ed25519Vectors.firstWhere(
          (v) => v.message.isNotEmpty,
        );
        final message = unhex(vector.message);
        final signature = unhex(vector.signature);
        expect(
          await scheme.signer.sign(
            scheme.signer.privateKeyFromBytes(unhex(vector.secretKey)),
            message,
          ),
          signature,
          reason: '$name signs the message as given',
        );
        expect(
          await scheme.verifier.verify(
            PublicKey(scheme.id, unhex(vector.publicKey)),
            message,
            signature,
          ),
          isTrue,
          reason: '$name verifies the raw RFC 8032 signature',
        );
      }
    });
  });

  // The comparison itself must be able to fail: each change to a copy of the
  // vendored registry, and a changed Dart row, turns it red.
  group('the mirror fails on divergence', () {
    void expectRed(String what, void Function(_Json copy) change) {
      test(what, () {
        final copy = _deepCopy(registry);
        change(copy);
        expect(() => _checkMirror(copy), throwsA(isA<TestFailure>()));
      });
    }

    _Json row(_Json copy, String list, int index) =>
        (copy[list] as List<dynamic>)[index] as _Json;

    _Json byId(_Json copy, String list, String id) => [
      for (final row in _rows(copy, list))
        if (row['id'] == id) row,
    ].single;

    expectRed('formatVersion 1', (c) => c['formatVersion'] = 1);
    expectRed('formatVersion 3', (c) => c['formatVersion'] = 3);
    test('phase 3 fails and asks for a mirror update', () {
      final copy = _deepCopy(registry)..['phase'] = 3;
      expect(
        () => _checkMirror(copy),
        throwsA(
          isA<TestFailure>().having(
            (f) => f.message,
            'message',
            contains('update the mirror'),
          ),
        ),
      );
    });
    expectRed('unknown top-level key', (c) => c['policies'] = <dynamic>[]);
    expectRed('missing top-level key', (c) => c.remove('notes'));
    expectRed('missing values section', (c) => c.remove('values'));
    expectRed(
      'unknown key in an algorithm',
      (c) => row(c, 'algorithms', 0)['security'] = 128,
    );
    expectRed(
      'unknown length',
      (c) =>
          (byId(c, 'algorithms', '0x0181')['lengths'] as _Json)['ciphertext'] =
              32,
    );
    expectRed(
      'unknown key in a suite',
      (c) => row(c, 'suites', 0)['kem'] = '0x0101',
    );
    expectRed(
      'unknown size',
      (c) => (row(c, 'suites', 0)['sizes'] as _Json)['frameSize'] = 1,
    );
    expectRed(
      'unknown key in a signature scheme',
      (c) => row(c, 'signatureSchemes', 0)['prefix'] = 'rp-sig-v1',
    );
    expectRed(
      'changed length',
      (c) =>
          (byId(c, 'algorithms', '0x0301')['lengths'] as _Json)['nonce'] = 24,
    );
    expectRed(
      'changed role',
      (c) => byId(c, 'algorithms', '0x0181')['role'] = 'KEM',
    );
    expectRed(
      'unknown role',
      (c) => byId(c, 'algorithms', '0x0181')['role'] = 'MAC',
    );
    expectRed(
      'removed algorithm',
      (c) => (c['algorithms'] as List<dynamic>).removeAt(1),
    );
    expectRed('added suite', (c) {
      final added = _deepCopy(row(c, 'suites', 0))
        ..['id'] = '0x0102'
        ..['name'] = 'L-C2';
      (c['suites'] as List<dynamic>).add(added);
    });
    expectRed(
      'removed suite',
      (c) => (c['suites'] as List<dynamic>).removeLast(),
    );
    expectRed('changed suite id', (c) => row(c, 'suites', 0)['id'] = '0x0102');
    expectRed('lower-case id', (c) => row(c, 'suites', 0)['id'] = '0x010a');
    expectRed('changed suite name', (c) => row(c, 'suites', 0)['name'] = 'L-X');
    expectRed(
      'layer that contradicts the id',
      (c) => row(c, 'suites', 0)['layer'] = 'ONION',
    );
    expectRed(
      'changed key agreement algorithm',
      (c) => (row(c, 'suites', 0)['keyAgreement'] as _Json)['algorithms'] = [
        '0x0101',
      ],
    );
    expectRed(
      'changed key agreement role',
      (c) => (row(c, 'suites', 0)['keyAgreement'] as _Json)['role'] = 'KEM',
    );
    expectRed(
      'changed aead',
      (c) => byId(c, 'suites', '0x0301')['aead'] = '0x0401',
    );
    expectRed(
      'changed cellSize',
      (c) => (byId(c, 'suites', '0x0201')['sizes'] as _Json)['cellSize'] = 1024,
    );
    expectRed(
      'cellSize on a non-onion suite',
      (c) => (row(c, 'suites', 0)['sizes'] as _Json)['cellSize'] = 2048,
    );
    expectRed(
      'changed signature scheme name',
      (c) => row(c, 'signatureSchemes', 0)['name'] = 'S-H',
    );
    expectRed(
      'changed signature encoding',
      (c) => row(c, 'signatureSchemes', 0)['signatureEncoding'] = 'composite',
    );
    expectRed(
      'added signature algorithm',
      (c) => (row(c, 'signatureSchemes', 0)['algorithms'] as List<dynamic>).add(
        '0x0201',
      ),
    );
    expectRed(
      'changed test-only range',
      (c) => (c['testOnlySuiteIds'] as _Json)['first'] = '0xFE00',
    );

    // Same lengths, other algorithm: only the name tells them apart.
    expectRed(
      'AES-256-GCM id renamed to ChaCha20-Poly1305',
      (c) => byId(c, 'algorithms', '0x0301')['name'] = 'ChaCha20-Poly1305',
    );
    expectRed(
      'HKDF-SHA-256 id renamed to HKDF-BLAKE2s-256',
      (c) => byId(c, 'algorithms', '0x0401')['name'] = 'HKDF-BLAKE2s-256',
    );
    expectRed('changed generatedFrom', (c) => c['generatedFrom'] = 'x');

    // The signature rows and the values.
    expectRed(
      'changed signature length of ML-DSA',
      (c) =>
          (byId(c, 'algorithms', '0x0203')['lengths'] as _Json)['signature'] =
              4628,
    );
    expectRed(
      'renamed ML-DSA',
      (c) => byId(c, 'algorithms', '0x0203')['name'] = 'ML-DSA-65 (FIPS 204)',
    );
    expectRed(
      'renamed hybrid KEM',
      (c) => byId(c, 'algorithms', '0x0120')['name'] = 'RP-MLKEM768-X25519',
    );
    expectRed(
      'new algorithm row',
      (c) => (c['algorithms'] as List<dynamic>).add({
        'id': '0x0211',
        'name': 'SLH-DSA-SHAKE-256s (FIPS 205)',
        'role': 'SIG',
        'lengths': {
          'publicKey': 64,
          'privateKey': 96,
          'seed': 96,
          'signature': 29792,
        },
      }),
    );
    expectRed(
      'removed hash algorithm',
      (c) => (c['algorithms'] as List<dynamic>).removeWhere(
        (r) => (r as _Json)['id'] == '0x0502',
      ),
    );
    expectRed(
      'changed cellSize of the drill onion suite',
      (c) => (byId(c, 'suites', '0x0202')['sizes'] as _Json)['cellSize'] = 4096,
    );
    expectRed(
      'changed aead of a phase-2 suite',
      (c) => byId(c, 'suites', '0x0111')['aead'] = '0x0302',
    );
    expectRed(
      'new suite row',
      (c) => (c['suites'] as List<dynamic>).add(
        _deepCopy(byId(c, 'suites', '0x0111'))
          ..['id'] = '0x0113'
          ..['name'] = 'L-H3',
      ),
    );
    expectRed(
      'removed phase-2 suite',
      (c) => (c['suites'] as List<dynamic>).removeWhere(
        (r) => (r as _Json)['id'] == '0x0112',
      ),
    );
    _Json values(_Json c) => c['values'] as _Json;
    expectRed(
      'changed fixed-purpose algorithm',
      (c) => (values(c)['fixedPurpose'] as _Json)['updateDigest'] = '0x0501',
    );
    expectRed(
      'new key in a values section',
      (c) => (values(c)['fixedPurpose'] as _Json)['pairing'] = '0x0501',
    );
    expectRed(
      'unknown values key',
      (c) => values(c)['quotas'] = <String, Object?>{},
    );
    expectRed('removed values key', (c) => values(c).remove('limits'));
    expectRed(
      'new limit',
      (c) => (values(c)['limits'] as _Json)['maxBundleBytes'] = 65536,
    );
    expectRed(
      'changed limit',
      (c) => (values(c)['limits'] as _Json)['powLeadingZeroBits'] = 7,
    );
    expectRed(
      'changed limit Dart does not use yet',
      (c) => (values(c)['limits'] as _Json)['handshakeEarlyFramesMaxBytes'] =
          65537,
    );
    expectRed(
      'removed handshake deadline',
      (c) =>
          (values(c)['lifetimes'] as _Json).remove('handshakeDeadlineSeconds'),
    );
    expectRed(
      'removed lifetime',
      (c) =>
          (values(c)['lifetimes'] as _Json).remove('bundleMaxLifetimeSeconds'),
    );
    expectRed(
      'changed algorithms of a root profile',
      (c) =>
          ((values(c)['rootProfiles'] as _Json)['root-v1']
              as _Json)['algorithms'] = [
            '0x0201',
          ],
    );
    expectRed(
      'removed root profile',
      (c) => (values(c)['rootProfiles'] as _Json).remove('root-testnet'),
    );
    expectRed(
      'new anchor set member',
      (c) =>
          ((values(c)['anchorSets'] as _Json)['anchor-node-v1']
                  as List<dynamic>)
              .add('0x0211'),
    );
    expectRed(
      'removed signature set',
      (c) => (values(c)['signatureSets'] as _Json).remove('S-H'),
    );
    expectRed('values is not an object', (c) => c['values'] = <dynamic>[]);

    // The lists in this file are part of the comparison: dropping an entry
    // (or listing a row Dart also implements) is red.
    expectRed('two suites swapped (L-H1, L-H2)', (c) {
      final list = c['suites'] as List<dynamic>;
      final a = list.indexWhere((r) => (r as _Json)['id'] == '0x0111');
      final b = list.indexWhere((r) => (r as _Json)['id'] == '0x0112');
      final tmp = list[a];
      list[a] = list[b];
      list[b] = tmp;
    });
    expectRed('two algorithms swapped (ML-DSA, SLH-DSA)', (c) {
      final list = c['algorithms'] as List<dynamic>;
      final a = list.indexWhere((r) => (r as _Json)['id'] == '0x0203');
      final b = list.indexWhere((r) => (r as _Json)['id'] == '0x0210');
      final tmp = list[a];
      list[a] = list[b];
      list[b] = tmp;
    });

    test('a row or value in neither place is red', () {
      final red = throwsA(isA<TestFailure>());
      // No algorithm row is listed any more: a Dart row taken away leaves the
      // registry's row in neither place.
      expect(
        () => _checkMirror(
          registry,
          algorithms: [
            for (final row in StandardSuites.algorithms)
              if (row.id != StandardSuites.slhDsaSha2256s) row,
          ],
        ),
        red,
      );
      expect(
        () => _checkMirror(
          registry,
          dartValues: {..._dartValues}..remove('limits'),
        ),
        red,
      );
      expect(
        () => _checkMirror(
          registry,
          dartValues: {..._dartValues}..remove('anchorSets'),
        ),
        red,
      );
    });

    test('a value in neither place, or a changed Dart value, is red', () {
      final red = throwsA(isA<TestFailure>());
      expect(() => _checkMirror(registry, dartValues: const {}), red);
      expect(
        () => _checkMirror(
          registry,
          dartValues: {
            'fixedPurpose': {
              ..._dartValues['fixedPurpose']! as Map<String, String>,
              'updateDigest': '0x0501',
            },
          },
        ),
        red,
      );
    });

    test('a limit or lifetime in neither place, in both, or listed without '
        'the registry having it, is red', () {
      final red = throwsA(isA<TestFailure>());
      expect(() => _checkMirror(registry, notImplementedLimits: const {}), red);
      expect(
        () => _checkMirror(
          registry,
          notImplementedLifetimes: {'handshakeOtherDeadlineSeconds': 1},
        ),
        red,
      );
      expect(
        () => _checkMirror(
          registry,
          notImplementedLimits: {
            ..._notImplementedLimits,
            'policyMaxRules': StandardSuites.policyLimits.maxRules,
          },
        ),
        red,
      );
      expect(
        () => _checkMirror(
          registry,
          notImplementedLifetimes: {
            ..._notImplementedLifetimes,
            'bundleRenewAfterSeconds':
                StandardSuites.bundleLimits.renewAfterSeconds,
          },
        ),
        red,
      );
      expect(
        () => _checkMirror(
          registry,
          notImplementedLimits: {
            ..._notImplementedLimits,
            'handshakeOtherMaxBytes': 1,
          },
        ),
        red,
      );
    });

    test('a row listed as not implemented and implemented is red', () {
      expect(
        () => _checkMirror(
          registry,
          notImplementedAlgorithms: [
            ..._notImplementedAlgorithms,
            StandardSuites.algorithms.first.toJson(),
          ],
        ),
        throwsA(isA<TestFailure>()),
      );
    });

    test('a not-implemented entry the registry lacks is red', () {
      expect(
        () => _checkMirror(
          registry,
          notImplementedSignatureSchemes: [
            {
              'name': 'S-H',
              'algorithms': ['0x0201', '0x0203'],
              'signatureEncoding': 'composite',
            },
          ],
        ),
        throwsA(isA<TestFailure>()),
      );
    });

    test('changed descriptive text is NOT a divergence', () {
      final copy = _deepCopy(registry);
      copy['notes'] = <dynamic>[];
      row(copy, 'suites', 0)['purpose'] = 'x';
      row(copy, 'signatureSchemes', 0)['usedFor'] = 'x';
      _checkMirror(copy);
    });

    // An AEAD row under the id of the DH algorithm 0x0181, in both the JSON
    // copy and the Dart rows.
    const sameIdOtherRole = AlgorithmRow(
      id: StandardSuites.x25519Raw,
      name: 'AES-256-GCM',
      role: AlgorithmRole.aead,
      keyLength: 32,
      nonceLength: 12,
      tagLength: 16,
    );
    _Json withAlgorithm(AlgorithmRow added) {
      final copy = _deepCopy(registry);
      (copy['algorithms'] as List<dynamic>).add(_deepCopy(added.toJson()));
      return copy;
    }

    test('same id, other role is a new algorithm, not a duplicate', () {
      _checkMirror(
        withAlgorithm(sameIdOtherRole),
        algorithms: [...StandardSuites.algorithms, sameIdOtherRole],
        algorithmOrder: [..._algorithmOrder, '0x0181 AEAD'],
      );
    });

    test('same id and same role is a duplicate', () {
      final aead = StandardSuites.algorithms.firstWhere(
        (row) => row.id == StandardSuites.aes256Gcm,
      );
      expect(
        () => _checkMirror(
          withAlgorithm(aead),
          algorithms: [...StandardSuites.algorithms, aead],
        ),
        throwsA(
          isA<TestFailure>().having(
            (f) => f.message,
            'message',
            contains('duplicate algorithm 0x0301 AEAD'),
          ),
        ),
      );
    });

    test('a changed, added or removed Dart row', () {
      final red = throwsA(isA<TestFailure>());
      const aead = StandardSuites.aes256Gcm;
      expect(
        () => _checkMirror(
          registry,
          algorithms: [
            for (final row in StandardSuites.algorithms)
              if (row.id == aead)
                const AlgorithmRow(
                  id: aead,
                  name: 'AES-256-GCM',
                  role: AlgorithmRole.aead,
                  keyLength: 32,
                  nonceLength: 12,
                  tagLength: 12,
                )
              else
                row,
          ],
        ),
        red,
      );
      expect(
        () => _checkMirror(
          registry,
          suites: [
            ...StandardSuites.suites,
            const SuiteRow(
              id: SuiteId(0x0302),
              name: 'E-C2',
              layer: Layer.e2e,
              keyAgreement: StandardSuites.x25519Raw,
              aead: aead,
              kdf: StandardSuites.hkdfSha256,
            ),
          ],
        ),
        red,
      );
      expect(
        () => _checkMirror(registry, suites: StandardSuites.suites.sublist(1)),
        red,
      );
      expect(() => _checkMirror(registry, signatureSchemes: const []), red);
    });
  });
}
