/// Mirror test (MS-CA spec acceptance criterion "the Dart mirror test fails
/// on divergence"): the Dart registry — the rows in
/// `lib/src/crypto/suite/standard_suites.dart` and what the port
/// implementations behind them really do — against
/// `crypto-registry/crypto-registry.json`, the registry `redpandaj`
/// generates from `im.redpanda.crypto.suite.StandardSuites`, vendored by
/// `tool/sync_crypto_registry.sh`.
///
/// Any difference in either direction is a failure: an id, a role, a length,
/// a layer, an algorithm of a suite, a size, a signature scheme, a row that
/// only one side has, and any key or format version this test does not know
/// (so that an upstream schema extension cannot pass unnoticed).
///
/// Not compared — the registry's own prose, listed in the `_ignored…`
/// constants below. Every other key must be known here, so a new field is
/// never ignored by accident. `phase` must be 1: this is the phase 1 mirror,
/// and `generatedFrom` must name the Java class the mirror follows.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/provider/standard_crypto_provider.dart';
import 'package:redpanda_light_client/src/crypto/suite/suite.dart';
import 'package:test/test.dart';

import 'support/hex.dart';
import 'vectors/generated_vectors.dart';

/// The `formatVersion` whose schema the key sets below describe.
const _understoodFormatVersion = 1;

/// The MS-CA phase whose registry the Dart rows mirror.
const _mirroredPhase = 1;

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

/// Row by row: the same identifiers in the same order, then every compared
/// field. [identifier] names a row.
void _expectSameRows(
  String what,
  Object? Function(Map<String, Object?> row) identifier,
  List<Map<String, Object?>> dart,
  List<_Json> json,
  Set<String> ignored,
) {
  expect(
    [for (final row in json) identifier(row)],
    [for (final row in dart) identifier(row)],
    reason:
        '$what: crypto-registry.json (actual) and the Dart StandardSuites '
        '(expected) do not list the same rows in the same order',
  );
  for (var i = 0; i < dart.length; i++) {
    expect(
      _without(json[i], ignored),
      _without(dart[i], ignored),
      reason:
          '$what ${identifier(dart[i])}: crypto-registry.json (actual) '
          'differs from the Dart row (expected)',
    );
  }
}

/// Everything that needs no port call: schema, rows, ids and the test-only
/// range. Fails the test on the first difference.
void _checkMirror(
  _Json registry, {
  List<AlgorithmRow> algorithms = StandardSuites.algorithms,
  List<SuiteRow> suites = StandardSuites.suites,
  List<SignatureSetRow> signatureSets = StandardSuites.signatureSets,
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
  // Only this comparison accepts that today: SuiteRegistry resolves
  // algorithms by id alone and rejects a second row with the same id, so a
  // registry with such a row fails the suites test of this file. Intentional
  // until SuiteRegistry keys algorithms by (id, role) as well.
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
    jsonAlgorithms,
    _ignoredAlgorithmKeys,
  );
  _expectSameRows(
    'suite',
    (row) => row['id'],
    [for (final row in suites) row.toJson()],
    jsonSuites,
    _ignoredSuiteKeys,
  );
  _expectSameRows(
    'signature scheme',
    (row) => row['name'],
    [for (final row in signatureSets) row.toJson()],
    jsonSchemes,
    _ignoredSignatureSchemeKeys,
  );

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
/// must resolve. `digest` has no registry role of its own: the KDF row's id
/// is also the suite's hash (`lengths.hash`). Pinned against the interface
/// by the test 'the probe table lists every lookup of CryptoProvider'.
Map<String, ({String role, Object Function(AlgId) of})> _providerLookups(
  CryptoProvider provider,
) => {
  'diffieHellman': (role: 'DH', of: provider.diffieHellman),
  'signer': (role: 'SIG', of: provider.signer),
  'verifier': (role: 'SIG', of: provider.verifier),
  'aead': (role: 'AEAD', of: provider.aead),
  'kdf': (role: 'KDF', of: provider.kdf),
  'digest': (role: 'KDF', of: provider.digest),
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

Uint8List _pattern(int length, int start) =>
    Uint8List.fromList(List<int>.generate(length, (i) => (start + i) & 0xff));

void main() {
  final registry = _loadRegistry();
  final provider = StandardCryptoProvider();
  final argumentError = throwsA(isA<ArgumentError>());

  AlgId algId(_Json row) => AlgId(_id(row['id'], 'algorithm'));
  List<_Json> algorithmsOf(String role) => [
    for (final row in _rows(registry, 'algorithms'))
      if (row['role'] == role) row,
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
    test('every role of the registry is covered by a port test below', () {
      expect(
        {for (final row in _rows(registry, 'algorithms')) row['role']},
        {'DH', 'SIG', 'AEAD', 'KDF'},
      );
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
          source.replaceFirst(anchor, '$anchor  Kem kem(AlgId id);\n'),
        ),
        throwsA(isA<TestFailure>()),
      );
      expect(
        () => _expectProbeTableCoversProvider(
          source.replaceFirst(anchor, '$anchor  Kem kem(AlgId id, int n);\n'),
        ),
        throwsA(isA<TestFailure>()),
      );
    });

    // The production provider has no enumeration API, so every u16 id is
    // probed in every lookup role: an id counts as resolvable when the lookup
    // returns instead of throwing UnknownCryptoIdError. The resolvable
    // (id, role) pairs must be exactly the registry's algorithm rows, so an
    // adapter wired into the provider without a registry row (or a row
    // without an adapter) is red.
    test('the provider resolves exactly the registry\'s (id, role) pairs, '
        'probed over all 65536 ids per lookup', () {
      final lookups = _providerLookups(provider);
      for (final MapEntry(key: name, value: lookup) in lookups.entries) {
        final resolvable = <String>{};
        for (var id = 0; id <= 0xffff; id++) {
          try {
            lookup.of(AlgId(id));
          } on UnknownCryptoIdError {
            continue;
          }
          resolvable.add(
            '0x${id.toRadixString(16).toUpperCase().padLeft(4, '0')}',
          );
        }
        expect(
          resolvable,
          {for (final row in algorithmsOf(lookup.role)) row['id']},
          reason:
              'provider.$name resolves these ids; the registry lists these '
              'ids with role ${lookup.role}',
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
        final pair = await signer.deriveKeyPair(_pattern(seed, 1), '');
        expect(pair.publicKey.bytes, hasLength(lengths['publicKey'] as int));
        expect(pair.privateKey.bytes, hasLength(lengths['privateKey'] as int));
        expect(
          await signer.sign(pair.privateKey, _pattern(5, 0)),
          hasLength(lengths['signature'] as int),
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
        expect(provider.digest(algId(row)).length, hash, reason: reason);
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

    test('suites: the registry resolves every id to ports with the listed '
        'algorithms and sizes, and ships nothing else', () {
      final suites = SuiteRegistry.standard(provider);
      final jsonSuites = _rows(registry, 'suites');
      for (final row in jsonSuites) {
        final id = SuiteId(_id(row['id'], 'suite'));
        final sizes = row['sizes'] as _Json;
        final DiffieHellman dh;
        final Aead aead;
        final Kdf kdf;
        switch (row['layer']) {
          case 'LINK':
            final suite = suites.link(id);
            (dh, aead, kdf) = (suite.dh, suite.aead, suite.kdf);
            expect(sizes, isEmpty, reason: '${row['name']} sizes');
          case 'ONION':
            final suite = suites.onion(id);
            (dh, aead, kdf) = (suite.dh, suite.aead, suite.kdf);
            expect(sizes, {
              'cellSize': suite.cellSize,
            }, reason: '${row['name']} sizes');
          case 'E2E':
            final suite = suites.e2e(id);
            (dh, aead, kdf) = (suite.dh, suite.aead, suite.kdf);
            expect(sizes, isEmpty, reason: '${row['name']} sizes');
          default:
            fail('suite ${row['id']} has the unknown layer ${row['layer']}');
        }
        final keyAgreement = row['keyAgreement'] as _Json;
        expect(keyAgreement['role'], 'DH', reason: '${row['name']}');
        expect(
          [
            for (final id in keyAgreement['algorithms'] as List<dynamic>)
              AlgId(_id(id, 'key agreement')),
          ],
          [dh.id],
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

    test('signature schemes: the registry resolves every name to the listed '
        'algorithms; "raw" = the RFC 8032 signature over the message as '
        'given', () async {
      final suites = SuiteRegistry.standard(provider);
      for (final row in _rows(registry, 'signatureSchemes')) {
        final name = row['name'] as String;
        final schemes = suites.signatureSet(name);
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

    expectRed('formatVersion 2', (c) => c['formatVersion'] = 2);
    test('phase 2 fails and asks for a mirror update', () {
      final copy = _deepCopy(registry)..['phase'] = 2;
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
    expectRed(
      'unknown key in an algorithm',
      (c) => row(c, 'algorithms', 0)['security'] = 128,
    );
    expectRed(
      'unknown length',
      (c) => (row(c, 'algorithms', 0)['lengths'] as _Json)['ciphertext'] = 32,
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
      (c) => (row(c, 'algorithms', 2)['lengths'] as _Json)['nonce'] = 24,
    );
    expectRed('changed role', (c) => row(c, 'algorithms', 0)['role'] = 'KEM');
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
    expectRed('changed aead', (c) => row(c, 'suites', 2)['aead'] = '0x0401');
    expectRed(
      'changed cellSize',
      (c) => (row(c, 'suites', 1)['sizes'] as _Json)['cellSize'] = 1024,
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
      (c) => row(c, 'algorithms', 2)['name'] = 'ChaCha20-Poly1305',
    );
    expectRed(
      'HKDF-SHA-256 id renamed to HKDF-BLAKE2s-256',
      (c) => row(c, 'algorithms', 3)['name'] = 'HKDF-BLAKE2s-256',
    );
    expectRed('changed generatedFrom', (c) => c['generatedFrom'] = 'x');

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
      expect(() => _checkMirror(registry, signatureSets: const []), red);
    });
  });
}
