/// The crypto import rule as a ratchet (MS-CA spec §8.1 and acceptance
/// criterion 2; PLAN §2 "Import-Regel").
///
/// Scope: the package's `lib/`, `bin/`, `tool/` and the app's `lib/`,
/// `integration_test/` and `tool/` — everything that ships or drives the
/// shipped code.
///
///  * Crypto packages are imported or exported only under
///    `lib/src/crypto/provider/`.
///  * Files under `crypto/provider/` are imported only from `provider/` and
///    from the composition root `crypto_root.dart`, and exported by nobody
///    else — not by the root, not by the barrel. The app cannot reach them.
///  * `api/` imports only `dart:`; `suite/` only `dart:`, `api/` and
///    `package:meta` (for `@visibleForTesting`).
///  * The public top-level names of `provider/` (classes, functions,
///    variables, typedefs), and `CryptoUtils` with its companion types, are
///    not used outside `provider/` and the root.
///  * `StandardSuites` is used only in `suite/` and the root, and no id is
///    made from a literal outside `api/`, `suite/`, `provider/` and the
///    root: no `AlgId(…)`/`SuiteId(…)`, no `AlgId.new`/`SuiteId.new`, no
///    `readFrom([…])` of a list literal (spec §8.2). That covers the plain
///    ways to name an algorithm constant. It is a text check, not a proof:
///    comparing `id.toString()` or `id.toBytes()` with a literal, or
///    decoding a constant defined elsewhere, is not detected and stays a
///    matter of review.
///  * Every directive URI resolves to a library the rule can classify.
///  * The composition root declares exactly the public names on a positive
///    list and names a provider type only inside function bodies; the
///    barrel and `crypto_testing.dart` export exactly the listed names.
///  * A library of `api/`, `suite/` or the root is exported only by the
///    barrel, `crypto_testing.dart`, `api/` (of `api/`) and `suite/` (of
///    `suite/`), so no protocol file the barrel re-exports in full can
///    bypass its `show` lists.
///  * The testing-only entry points (`overrideCryptoForTesting`,
///    `resetCryptoForTesting`, `CryptoRoot.standard`/`.of`/`.fromRegistry`,
///    `SuiteRegistry.withTestSuites`, the library `crypto_testing.dart`) are
///    not used in scope.
///  * A top-level alias of a legacy symbol (typedef, variable, getter,
///    expression-bodied function) is always reported, and so is every use
///    of the name it introduces — the pinned counts cannot be kept by
///    renaming.
///  * `Random()`/`Random.secure()` outside `provider/` only at the places
///    in [directRandomUses].
///
/// Directives are found wherever they stand (no whitespace after the
/// keyword, metadata or `library;` before it, several on one line), so
/// `// dart format off` cannot hide one.
///
/// Tests (`test/`) are out of scope on purpose: golden and differential
/// tests need a reference that is independent of the code under test.
///
/// **Ratchet.** [legacyUses] lists the files that still break the rule and
/// pins, per file, exactly what is grandfathered: each imported crypto
/// package with the number of directives, and each `CryptoUtils`-family
/// symbol with the number of occurrences in code. The test fails when a
/// file not on the list breaks the rule, when a listed file has **more**
/// uses or another kind of use than pinned, **and** when it has fewer (lower
/// the number, or remove the entry when the file is clean) — so the pinned
/// uses can only shrink, and the list cannot go stale. Other kinds of
/// violation are never grandfathered. The step that dissolves `CryptoUtils`
/// empties the list.
///
/// What a pin does not see: in a listed file that already imports a crypto
/// package, further calls into that package (another `sha256.convert`). The
/// import is pinned, its uses are not; that gap closes when the file leaves
/// the list.
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/import_rule.dart';

/// Packages that implement cryptographic primitives (ciphers, signatures,
/// key agreement, KDFs, hashes). Only `crypto/provider/` may import them.
///
/// The first two are dependencies today. The others are listed so that
/// adding one of them is covered without touching this test.
const Set<String> cryptoPackages = {
  'crypto',
  'cryptography',
  // Not dependencies (yet):
  'cryptography_flutter',
  'cryptography_plus',
  'cryptography_flutter_plus',
  'pointycastle',
  'pqcrypto',
  'post_quantum_crypto',
  'tom_pqc',
  'oqs',
  'liboqs',
  'sodium',
  'sodium_libs',
  'flutter_sodium',
  'pinenacl',
  'encrypt',
  'hashlib',
  'webcrypto',
  'ed25519_edwards',
  'x25519',
};

/// Every other dependency of the two manifests.
///
/// Encoding and storage packages are deliberately here: `hex` and `bs58`
/// (and `convert`) only change the representation of bytes, and `drift`,
/// `sqlite3`, `shared_preferences` (and `flutter_secure_storage`) store
/// them. The rule is about the algorithms that crypto agility must be able
/// to swap — those are the ones behind the ports. `uuid` generates ids, not
/// key material.
const Set<String> nonCryptoPackages = {
  // packages/redpanda_light_client/pubspec.yaml
  'collection',
  'equatable',
  'hex',
  'protobuf',
  'fixnum',
  'bs58',
  'meta',
  'lints',
  'test',
  'mocktail',
  'path',
  'protoc_plugin',
  // pubspec.yaml (app)
  'flutter',
  'cupertino_icons',
  'flutter_riverpod',
  'riverpod_annotation',
  'path_provider',
  'go_router',
  'google_fonts',
  'uuid',
  'check_internet_connection',
  'drift',
  'sqlite3_flutter_libs',
  'drift_flutter',
  'qr_flutter',
  'redpanda_light_client',
  'mobile_scanner',
  'shared_preferences',
  'sentry',
  'flutter_test',
  'flutter_lints',
  'sqlite3',
  'build_runner',
  'drift_dev',
  'integration_test',
};

const _pkg = 'packages/redpanda_light_client/lib/src';

/// The files that still break the rule: file → pinned use → count.
///
/// A pinned use is `package:<crypto package>` (count: directives that
/// import or export it) or a symbol of the legacy `crypto_utils.dart`
/// (count: occurrences in code, comments and strings excluded).
///
/// One entry per file. When you migrate a file completely, delete its entry
/// and lower [legacyFileCount] by one; when you migrate part of it, lower
/// its numbers to what the failing test prints. Never add an entry and never
/// raise a number.
const Map<String, Map<String, int>> legacyUses = {
  // The class itself: imports package:cryptography, declares the symbols.
  '$_pkg/crypto/crypto_utils.dart': {
    'package:cryptography': 1,
    'CryptoUtils': 2,
    'Ed25519KeyPairBytes': 5,
    'X25519KeyPairBytes': 5,
    'GcmAuthenticationException': 4,
  },
  // LINK
  '$_pkg/security/gcm_framed_codec.dart': {
    'CryptoUtils': 17,
    'GcmAuthenticationException': 1,
  },
  '$_pkg/network/active_peer.dart': {'CryptoUtils': 3, 'X25519KeyPairBytes': 1},
  '$_pkg/models/key_pair.dart': {
    'CryptoUtils': 2,
    'Ed25519KeyPairBytes': 1,
    'X25519KeyPairBytes': 1,
  },
  '$_pkg/models/node_id.dart': {'package:crypto': 1, 'CryptoUtils': 1},
  // ONION
  '$_pkg/garlic/garlic_builder.dart': {'CryptoUtils': 17},
  '$_pkg/garlic/rgb_builder.dart': {'CryptoUtils': 1},
  // E2E
  '$_pkg/crypto/ratchet.dart': {'CryptoUtils': 24},
  '$_pkg/crypto/message_crypto_v3.dart': {'CryptoUtils': 8},
  '$_pkg/crypto/message_crypto_v4.dart': {'CryptoUtils': 17},
  '$_pkg/crypto/group_crypto.dart': {'CryptoUtils': 45},
  'lib/services/group_service.dart': {'CryptoUtils': 5},
  // Signatures / direct identities
  '$_pkg/crypto/oh_keypair.dart': {'CryptoUtils': 4, 'Ed25519KeyPairBytes': 1},
  '$_pkg/crypto/channel_rendezvous.dart': {
    'package:crypto': 1,
    'CryptoUtils': 19,
  },
  '$_pkg/crypto/rendezvous_manager.dart': {'CryptoUtils': 1},
  '$_pkg/domain/channel.dart': {'package:crypto': 1, 'CryptoUtils': 2},
  '$_pkg/client/redpanda_light_client.dart': {
    'CryptoUtils': 12,
    'GcmAuthenticationException': 2,
  },
  // sha256 from package:crypto only.
  '$_pkg/diagnostics/rp_diag.dart': {'package:crypto': 1},
};

/// The number of entries in [legacyUses]. The only number that depends on
/// the length of the list; it exists so that adding an entry takes a second,
/// deliberate edit. Lower it with every entry you delete.
const int legacyFileCount = 18;

/// The public top-level declarations of the composition root, which the
/// barrel and `crypto_testing.dart` re-export by name. A new public name
/// there is a deliberate change of what the app can reach: add it here and
/// to the `show` list it belongs to.
const Set<String> compositionRootPublicNames = {
  'CryptoRoot',
  'crypto',
  'overrideCryptoForTesting',
  'resetCryptoForTesting',
};

/// What the barrel `redpanda_light_client.dart` exports of the crypto core:
/// library → `show` list. Exactly what the app's production code needs.
const Map<String, Set<String>> barrelCryptoExports = {
  'src/crypto/api/api.dart': {'AeadAuthenticationException'},
  'src/crypto/crypto_root.dart': {'CryptoRoot', 'crypto'},
};

/// What `crypto_testing.dart` exports, for tests only.
const Map<String, Set<String>> testingLibraryExports = {
  'src/crypto/api/api.dart': {'RandomSource'},
  'src/crypto/crypto_root.dart': {
    'CryptoRoot',
    'overrideCryptoForTesting',
    'resetCryptoForTesting',
  },
};

/// The places outside `provider/` that make a `dart:math` random generator
/// themselves (`Random()`, `Random.secure()`): file → number of
/// constructions. Randomness for keys, nonces and ids goes through
/// `crypto.random`; these are the call sites that existed before the ports
/// and were not migrated (see CLAUDE.md "Randomness outside the ports").
///
/// Never add a file and never raise a number; lower a number, or delete the
/// entry, when the test says so.
///
/// What the check cannot see: a `Random` passed in from elsewhere (the
/// `random:` parameter of `RendezvousTiming`), a generator behind another
/// name, randomness from `dart:ffi` or the platform, and what a package
/// classified as non-crypto draws internally (`uuid`).
const Map<String, int> directRandomUses = {
  // Nonces of signed mailbox requests, the id of a new mailbox, message
  // ids, jitter.
  '$_pkg/client/redpanda_light_client.dart': 9,
  // Jitter of the rendezvous timers (default of an injectable Random).
  '$_pkg/client/rendezvous_timing.dart': 1,
  // Hop shuffling; not even the secure generator.
  '$_pkg/garlic/hop_selector.dart': 1,
  // Legacy: goes away with CryptoUtils.
  '$_pkg/crypto/crypto_utils.dart': 1,
  // The boot id of the diagnostics (`rp.boot_id`).
  'lib/services/field_diagnostics.dart': 1,
};

/// Whether [target] (see [CryptoImportRule.target]) is a library of the
/// crypto core, or the testing library that re-exports it.
bool _isCryptoCore(String target) =>
    target.startsWith(CryptoImportRule.apiDir) ||
    target.startsWith(CryptoImportRule.suiteDir) ||
    target.startsWith(CryptoImportRule.providerDir) ||
    target == CryptoImportRule.compositionRoot ||
    target == CryptoImportRule.testingLibrary;

/// The exports of the crypto core in the library at [path], read through
/// the rule's own directive scanner (so `hide`, conditional exports,
/// comments and odd spacing are seen): target → `show` names, plus a
/// problem for every such export that has no single `show` list, has a
/// `hide`, or repeats a library (review finding r1-02 F2).
({Map<String, Set<String>> shows, List<String> problems}) _cryptoCoreExports(
  String path,
  String source,
) {
  final shows = <String, Set<String>>{};
  final problems = <String>[];
  for (final directive in scanDartSource(source).directives) {
    if (directive.keyword != 'export') continue;
    for (final uri in directive.uris) {
      final to = CryptoImportRule.target(path, uri);
      if (!_isCryptoCore(to)) continue;
      final combinators = directive.combinators;
      if (combinators.length != 1 || combinators.single.keyword != 'show') {
        problems.add(
          '$directive: an export of the crypto core needs exactly one show '
          'list and no hide',
        );
      } else if (shows.containsKey(to)) {
        problems.add('$directive: $to is exported twice');
      } else {
        shows[to] = combinators.single.names;
      }
    }
  }
  return (shows: shows, problems: problems);
}

/// A [legacyUses] entry as source text, ready to paste.
String _entry(String path, Map<String, int> uses) {
  final key = path.startsWith('$_pkg/')
      ? "'\$_pkg/${path.substring(_pkg.length + 1)}'"
      : "'$path'";
  final pins = [
    for (final use in uses.entries) "'${use.key}': ${use.value}",
  ].join(', ');
  return '$key: {$pins},';
}

/// What the ratchet has to say about the file at [path], given the
/// [findings] of the rule and what is [pinned] for it (null: not listed).
/// Empty when the file is exactly as clean, or as legacy, as pinned.
List<String> ratchetProblems(
  String path,
  List<Finding> findings,
  Map<String, int>? pinned,
) {
  final problems = <String>[
    for (final finding in findings)
      if (finding.pin == null)
        '$path: $finding — this kind of violation is never grandfathered',
  ];
  final actual = pinnedUses(findings);
  final expected = pinned ?? const <String, int>{};
  final grown = <String>[];
  var shrunk = false;
  for (final use in {...actual.keys, ...expected.keys}) {
    final now = actual[use] ?? 0;
    final then = expected[use] ?? 0;
    if (now > then) grown.add('$use: $now, pinned $then');
    if (now < then) shrunk = true;
  }
  if (grown.isNotEmpty) {
    problems.add(
      pinned == null
          ? '$path: new direct crypto in a file that is not on the legacy '
                'list (${grown.join('; ')}) — go through the ports of '
                'crypto_root.dart instead'
          : '$path: a legacy file gained direct crypto (${grown.join('; ')}) '
                '— new code goes through the ports of crypto_root.dart; the '
                'pinned numbers are never raised',
    );
  } else if (pinned != null && actual.isEmpty) {
    problems.add(
      '$path: clean now — delete its entry from legacyUses and lower '
      'legacyFileCount by one',
    );
  } else if (shrunk) {
    problems.add(
      '$path: fewer legacy uses than pinned — lower the entry in '
      'legacyUses to\n      ${_entry(path, actual)}',
    );
  }
  return problems;
}

/// The repo root, whether the test runs from the package directory or from
/// the repo root.
Directory _repoRoot() {
  for (final candidate in const ['.', '../..']) {
    if (File(
          '$candidate/packages/redpanda_light_client/pubspec.yaml',
        ).existsSync() &&
        File('$candidate/pubspec.yaml').existsSync()) {
      return Directory(candidate);
    }
  }
  fail(
    'repo root not found from ${Directory.current.path}: run the test from '
    'the repo root or from packages/redpanda_light_client',
  );
}

/// Repo-relative path (with `/`) → content, of every Dart file in scope.
Map<String, String> _sourcesInScope(Directory root) {
  const scope = [
    'packages/redpanda_light_client/lib',
    'packages/redpanda_light_client/bin',
    'packages/redpanda_light_client/tool',
    'lib',
    'integration_test',
    'tool',
  ];
  final sources = <String, String>{};
  for (final dir in scope) {
    final directory = Directory('${root.path}/$dir');
    if (!directory.existsSync()) continue;
    for (final entity in directory.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final relative = entity.path
          .substring(root.path.length + 1)
          .replaceAll(r'\', '/');
      sources[relative] = entity.readAsStringSync();
    }
  }
  return sources;
}

CryptoImportRule _rule({
  Set<String> providerSymbols = const {'FooAdapter'},
  Set<String> legacyAliases = const {},
}) => CryptoImportRule(
  cryptoPackages: cryptoPackages,
  nonCryptoPackages: nonCryptoPackages,
  providerSymbols: providerSymbols,
  legacyAliases: legacyAliases,
);

Set<Violation> _kinds(String path, String source) => {
  for (final finding in _rule().check(path, source)) finding.violation,
};

void main() {
  group('the repo obeys the rule, except for the legacy list', () {
    late Map<String, String> sources;
    late CryptoImportRule rule;
    late Directory root;

    setUpAll(() {
      root = _repoRoot();
      sources = _sourcesInScope(root);
      rule = _rule(
        providerSymbols: {
          for (final entry in sources.entries)
            if (entry.key.startsWith(CryptoImportRule.providerDir))
              for (final name in CryptoImportRule.declaredTopLevelNames(
                entry.value,
              ))
                if (!name.startsWith('_')) name,
        },
        legacyAliases: {
          for (final source in sources.values)
            ...CryptoImportRule.legacyAliasNames(source),
        },
      );
    });

    test('the scan sees the package, the app and the provider classes', () {
      expect(sources.length, greaterThan(100));
      expect(
        sources.keys,
        containsAll([
          'packages/redpanda_light_client/lib/redpanda_light_client.dart',
          CryptoImportRule.compositionRoot,
          '${CryptoImportRule.providerDir}standard_crypto_provider.dart',
          '${CryptoImportRule.apiDir}ports.dart',
          '${CryptoImportRule.suiteDir}suite_registry.dart',
          'lib/main.dart',
          'integration_test/app_test.dart',
          'tool/emu_duo_e2e/coord_server.dart',
        ]),
      );
      expect(
        rule.providerSymbols,
        containsAll([
          'X25519RawAdapter',
          'Ed25519Adapter',
          'Aes256GcmAdapter',
          'HkdfSha256Adapter',
          'Sha256DigestAdapter',
          'SecureRandomSource',
          'StandardCryptoProvider',
          // Top-level functions count as well.
          'checkLength',
          'checkAlg',
          'checkDeriveArguments',
        ]),
      );
      // A provider class named like an api type would make every user of
      // the api type a violation.
      final apiNames = {
        for (final entry in sources.entries)
          if (!entry.key.startsWith(CryptoImportRule.providerDir))
            ...CryptoImportRule.declaredTypeNames(entry.value),
      };
      expect(rule.providerSymbols.intersection(apiNames), isEmpty);
    });

    test('every dependency of both manifests is classified as crypto or '
        'non-crypto', () {
      final declared = {
        for (final pubspec in const [
          'pubspec.yaml',
          'packages/redpanda_light_client/pubspec.yaml',
        ])
          ...pubspecDependencyNames(
            File('${root.path}/$pubspec').readAsStringSync(),
          ),
      };
      expect(declared, containsAll(['cryptography', 'crypto', 'flutter']));
      expect(declared.length, greaterThan(30));
      final unclassified = declared
          .difference(cryptoPackages)
          .difference(nonCryptoPackages);
      expect(
        unclassified,
        isEmpty,
        reason:
            'New dependency: add it to cryptoPackages (it implements '
            'cryptographic primitives — then only lib/src/crypto/provider/ '
            'may import it) or to nonCryptoPackages in '
            'test/crypto_core/crypto_import_rule_test.dart.',
      );
      expect(
        cryptoPackages.intersection(nonCryptoPackages),
        isEmpty,
        reason: 'a package is either crypto or not',
      );
    });

    test('no file outside the legacy list breaks the rule; every file on it '
        'has exactly the pinned uses', () {
      final problems = <String>[
        for (final entry in sources.entries)
          ...ratchetProblems(
            entry.key,
            rule.check(entry.key, entry.value),
            legacyUses[entry.key],
          ),
        for (final path in legacyUses.keys)
          if (!sources.containsKey(path))
            '$path: on the legacy list but the file is gone — delete its '
                'entry from legacyUses and lower legacyFileCount by one',
      ];
      expect(
        problems,
        isEmpty,
        reason:
            'Crypto import rule (test/crypto_core/crypto_import_rule_test.dart):'
            '\n${problems.join('\n')}\n',
      );
    });

    test('the composition root declares exactly the public names on the '
        'positive list (review finding 6-2)', () {
      final declared = CryptoImportRule.declaredTopLevelNames(
        sources[CryptoImportRule.compositionRoot]!,
      ).where((name) => !name.startsWith('_')).toSet();
      expect(
        declared,
        compositionRootPublicNames,
        reason:
            'crypto_root.dart is exempt from the provider-name check and '
            're-exported; a new public top-level name there needs a '
            'deliberate entry in compositionRootPublicNames',
      );
    });

    test('the barrel exports of the crypto core only what the app needs, '
        'the testing library only the override (review findings 2-5, 6-4)', () {
      const lib = CryptoImportRule.packageLib;
      for (final (file, expected) in [
        ('${lib}redpanda_light_client.dart', barrelCryptoExports),
        (CryptoImportRule.testingLibrary, testingLibraryExports),
      ]) {
        final exports = _cryptoCoreExports(file, sources[file]!);
        expect(exports.problems, isEmpty, reason: file);
        expect(exports.shows, {
          for (final entry in expected.entries) '$lib${entry.key}': entry.value,
        }, reason: file);
      }
      // No library in scope re-exports the crypto core besides these two.
      final reExporters = [
        for (final entry in sources.entries)
          if (!entry.key.startsWith(CryptoImportRule.cryptoDir))
            for (final directive in scanDartSource(entry.value).directives)
              if (directive.keyword == 'export')
                for (final uri in directive.uris)
                  if (CryptoImportRule.target(
                        entry.key,
                        uri,
                      ).startsWith(CryptoImportRule.apiDir) ||
                      CryptoImportRule.target(
                        entry.key,
                        uri,
                      ).startsWith(CryptoImportRule.suiteDir) ||
                      CryptoImportRule.target(entry.key, uri) ==
                          CryptoImportRule.compositionRoot)
                    entry.key,
      ];
      expect(reExporters.toSet(), {
        '${lib}redpanda_light_client.dart',
        CryptoImportRule.testingLibrary,
      });
    });

    test('Random()/Random.secure() outside provider/ only at the listed '
        'places (review finding 2-7)', () {
      final actual = {
        for (final entry in sources.entries)
          if (!entry.key.startsWith(CryptoImportRule.providerDir))
            entry.key: CryptoImportRule.countRandomConstructions(entry.value),
      }..removeWhere((_, count) => count == 0);
      final problems = <String>[
        for (final path in {...actual.keys, ...directRandomUses.keys})
          if ((actual[path] ?? 0) > (directRandomUses[path] ?? 0))
            '$path: ${actual[path]} Random()/Random.secure() constructions, '
                'allowed ${directRandomUses[path] ?? 0} — randomness for '
                'keys, nonces and ids goes through crypto.random'
          else if ((actual[path] ?? 0) < (directRandomUses[path] ?? 0))
            '$path: ${actual[path] ?? 0} Random()/Random.secure() '
                'constructions, fewer than the ${directRandomUses[path]} '
                'listed — lower the number in directRandomUses'
                '${actual[path] == null ? ' (delete the entry)' : ''}',
      ];
      expect(problems, isEmpty, reason: '\n${problems.join('\n')}\n');
    });

    test('the legacy list has legacyFileCount entries and pins only crypto '
        'packages and CryptoUtils symbols', () {
      expect(legacyUses, hasLength(legacyFileCount));
      for (final entry in legacyUses.entries) {
        expect(entry.value, isNotEmpty, reason: entry.key);
        for (final use in entry.value.entries) {
          expect(
            CryptoImportRule.legacySymbols.contains(use.key) ||
                (use.key.startsWith('package:') &&
                    cryptoPackages.contains(use.key.substring(8))),
            isTrue,
            reason: '${entry.key}: ${use.key} cannot be grandfathered',
          );
          expect(use.value, greaterThan(0), reason: '${entry.key}: ${use.key}');
        }
      }
    });
  });

  group('scanner self-test: directives', () {
    List<String> uris(String source) => [
      for (final d in scanDartSource(source).directives)
        for (final uri in d.uris) '${d.keyword} $uri',
    ];

    test('import and export, single and double quotes', () {
      expect(
        uris('''
import 'dart:io';
import "package:crypto/crypto.dart";
export 'src/a.dart';
'''),
        [
          'import dart:io',
          'import package:crypto/crypto.dart',
          'export src/a.dart',
        ],
      );
    });

    test('as, show, hide, deferred', () {
      expect(
        uris('''
import 'package:cryptography/cryptography.dart' as c;
import 'package:crypto/crypto.dart' show sha256;
import 'a.dart' hide B, C;
import 'd.dart' deferred as d;
export 'e.dart' show E hide F;
'''),
        [
          'import package:cryptography/cryptography.dart',
          'import package:crypto/crypto.dart',
          'import a.dart',
          'import d.dart',
          'export e.dart',
        ],
      );
    });

    test('multi-line directives, indentation, and their line numbers', () {
      final directives = scanDartSource('''
// header

import
    'package:crypto/crypto.dart'
    show
        sha256,
        sha512;
  export 'b.dart'
      show B;
''').directives;
      expect(directives.map((d) => d.uris.single), [
        'package:crypto/crypto.dart',
        'b.dart',
      ]);
      expect(directives.map((d) => d.line), [3, 8]);
    });

    test('no whitespace between keyword and URI', () {
      expect(
        uris('''
import'package:cryptography/cryptography.dart';
export'src/a.dart';
part'b.g.dart';
import"c.dart";
import	r'd.dart';
'''),
        [
          'import package:cryptography/cryptography.dart',
          'export src/a.dart',
          'part b.g.dart',
          'import c.dart',
          'import d.dart',
        ],
      );
    });

    test('metadata before a directive, on the same or the previous line', () {
      expect(
        uris('''
@Foo() import 'a.dart';
@foo import 'b.dart';
@pkg.Foo<int>(1, [2], {'k': 3})
import 'c.dart';
@a.b
@Deprecated('x') export 'd.dart';
@Foo()import'e.dart';
'''),
        [
          'import a.dart',
          'import b.dart',
          'import c.dart',
          'export d.dart',
          'import e.dart',
        ],
      );
    });

    test('library; and library name; before a directive on the same line', () {
      expect(uris("library;import 'a.dart';"), ['import a.dart']);
      expect(uris("library; import 'a.dart';"), ['import a.dart']);
      expect(uris("library my.lib; import 'a.dart'; export 'b.dart';"), [
        'import a.dart',
        'export b.dart',
      ]);
      expect(uris("@TestOn('vm') library; import 'a.dart';"), [
        'import a.dart',
      ]);
    });

    test('several directives on one line are all found', () {
      final directives = scanDartSource(
        "import 'a.dart'; import 'package:crypto/crypto.dart';export 'c.dart';"
        "part 'd.dart';\nimport 'e.dart';import'f.dart';",
      ).directives;
      expect(directives.map((d) => '${d.keyword} ${d.uris.single}'), [
        'import a.dart',
        'import package:crypto/crypto.dart',
        'export c.dart',
        'part d.dart',
        'import e.dart',
        'import f.dart',
      ]);
      expect(directives.map((d) => d.line), [1, 1, 1, 1, 2, 2]);
    });

    test('a whole file under `// dart format off` (review finding 2-6/6-1): '
        'the crypto import is seen and reported', () {
      const probe = '''
// dart format off
import'package:cryptography/cryptography.dart';
// dart format on
Object probe() => AesGcm.with256bits();
''';
      expect(uris(probe), ['import package:cryptography/cryptography.dart']);
      expect(_kinds('$_pkg/models/zz_probe.dart', probe), {
        Violation.cryptoPackage,
      });
      expect(
        ratchetProblems(
          '$_pkg/models/zz_probe.dart',
          _rule().check('$_pkg/models/zz_probe.dart', probe),
          null,
        ).single,
        contains('new direct crypto in a file that is not on the legacy list'),
      );
    });

    test('a script tag on the first line is a comment: the directive after '
        'it is seen (review finding r1-02 F1)', () {
      const probe = '''
#!/usr/bin/env dart

import 'package:cryptography/cryptography.dart';
Object probe() => AesGcm.with256bits();
''';
      final directives = scanDartSource(probe).directives;
      expect(directives.map((d) => '${d.keyword} ${d.uris.single}'), [
        'import package:cryptography/cryptography.dart',
      ]);
      expect(directives.single.line, 3);
      expect(uris('﻿$probe'), [
        'import package:cryptography/cryptography.dart',
      ]);
      expect(uris("#!/usr/bin/env dart\nimport 'a.dart';"), ['import a.dart']);
      expect(_kinds('$_pkg/models/zz_shebang.dart', probe), {
        Violation.cryptoPackage,
      });
      // Only a first-line script tag is one; `#!` elsewhere is not hidden
      // behind.
      expect(uris('#!x'), isEmpty);
    });

    test('show and hide combinators are read in order, with their names '
        '(review finding r1-02 F2)', () {
      List<String> combinators(String source) => [
        for (final d in scanDartSource(source).directives)
          [
            for (final c in d.combinators)
              '${c.keyword} ${(c.names.toList()..sort()).join(',')}',
          ].join(' '),
      ];
      expect(
        combinators('''
export 'a.dart' show A, B;
export 'b.dart' hide C;
export 'c.dart';
export 'd.dart' show D hide E;
import 'e.dart' deferred as e show F;
export 'f.dart' if (dart.library.io) 'g.dart' show /* x */ G ,H;
export'h.dart'show I;
'''),
        [
          'show A,B',
          'hide C',
          '',
          'show D hide E',
          'show F',
          'show G,H',
          'show I',
        ],
      );
    });

    test('crypto-core exports of a library: one show list, no hide, read '
        'through the scanner (review finding r1-02 F2)', () {
      const barrel = '${CryptoImportRule.packageLib}redpanda_light_client.dart';
      List<String> problems(String source) =>
          _cryptoCoreExports(barrel, source).problems;
      expect(
        _cryptoCoreExports(barrel, '''
export 'src/models/key_pair.dart';
export 'src/crypto/api/api.dart' show AeadAuthenticationException;
export 'src/crypto/crypto_root.dart' show CryptoRoot, crypto;
''').shows,
        {
          '${CryptoImportRule.apiDir}api.dart': {'AeadAuthenticationException'},
          CryptoImportRule.compositionRoot: {'CryptoRoot', 'crypto'},
        },
      );
      for (final source in [
        "export 'src/crypto/api/api.dart' hide Layer;",
        "export 'src/crypto/crypto_root.dart' hide crypto;",
        "export 'src/crypto/api/api.dart';",
        "export 'src/crypto/api/api.dart' show A hide B;",
        "export 'src/crypto/api/api.dart' show A show B;",
        "export /* c */ 'src/crypto/api/api.dart' hide Layer;",
        "export 'src/x.dart' if (dart.library.io) 'src/crypto/api/api.dart';",
        "export './src/crypto/suite/../api/api.dart' hide Layer;",
        "export 'src/crypto/suite/suites.dart';",
        "export 'src/crypto/provider/x.dart' hide A;",
        "export 'crypto_testing.dart';",
        "export 'src/crypto/api/api.dart' show A;\n"
            "export 'src/crypto/api/api.dart' show B;",
      ]) {
        expect(problems(source), isNotEmpty, reason: source);
      }
    });

    test('conditional imports and exports without whitespace or line '
        'breaks: every URI of the configuration counts', () {
      expect(
        uris(
          "import'stub.dart'if(dart.library.io)'package:crypto/crypto.dart'"
          "if(dart.library.html=='true')'web.dart'as x;"
          "export 'a.dart' if (dart.library.io) 'b.dart' show A;",
        ),
        [
          'import stub.dart',
          'import package:crypto/crypto.dart',
          'import web.dart',
          'export a.dart',
          'export b.dart',
        ],
      );
    });

    test('deferred as, show and hide do not disturb the URI', () {
      expect(
        uris(
          "import'a.dart'deferred as a;import 'b.dart' show B, C hide D;"
          "export'c.dart'hide E;",
        ),
        ['import a.dart', 'import b.dart', 'export c.dart'],
      );
    });

    test('part of is not a directive, with or without whitespace', () {
      expect(
        uris('''
part of'library.dart';
part  of 'library.dart';
part of some.library;
part 'real.g.dart';
'''),
        ['part real.g.dart'],
      );
    });

    test('a directive keyword inside a comment, a string, a body or as a '
        'name does not count', () {
      expect(
        uris("""
/*
import 'package:crypto/crypto.dart';
*/
/* a */ /* import'package:crypto/crypto.dart'; */
const a = "import'package:crypto/crypto.dart';";
const b = '''
library;import 'package:crypto/crypto.dart';
''';
const c = 'x \${1}; import "package:crypto/crypto.dart";';
void f() {
  final import = 'package:crypto/crypto.dart';
  g(); import; 'package:crypto/crypto.dart';
}
int part = 1;
String export() => 'package:crypto/crypto.dart';
final list = [import, 'package:crypto/crypto.dart'];
import 'real.dart';
"""),
        ['import real.dart'],
      );
    });

    test('a directive after a comment or annotation line', () {
      expect(
        uris('''
@TestOn('vm')
library;

/// Doc.
import 'a.dart'; // trailing
/* block */ import 'b.dart';
'''),
        ['import a.dart', 'import b.dart'],
      );
    });

    test('conditional imports yield every alternative', () {
      expect(
        uris('''
import 'stub.dart'
    if (dart.library.io) 'package:cryptography/cryptography.dart'
    if (dart.library.js_interop) 'web.dart';
'''),
        [
          'import stub.dart',
          'import package:cryptography/cryptography.dart',
          'import web.dart',
        ],
      );
    });

    test('part is a directive, part of is not', () {
      expect(
        uris('''
part 'database.g.dart';
part of 'library.dart';
part of some.library;
'''),
        ['part database.g.dart'],
      );
    });

    test('a commented-out import does not count', () {
      expect(
        uris('''
// import 'package:crypto/crypto.dart';
/// import 'package:crypto/crypto.dart';
/* import 'package:crypto/crypto.dart'; */
/*
import 'package:crypto/crypto.dart';
/* nested */
import 'package:cryptography/cryptography.dart';
*/
import 'real.dart';
'''),
        ['import real.dart'],
      );
    });

    test('import text inside a string literal does not count', () {
      expect(
        uris("""
import 'real.dart';
const template = '''
import 'package:crypto/crypto.dart';
''';
const raw = r'''
import 'package:crypto/crypto.dart';
''';
const one = "import 'package:crypto/crypto.dart';";
"""),
        ['import real.dart'],
      );
    });

    test('a comment marker inside a string does not hide what follows', () {
      expect(
        uris('''
const url = 'https://example.org/*';
import 'a.dart';
const other = "// not a comment";
import 'b.dart';
'''),
        ['import a.dart', 'import b.dart'],
      );
    });

    test('raw-string URIs are read', () {
      expect(uris("import r'a.dart';"), ['import a.dart']);
    });

    test('adjacent string literals are one URI', () {
      expect(
        uris("""
import '../crypto/prov' 'ider/ed25519_adapter.dart';
import 'a'
    "b"
    r'c.dart' as abc;
export 'x' 'y.dart' show X;
"""),
        [
          'import ../crypto/provider/ed25519_adapter.dart',
          'import abc.dart',
          'export xy.dart',
        ],
      );
    });

    test('the string a conditional import compares with is not a URI', () {
      expect(
        uris("""
import 'stub.dart'
    if (dart.library.io == 'true') 'io' '.dart'
    if (dart.library.html) 'web.dart';
"""),
        ['import stub.dart', 'import io.dart', 'import web.dart'],
      );
    });
  });

  group('scanner self-test: identifiers', () {
    bool uses(String source) =>
        scanDartSource(source).usesIdentifier('CryptoUtils');

    test('found in code', () {
      expect(uses('final x = CryptoUtils.randomBytes(4);'), isTrue);
      expect(uses('class A { CryptoUtils? u; }'), isTrue);
      expect(uses('void f(List<CryptoUtils> l) {}'), isTrue);
      expect(uses('a(CryptoUtils.keyLength)'), isTrue);
    });

    test('not found in comments', () {
      expect(uses('// CryptoUtils.sign'), isFalse);
      expect(uses('/// Uses [CryptoUtils].\nclass A {}'), isFalse);
      expect(uses('/* CryptoUtils /* CryptoUtils */ CryptoUtils */'), isFalse);
    });

    test('not found in string literals', () {
      expect(uses("const s = 'CryptoUtils';"), isFalse);
      expect(uses('const s = "use CryptoUtils.sign";'), isFalse);
      expect(uses("const s = '''\nCryptoUtils\n''';"), isFalse);
      expect(uses("const s = r'\$CryptoUtils';"), isFalse);
      expect(uses(r"const s = 'escaped \' CryptoUtils';"), isFalse);
      expect(uses(r"const s = '\$CryptoUtils';"), isFalse);
    });

    test('found inside string interpolation', () {
      expect(uses(r"final s = 'n=${CryptoUtils.keyLength}';"), isTrue);
      expect(uses(r"final s = 'n=$CryptoUtils';"), isTrue);
      expect(
        uses(r"""final s = 'a ${m['k'] + "${CryptoUtils.x}"} b';"""),
        isTrue,
      );
    });

    test('code after a string with quotes in an interpolation is still '
        'code', () {
      expect(
        uses(r"""
final s = 'a ${m['k']} b';
final t = CryptoUtils.x;
"""),
        isTrue,
      );
      expect(
        uses(r"""
final s = 'a ${m['k']} b'; // CryptoUtils
"""),
        isFalse,
      );
    });

    test('only whole words match', () {
      expect(uses('MyCryptoUtils.x();'), isFalse);
      expect(uses('CryptoUtilsTest.x();'), isFalse);
      expect(uses('crypto_utils.x();'), isFalse);
      expect(uses(r'$CryptoUtils.x();'), isFalse);
      expect(uses('x.CryptoUtils'), isTrue);
    });

    test('occurrences are counted', () {
      int count(String source) =>
          scanDartSource(source).countIdentifier('CryptoUtils');
      expect(count('final x = 1;'), 0);
      expect(
        count(r'''
// CryptoUtils
final a = CryptoUtils.randomBytes(CryptoUtils.keyLength);
final s = 'CryptoUtils ${CryptoUtils.nonceLength}';
MyCryptoUtils? b;
'''),
        3,
      );
    });

    test('declared top-level names: types, typedefs, functions, getters, '
        'setters, variables', () {
      expect(
        CryptoImportRule.declaredTopLevelNames(r"""
library;

import 'dart:typed_data';
export 'x.dart' show X;
part 'y.g.dart';

final class A<T extends Comparable<T>> implements B, C {
  static const int inner = 1;
  void method(int a, int b) {}
  int get getter => 1;
}
mixin class D {}
mixin E on A {}
enum F { a, b; const F(); }
extension G on A {}
extension on A {}
extension type H(int i) {}
typedef I = void Function(int a, int b);
typedef J<T> = Map<String, T>;
typedef void K(int a);
void checkLength(List<int> bytes, int length, String what) {
  if (bytes.length != length) throw ArgumentError('$what');
}
Future<Map<String, int>> l(int a, {int b = 1}) async => {'a': a, 'b': b};
Stream<int> m() async* {
  yield 1;
}
(int, int) n() => (1, 2);
void Function(int) o() => (_) {};
@visibleForTesting
@Deprecated('use p2')
external int p();
int get q => 1;
set r(int value) {}
const s = 1;
final Map<String, int> t = {'a': 1, 'b': 2};
late final List<int> u;
var v = () {
  return 1;
};
final w = f(1, 2) < g(3, 4);
void Function(int) x = print;
int _private() => 1;
// void commented() {}
const text = 'void inString() {}';
"""),
        {
          'A', 'D', 'E', 'F', 'G', 'H', 'I', 'J', 'K', 'checkLength', 'l', //
          'm', 'n', 'o', 'p', 'q', 'r', 's', 't', 'u', 'v', 'w', '_private',
          'x', 'text',
        },
      );
    });

    test('a top-level declaration whose name cannot be told is an error, '
        'not a silent miss', () {
      for (final source in ['int a = 1, b = 2;', 'int a, b;']) {
        expect(
          () => CryptoImportRule.declaredTopLevelNames(source),
          throwsFormatException,
          reason: source,
        );
      }
    });

    test('declared type names', () {
      expect(
        CryptoImportRule.declaredTypeNames('''
final class A implements B {}
abstract interface class C {}
mixin class D {}
mixin E on A {}
enum F { a }
extension G on A {}
extension on A {}
extension type H(int i) {}
// class Commented {}
const s = 'class InString {}';
'''),
        {'A', 'C', 'D', 'E', 'F', 'G', 'H'},
      );
    });
  });

  group('rule self-test', () {
    const lib = 'packages/redpanda_light_client/lib';
    const crypto = '$lib/src/crypto';

    test('paths: relative and package URIs resolve to repo paths', () {
      expect(
        CryptoImportRule.target('$crypto/ratchet.dart', 'provider/a.dart'),
        '$crypto/provider/a.dart',
      );
      expect(
        CryptoImportRule.target(
          '$lib/src/models/key_pair.dart',
          '../crypto/provider/a.dart',
        ),
        '$crypto/provider/a.dart',
      );
      expect(
        CryptoImportRule.target('$crypto/api/a.dart', './b.dart'),
        '$crypto/api/b.dart',
      );
      expect(
        CryptoImportRule.target(
          'lib/services/group_service.dart',
          'package:redpanda_light_client/src/crypto/provider/a.dart',
        ),
        '$crypto/provider/a.dart',
      );
      expect(
        CryptoImportRule.target('lib/main.dart', 'package:redpanda/app.dart'),
        'lib/app.dart',
      );
      expect(
        CryptoImportRule.target('lib/main.dart', 'package:crypto/crypto.dart'),
        'package:crypto',
      );
      expect(CryptoImportRule.target('lib/main.dart', 'dart:io'), 'dart:');
    });

    test('paths: package URIs are normalised and percent-decoded', () {
      const from = 'lib/services/group_service.dart';
      for (final uri in [
        'package:redpanda_light_client/src/crypto/api/../provider/a.dart',
        'package:redpanda_light_client/src/crypto/%70rovider/a.dart',
        'package:redpanda_light_client/src/crypto/./provider//a.dart',
        'package:redpanda_light_client/src%2Fcrypto%2Fprovider/a.dart',
        'package:redpanda_light_client/src/crypto/api/%2E%2E/provider/a.dart',
        'package:redpanda%5Flight%5Fclient/src/crypto/provider/a.dart',
      ]) {
        expect(
          CryptoImportRule.target(from, uri),
          '$crypto/provider/a.dart',
          reason: uri,
        );
      }
      expect(
        CryptoImportRule.target(from, 'package:%63rypto/crypto.dart'),
        'package:crypto',
      );
      expect(
        CryptoImportRule.target(
          '$lib/src/models/a.dart',
          '../crypto/api/../%70rovider/a.dart',
        ),
        '$crypto/provider/a.dart',
      );
    });

    test('a URI the rule cannot resolve is a violation by itself', () {
      for (final source in [
        r"import 'package:redpanda_light_client/src/crypto/\x70rovider/a.dart';",
        r"import '../crypto/\u0070rovider/a.dart';",
        "import 'package:crypto/%zz.dart';",
        "import 'PACKAGE:crypto/crypto.dart';",
        "import 'file:///work/lib/src/crypto/provider/a.dart';",
        "import '/work/lib/src/crypto/provider/a.dart';",
        "export 'https://example.org/a.dart';",
      ]) {
        for (final path in [
          '$lib/src/models/a.dart',
          '$crypto/provider/x.dart',
          '$crypto/crypto_root.dart',
          'integration_test/app_test.dart',
        ]) {
          expect(_kinds(path, source), {
            Violation.opaqueUri,
          }, reason: '$path: $source');
        }
      }
    });

    test('provider files reached through a disguised URI (review of step '
        '02, finding 2 a–c)', () {
      for (final source in [
        // (a) dot segments inside a package: URI
        "import 'package:redpanda_light_client/src/crypto/api/../provider/"
            "x25519_raw_adapter.dart';",
        // (b) adjacent string literals
        "import '../crypto/prov' 'ider/ed25519_adapter.dart';",
        // (c) percent-encoding
        "import 'package:redpanda_light_client/src/crypto/%70rovider/"
            "aes256_gcm_adapter.dart';",
      ]) {
        expect(_kinds('$lib/src/models/a.dart', source), {
          Violation.providerImport,
        }, reason: source);
        expect(
          _kinds('$lib/src/models/a.dart', source.replaceFirst('im', 'ex')),
          {Violation.providerExport},
          reason: source,
        );
      }
      for (final source in [
        "import 'package:crypto/cry' 'pto.dart';",
        "import 'package:%63ryptography/cryptography.dart';",
        "import 'package:cryptography/../cryptography/cryptography.dart';",
      ]) {
        expect(_kinds('$lib/src/models/a.dart', source), {
          Violation.cryptoPackage,
        }, reason: source);
      }
    });

    test('api/ reaching a provider top-level function through a disguised '
        'URI: layering, provider import and provider symbol', () {
      final rule = _rule(providerSymbols: {'FooAdapter', 'checkLength'});
      final findings = rule.check('$crypto/api/zz_probe.dart', """
import 'package:redpanda_light_client/src/crypto/api/../provider/key_checks.dart';

void probe(List<int> bytes) => checkLength(bytes, 32, 'probe');
""");
      expect(
        {for (final f in findings) f.violation},
        {
          Violation.layering,
          Violation.providerImport,
          Violation.providerSymbol,
        },
      );
      // The name alone is a finding, whatever the import looks like.
      expect(
        {
          for (final f in rule.check(
            '$lib/src/models/a.dart',
            "void probe(List<int> b) => checkLength(b, 32, 'probe');",
          ))
            f.violation,
        },
        {Violation.providerSymbol},
      );
    });

    test('a crypto package outside provider/ — import, export, as, show, '
        'relative position, app', () {
      for (final path in [
        '$lib/src/models/node_id.dart',
        '$crypto/ratchet.dart',
        '$crypto/api/ports.dart',
        '$crypto/suite/suites.dart',
        '$crypto/crypto_root.dart',
        '$lib/redpanda_light_client.dart',
        'packages/redpanda_light_client/bin/tool.dart',
        'packages/redpanda_light_client/tool/gen.dart',
        'lib/services/group_service.dart',
      ]) {
        for (final source in [
          "import 'package:crypto/crypto.dart';",
          "import 'package:cryptography/cryptography.dart' as c;",
          "import 'package:crypto/crypto.dart' show sha256;",
          "export 'package:cryptography/cryptography.dart';",
          "import\n  'package:pointycastle/export.dart';",
          "import 'package:pqcrypto/pqcrypto.dart';",
        ]) {
          expect(
            _kinds(path, source),
            contains(Violation.cryptoPackage),
            reason: '$path: $source',
          );
        }
      }
    });

    test('a crypto package inside provider/ is fine', () {
      expect(
        _kinds(
          '$crypto/provider/x.dart',
          "import 'package:cryptography/cryptography.dart' as c;\n"
              "import 'package:crypto/crypto.dart';\n"
              "import '../api/api.dart';\n"
              "import 'key_checks.dart';",
        ),
        isEmpty,
      );
    });

    test('non-crypto and SDK imports are fine; a commented-out crypto '
        'import is fine', () {
      expect(
        _kinds('$lib/src/models/node_id.dart', '''
import 'dart:typed_data';
import 'package:hex/hex.dart';
import 'package:bs58/bs58.dart';
import 'package:meta/meta.dart';
// import 'package:crypto/crypto.dart';
import '../crypto/api/api.dart';
import '../crypto/crypto_root.dart';
'''),
        isEmpty,
      );
    });

    test('an unclassified package is reported', () {
      expect(_kinds('lib/main.dart', "import 'package:brand_new/x.dart';"), {
        Violation.unclassifiedPackage,
      });
    });

    test('provider files: imported only from provider/ and the root', () {
      const viaPackage =
          "import 'package:redpanda_light_client/src/crypto/provider/"
          "standard_crypto_provider.dart';";
      expect(_kinds('lib/services/group_service.dart', viaPackage), {
        Violation.providerImport,
      });
      expect(_kinds('$lib/src/client/client.dart', viaPackage), {
        Violation.providerImport,
      });
      expect(_kinds('$crypto/ratchet.dart', "import 'provider/x.dart';"), {
        Violation.providerImport,
      });
      expect(
        _kinds('$lib/src/models/a.dart', "import '../crypto/provider/x.dart';"),
        {Violation.providerImport},
      );
      expect(_kinds('$crypto/ratchet.dart', "part 'provider/x.dart';"), {
        Violation.providerImport,
      });
      expect(
        _kinds('$crypto/crypto_root.dart', "import 'provider/x.dart';"),
        isEmpty,
      );
      expect(_kinds('$crypto/provider/y.dart', "import 'x.dart';"), isEmpty);
      expect(_kinds('$crypto/provider/y.dart', viaPackage), isEmpty);
    });

    test('provider files: exported by nobody outside provider/ — not the '
        'barrel, not the root', () {
      expect(
        _kinds(
          '$lib/redpanda_light_client.dart',
          "export 'src/crypto/provider/standard_crypto_provider.dart';",
        ),
        {Violation.providerExport},
      );
      expect(_kinds('$crypto/crypto_root.dart', "export 'provider/x.dart';"), {
        Violation.providerExport,
      });
      expect(
        _kinds(
          'lib/x.dart',
          "export 'package:redpanda_light_client/src/crypto/provider/x.dart' "
              'show X;',
        ),
        {Violation.providerExport},
      );
      expect(_kinds('$crypto/provider/all.dart', "export 'x.dart';"), isEmpty);
    });

    test('the crypto core is exported only by the barrel, '
        'crypto_testing.dart, api/ (of api/) and suite/ (of suite/) '
        '(review finding r1-0506 F1)', () {
      // The reviewer's experiment: protocol files the barrel re-exports in
      // full, each exporting a crypto-core library.
      for (final (path, source) in [
        ('$crypto/ratchet.dart', "export 'api/api.dart';"),
        ('$crypto/channel_message.dart', "export 'crypto_root.dart';"),
        ('$crypto/channel_message.dart', "export 'suite/suite.dart';"),
        ('$crypto/ratchet.dart', "export 'api/ports.dart' show Aead;"),
        ('$crypto/ratchet.dart', "export './suite/../api/api.dart';"),
        (
          '$crypto/ratchet.dart',
          "export 'package:redpanda_light_client/src/crypto/api/api.dart';",
        ),
        (
          '$crypto/ratchet.dart',
          "export 'x.dart' if (dart.library.io) 'api/api.dart';",
        ),
        ('$lib/src/models/key_pair.dart', "export '../crypto/api/api.dart';"),
        (
          'lib/x.dart',
          "export 'package:redpanda_light_client/src/crypto/crypto_root.dart' "
              'show crypto;',
        ),
        ('$crypto/crypto_root.dart', "export 'api/api.dart';"),
        ('$crypto/api/ports.dart', "export '../suite/suite.dart';"),
        ('$crypto/suite/suite.dart', "export '../api/api.dart';"),
        ('$crypto/suite/suite.dart', "export '../crypto_root.dart';"),
      ]) {
        expect(
          _kinds(path, source),
          contains(Violation.coreExport),
          reason: '$path: $source',
        );
      }
      for (final (path, source) in [
        ('$crypto/api/api.dart', "export 'ports.dart';"),
        ('$crypto/suite/suite.dart', "export 'suites.dart';"),
        (
          '$lib/redpanda_light_client.dart',
          "export 'src/crypto/api/api.dart' show AeadAuthenticationException;",
        ),
        (
          '$lib/crypto_testing.dart',
          "export 'src/crypto/crypto_root.dart' show overrideCryptoForTesting;",
        ),
        // Imports are the layering's business, not this check's.
        ('$crypto/ratchet.dart', "import 'crypto_root.dart';"),
        ('$crypto/ratchet.dart', "export 'channel_message.dart';"),
      ]) {
        expect(
          _kinds(path, source),
          isNot(contains(Violation.coreExport)),
          reason: '$path: $source',
        );
      }
    });

    test('layering: api/ imports only dart: and api/', () {
      expect(
        _kinds('$crypto/api/ports.dart', '''
import 'dart:typed_data';
import 'ids.dart';
export 'keys.dart';
'''),
        isEmpty,
      );
      for (final source in [
        "import 'package:meta/meta.dart';",
        "import '../suite/suite.dart';",
        "import '../crypto_root.dart';",
        "import '../../models/key_pair.dart';",
        "import 'package:collection/collection.dart';",
        "import 'package:redpanda_light_client/redpanda_light_client.dart';",
      ]) {
        expect(_kinds('$crypto/api/ports.dart', source), {
          Violation.layering,
        }, reason: source);
      }
      expect(_kinds('$crypto/api/ports.dart', "import '../provider/x.dart';"), {
        Violation.layering,
        Violation.providerImport,
      });
    });

    test('layering: suite/ imports only dart:, package:meta, api/ and '
        'suite/', () {
      expect(
        _kinds('$crypto/suite/suite_registry.dart', '''
import 'dart:typed_data';
import 'package:meta/meta.dart';
import '../api/api.dart';
import 'suites.dart';
export 'registry_rows.dart';
'''),
        isEmpty,
      );
      for (final source in [
        "import '../crypto_root.dart';",
        "import '../ratchet.dart';",
        "import 'package:collection/collection.dart';",
      ]) {
        expect(_kinds('$crypto/suite/suites.dart', source), {
          Violation.layering,
        }, reason: source);
      }
    });

    test('provider class names outside provider/ and the root', () {
      const source = 'final a = FooAdapter();';
      expect(_kinds('$crypto/ratchet.dart', source), {
        Violation.providerSymbol,
      });
      expect(_kinds('lib/services/x.dart', source), {Violation.providerSymbol});
      expect(_kinds('$crypto/suite/x.dart', source), {
        Violation.providerSymbol,
      });
      expect(
        _kinds('$crypto/crypto_root.dart', 'Object build() => FooAdapter();'),
        isEmpty,
      );
      expect(_kinds('$crypto/provider/x.dart', source), isEmpty);
      expect(
        _kinds(
          '$crypto/ratchet.dart',
          '// FooAdapter\nfinal s = "FooAdapter";',
        ),
        isEmpty,
      );
    });

    test('layering: provider/ imports only dart:, packages, api/ and '
        'provider/', () {
      for (final source in [
        "import '../suite/suite.dart';",
        "import '../crypto_root.dart';",
        "import '../ratchet.dart';",
      ]) {
        expect(_kinds('$crypto/provider/x.dart', source), {
          Violation.layering,
        }, reason: source);
      }
    });

    test('registry access: StandardSuites only in suite/ and the root', () {
      const source = 'final id = StandardSuites.linkP23;';
      for (final path in [
        '$crypto/ratchet.dart',
        '$lib/src/network/active_peer.dart',
        'lib/services/group_service.dart',
        '$crypto/api/ports.dart',
        '$crypto/provider/x.dart',
      ]) {
        expect(_kinds(path, source), {Violation.registryAccess}, reason: path);
      }
      expect(_kinds('$crypto/suite/suite_registry.dart', source), isEmpty);
      expect(_kinds('$crypto/crypto_root.dart', source), isEmpty);
      expect(
        _kinds('$crypto/ratchet.dart', '// StandardSuites\nfinal s = "x";'),
        isEmpty,
      );
    });

    test('registry access: no AlgId/SuiteId literal in protocol code', () {
      for (final source in [
        'const x = AlgId(0x0181);',
        'final x = SuiteId(0x0101);',
        'if (id == const SuiteId (0x0101)) {}',
        'switch (id) { case AlgId(): break; }',
      ]) {
        for (final path in [
          '$crypto/ratchet.dart',
          '$lib/src/security/gcm_framed_codec.dart',
          'lib/services/group_service.dart',
        ]) {
          expect(_kinds(path, source), {
            Violation.registryAccess,
          }, reason: '$path: $source');
        }
        for (final path in [
          '$crypto/api/ids.dart',
          '$crypto/suite/standard_suites.dart',
          '$crypto/provider/x.dart',
          '$crypto/crypto_root.dart',
        ]) {
          expect(_kinds(path, source), isEmpty, reason: '$path: $source');
        }
      }
      // The cheap ways around the constructor call.
      for (final source in [
        'final mk = AlgId.new;',
        'final ids = codes.map(SuiteId.new).toList();',
        'final id = AlgId . new(0x0181);',
        'final s = SuiteId.readFrom(const [0x01, 0x01]);',
        'final s = SuiteId.readFrom([1, 1]);',
        'final a = AlgId.readFrom(const <int>[0x01, 0x81], 0);',
        'final a = AlgId.readFrom(\n  <int>[1, 0x81],\n);',
      ]) {
        expect(_kinds('$crypto/ratchet.dart', source), {
          Violation.registryAccess,
        }, reason: source);
        expect(_kinds('lib/services/x.dart', source), {
          Violation.registryAccess,
        }, reason: source);
        expect(_kinds('$crypto/suite/x.dart', source), isEmpty, reason: source);
        expect(
          _kinds('$crypto/crypto_root.dart', source),
          isEmpty,
          reason: source,
        );
      }
      // Known limit, stated in the doc of Violation.registryAccess: these
      // branch on a constant and are NOT detected.
      for (final source in [
        "bool isOld(AlgId id) => id.toString() == '0x0181';",
        'bool isOld(AlgId id) => id.toBytes()[1] == 0x81;',
        'final s = SuiteId.readFrom(someConstantBytes);',
      ]) {
        expect(_kinds('$crypto/ratchet.dart', source), isEmpty, reason: source);
      }
      // Codec access and type annotations are what protocol code may do.
      expect(
        _kinds('$crypto/ratchet.dart', '''
SuiteId read(List<int> b) => SuiteId.readFrom(b);
void write(AlgId id, BytesBuilder out) => id.writeTo(out);
Map<AlgId, int> m = {};
AlgId Function(int) f;
// AlgId(1)
'''),
        isEmpty,
      );
    });

    test('CryptoUtils and its companion types anywhere, also in provider/ '
        'and the root', () {
      for (final symbol in [
        'CryptoUtils',
        'Ed25519KeyPairBytes',
        'X25519KeyPairBytes',
        'GcmAuthenticationException',
      ]) {
        for (final path in [
          '$crypto/ratchet.dart',
          'lib/services/group_service.dart',
          '$crypto/provider/x.dart',
          '$crypto/crypto_root.dart',
        ]) {
          expect(_kinds(path, 'void f($symbol x) {}'), {
            Violation.legacySymbol,
          }, reason: '$symbol in $path');
        }
      }
      expect(_kinds('$crypto/ratchet.dart', '/// See [CryptoUtils].'), isEmpty);
    });

    test('pinned uses: crypto packages by directive, legacy symbols by '
        'occurrence', () {
      final findings = _rule().check('$crypto/ratchet.dart', '''
import 'package:crypto/crypto.dart';
import 'package:crypto/crypto.dart' as c;
import 'package:cryptography/cryptography.dart';
import 'provider/x.dart';

void f(X25519KeyPairBytes pair) {
  CryptoUtils.randomBytes(CryptoUtils.keyLength);
}
''');
      expect(pinnedUses(findings), {
        'package:crypto': 2,
        'package:cryptography': 1,
        'CryptoUtils': 2,
        'X25519KeyPairBytes': 1,
      });
      expect(findings.where((f) => f.pin == null).map((f) => f.violation), [
        Violation.providerImport,
      ]);
    });

    group('ratchet', () {
      const path = '$crypto/ratchet.dart';
      const pinned = {'package:crypto': 1, 'CryptoUtils': 2};
      const asPinned = '''
import 'package:crypto/crypto.dart';

void f() {
  CryptoUtils.randomBytes(CryptoUtils.keyLength);
}
''';
      List<String> problems(String source, Map<String, int>? pinned) =>
          ratchetProblems(path, _rule().check(path, source), pinned);

      test('exactly the pinned uses: fine', () {
        expect(problems(asPinned, pinned), isEmpty);
        expect(problems('final a = 1;', null), isEmpty);
      });

      test('a listed file gains another occurrence of a pinned symbol', () {
        final result = problems(
          '$asPinned\nvoid probe() {\n  CryptoUtils.randomBytes(1);\n}',
          pinned,
        );
        expect(result, hasLength(1));
        expect(result.single, contains('gained direct crypto'));
        expect(result.single, contains('CryptoUtils: 3, pinned 2'));
      });

      test('a listed file gains a crypto import or a second import of a '
          'pinned package', () {
        for (final added in [
          "import 'package:cryptography/cryptography.dart' as cg;",
          "import 'package:crypto/crypto.dart' as again;",
        ]) {
          final result = problems('$added\n$asPinned', pinned);
          expect(result, hasLength(1), reason: added);
          expect(result.single, contains('gained direct crypto'));
        }
      });

      test('a listed file gains a symbol it did not have', () {
        final result = problems(
          '$asPinned\nvoid g(GcmAuthenticationException e) {}',
          pinned,
        );
        expect(
          result.single,
          contains('GcmAuthenticationException: 1, pinned 0'),
        );
      });

      test('growth is reported even when another use shrank', () {
        final result = problems('''
import 'package:crypto/crypto.dart';

void f(X25519KeyPairBytes pair) {
  CryptoUtils.randomBytes(1);
}
''', pinned);
        expect(result.single, contains('gained direct crypto'));
      });

      test('fewer uses than pinned: lower the numbers', () {
        final result = problems('''
import 'package:crypto/crypto.dart';

void f() {
  CryptoUtils.randomBytes(1);
}
''', pinned);
        expect(result, hasLength(1));
        expect(result.single, contains('fewer legacy uses than pinned'));
        expect(
          result.single,
          contains(
            r"'$_pkg/crypto/ratchet.dart': "
            "{'package:crypto': 1, 'CryptoUtils': 1},",
          ),
        );
      });

      test('a listed file that is clean: delete the entry', () {
        expect(
          problems('final a = 1;', pinned).single,
          contains('delete its entry'),
        );
      });

      test('a file that is not listed has a legacy use', () {
        final result = problems(
          'void f() {\n  CryptoUtils.randomBytes(1);\n}',
          null,
        );
        expect(result.single, contains('not on the legacy list'));
      });

      test('other kinds are never grandfathered, listed or not', () {
        const source = "$asPinned\nimport 'provider/x.dart';";
        for (final pins in [pinned, null]) {
          expect(
            problems(source, pins),
            contains(contains('never grandfathered')),
          );
        }
      });
    });

    group('legacy aliases (review finding 2-1)', () {
      const path = '$crypto/ratchet.dart';

      test('the reviewer\'s experiments: a typedef and a tear-off in a '
          'listed file are reported although the counts match', () {
        const pinned = {'CryptoUtils': 2};
        const before = '''
void f() {
  CryptoUtils.randomBytes(CryptoUtils.keyLength);
}
''';
        expect(ratchetProblems(path, _rule().check(path, before), pinned), []);
        for (final alias in [
          'typedef CU = CryptoUtils;',
          'final hkdf = CryptoUtils.hkdfSha256;',
        ]) {
          final source = '$alias\nvoid f() {\n  CryptoUtils.randomBytes(1);\n}';
          final findings = _rule().check(path, source);
          expect(pinnedUses(findings), pinned, reason: 'counts unchanged');
          final problems = ratchetProblems(path, findings, pinned);
          expect(problems, hasLength(1), reason: alias);
          expect(problems.single, contains('legacyAlias'));
          expect(problems.single, contains('never grandfathered'));
        }
      });

      test('every top-level form: typedef, variable, getter, '
          'expression-bodied function', () {
        for (final source in [
          'typedef CU = CryptoUtils;',
          'typedef Pair = X25519KeyPairBytes;',
          'typedef Make = Future<Ed25519KeyPairBytes> Function();',
          'typedef void OldStyle(GcmAuthenticationException e);',
          '@visibleForTesting\ntypedef CU = CryptoUtils;',
          'const hkdf = CryptoUtils.hkdfSha256;',
          'final hkdf = CryptoUtils.hkdfSha256;',
          'var hkdf = CryptoUtils.hkdfSha256;',
          'late final Function hkdf = CryptoUtils.hkdfSha256;',
          'final rnd = (int n) => CryptoUtils.randomBytes(n);',
          'final rnd = (int n) {\n  return CryptoUtils.randomBytes(n);\n};',
          'final tools = {\'rnd\': CryptoUtils.randomBytes};',
          'X25519KeyPairBytes? cached;',
          'Type get cu => CryptoUtils;',
          'Type get cu {\n  return CryptoUtils;\n}',
          'Uint8List rnd(int n) => CryptoUtils.randomBytes(n);',
          'Future<Uint8List> h(List<int> d) async => CryptoUtils.sha256(d);',
          'final _private = CryptoUtils.hkdfSha256;',
        ]) {
          expect(
            _kinds(path, source),
            contains(Violation.legacyAlias),
            reason: source,
          );
        }
      });

      test('ordinary uses are not aliases', () {
        for (final source in [
          'void f() {\n  CryptoUtils.randomBytes(1);\n}',
          'Future<void> f() async {\n  await CryptoUtils.sha256([]);\n}',
          'class A {\n  final x = CryptoUtils.keyLength;\n}',
          'final a = 1; // CryptoUtils',
          "final s = 'typedef CU = CryptoUtils;';",
          'typedef Other = int;',
        ]) {
          expect(
            _kinds(path, source),
            isNot(contains(Violation.legacyAlias)),
            reason: source,
          );
        }
      });

      test('a name declared by an alias counts as the legacy symbol in '
          'every file', () {
        expect(
          CryptoImportRule.legacyAliasNames('''
typedef CU = CryptoUtils;
final hkdf = CryptoUtils.hkdfSha256;
Uint8List rnd(int n) => CryptoUtils.randomBytes(n);
void notAnAlias() {
  CryptoUtils.randomBytes(1);
}
'''),
          {'CU', 'hkdf', 'rnd'},
        );
        final rule = CryptoImportRule(
          cryptoPackages: cryptoPackages,
          nonCryptoPackages: nonCryptoPackages,
          providerSymbols: const {},
          legacyAliases: const {'CU', 'hkdf'},
        );
        for (final use in ['final k = CU.keyLength;', 'void f() => hkdf();']) {
          final findings = rule.check('$_pkg/models/clean.dart', use);
          expect(findings.map((f) => f.violation), [Violation.legacyAlias]);
          expect(
            ratchetProblems('$_pkg/models/clean.dart', findings, null).single,
            contains('never grandfathered'),
          );
        }
        expect(rule.check('$_pkg/models/clean.dart', '// CU\nint x = 1;'), []);
      });

      test('documented limits: a static member, a wrapper class, a '
          'block-bodied function and a local variable are not seen', () {
        for (final source in [
          'class W {\n  static const hkdf = CryptoUtils.hkdfSha256;\n}',
          'Uint8List rnd(int n) {\n  return CryptoUtils.randomBytes(n);\n}',
          'void f() {\n  final cu = CryptoUtils.randomBytes;\n  g(cu);\n}',
        ]) {
          expect(_kinds(path, source), {Violation.legacySymbol});
        }
      });
    });

    group('the composition root leaks no provider type (review finding '
        '6-2)', () {
      const root = '$crypto/crypto_root.dart';

      test('the reviewer\'s experiments', () {
        expect(_kinds(root, 'typedef Gcm = FooAdapter;'), {
          Violation.providerLeak,
        });
        expect(_kinds(root, 'final rawProvider = FooAdapter();'), {
          Violation.providerLeak,
        });
      });

      test('provider names are allowed only inside function, factory and '
          'method bodies', () {
        expect(
          _kinds(root, '''
import 'provider/foo_adapter.dart';

final class CryptoRoot {
  factory CryptoRoot.standard({RandomSource? random}) =>
      CryptoRoot.of(FooAdapter(random: random));
  factory CryptoRoot._production() {
    return CryptoRoot.of(FooAdapter());
  }
  const CryptoRoot._({required this.random});
  final RandomSource random;
  Future<void> warmUp() async {
    await FooAdapter().init();
  }
}

CryptoRoot? _crypto;
CryptoRoot get crypto => _crypto ??= CryptoRoot._production();
Object build() => FooAdapter();
'''),
          isEmpty,
        );
      });

      test('typedefs, variables, fields, getters, signatures and '
          'initialiser lists', () {
        for (final source in [
          'typedef Gcm = FooAdapter;',
          'typedef Make = FooAdapter Function();',
          'final rawProvider = FooAdapter();',
          'FooAdapter? cached;',
          'final _private = FooAdapter();',
          'final make = () => FooAdapter();',
          'FooAdapter get raw => throw 0;',
          'Object get raw => FooAdapter();',
          'Object get raw {\n  return FooAdapter();\n}',
          'FooAdapter build() => throw 0;',
          'void use(FooAdapter adapter) {}',
          'void use({Object adapter = const FooAdapter()}) {}',
          'final class CryptoRoot {\n  final FooAdapter raw;\n}',
          'final class CryptoRoot {\n  final raw = FooAdapter();\n}',
          'final class CryptoRoot {\n  static final raw = FooAdapter();\n}',
          'final class CryptoRoot {\n  FooAdapter get raw => throw 0;\n}',
          'final class CryptoRoot {\n  Object get raw => FooAdapter();\n}',
          'final class CryptoRoot {\n  FooAdapter make() => throw 0;\n}',
          'final class CryptoRoot {\n  CryptoRoot() : raw = FooAdapter();\n}',
          'final class CryptoRoot<T extends FooAdapter> {}',
          'final class Mine extends FooAdapter {}',
          'extension on FooAdapter {}',
        ]) {
          expect(_kinds(root, source), {
            Violation.providerLeak,
          }, reason: source);
        }
      });

      test('declaredSurface drops bodies only', () {
        expect(
          CryptoImportRule.declaredSurface('''
int a = f(() { body1; });
int g(int x) { body2; }
int h() => body3;
class C {
  int i = 1;
  int m() async { body4; }
  int get n => kept;
}
''').split(RegExp(r'\s+')).where((w) => w.isNotEmpty).join(' '),
          'int a = f(() { body1; }); int g(int x) int h() class C int i = 1; '
          'int m() async int get n => kept;',
        );
      });
    });

    group('testing-only entry points stay out of shipped code (review '
        'findings 2-2, 6-4, 2-10)', () {
      test('the override functions and the injecting factories', () {
        for (final source in [
          'void f() {\n  overrideCryptoForTesting(root);\n}',
          'void f() {\n  resetCryptoForTesting();\n}',
          'final make = resetCryptoForTesting;',
          'final r = CryptoRoot.standard(random: seeded);',
          'final r = CryptoRoot.standard();',
          'final r = CryptoRoot . of(provider);',
          'final r = CryptoRoot.fromRegistry(registry);',
          'final make = CryptoRoot.standard;',
          'final r = SuiteRegistry.withTestSuites(provider: p);',
        ]) {
          for (final path in [
            '$_pkg/client/x.dart',
            '$crypto/ratchet.dart',
            '$crypto/provider/x.dart',
            '$crypto/api/x.dart',
            'lib/services/x.dart',
            'integration_test/x_test.dart',
            'tool/x.dart',
          ]) {
            expect(_kinds(path, source), {
              Violation.testingOnly,
            }, reason: '$source in $path');
          }
        }
      });

      test('the declaring files and the testing library are exempt; the '
          'type CryptoRoot and the getter crypto are fine everywhere', () {
        const declarations = '''
void overrideCryptoForTesting(CryptoRoot root) {}
void resetCryptoForTesting() {}
CryptoRoot get crypto => _crypto ??= CryptoRoot.standard();
''';
        expect(_kinds('$crypto/crypto_root.dart', declarations), isEmpty);
        expect(
          _kinds(
            CryptoImportRule.testingLibrary,
            "export 'src/crypto/crypto_root.dart'\n"
            '    show CryptoRoot, overrideCryptoForTesting, '
            'resetCryptoForTesting;',
          ),
          isEmpty,
        );
        expect(
          _kinds(
            '$crypto/suite/suite_registry.dart',
            'final class SuiteRegistry {\n'
                '  SuiteRegistry.withTestSuites() : this._();\n}',
          ),
          isEmpty,
        );
        expect(
          _kinds(
            'lib/services/x.dart',
            'Future<void> f(CryptoRoot root) async {\n'
                '  crypto.random.bytes(1);\n}',
          ),
          isEmpty,
        );
        // The root may not build a registry with test suites either.
        expect(
          _kinds(
            '$crypto/crypto_root.dart',
            'final r = SuiteRegistry.withTestSuites();',
          ),
          {Violation.testingOnly},
        );
      });

      test('a typedef of CryptoRoot or SuiteRegistry, anywhere in scope '
          '(review finding r1-02 F3)', () {
        for (final source in [
          'typedef R = CryptoRoot;\nCryptoRoot weak() => R.standard();',
          'typedef R = CryptoRoot;',
          'typedef  R<T>  =  c . CryptoRoot ;',
          'typedef S = SuiteRegistry;\nfinal s = S.withTestSuites();',
        ]) {
          for (final path in [
            '$_pkg/client/x.dart',
            '$crypto/crypto_root.dart',
            '$crypto/suite/x.dart',
            '$crypto/provider/x.dart',
            'lib/services/x.dart',
            'integration_test/x_test.dart',
            'tool/x.dart',
          ]) {
            expect(_kinds(path, source), {
              Violation.testingOnly,
            }, reason: '$source in $path');
          }
        }
        // A function type that returns a root, and other typedefs, are fine.
        for (final source in [
          'typedef MakeRoot = CryptoRoot Function();',
          'typedef CryptoRootList = List<CryptoRoot>;',
          'typedef X = MyCryptoRoot;',
          '// typedef R = CryptoRoot;',
        ]) {
          expect(
            _kinds('$_pkg/client/x.dart', source),
            isEmpty,
            reason: source,
          );
        }
      });

      test('nothing in scope imports or exports crypto_testing.dart', () {
        for (final (path, source) in [
          (
            'lib/services/x.dart',
            "import 'package:redpanda_light_client/crypto_testing.dart';",
          ),
          (
            'integration_test/x_test.dart',
            "import 'package:redpanda_light_client/crypto_testing.dart' "
                'show CryptoRoot;',
          ),
          ('$_pkg/client/x.dart', "import '../../crypto_testing.dart';"),
          ('$lib/redpanda_light_client.dart', "export 'crypto_testing.dart';"),
          (
            'packages/redpanda_light_client/bin/x.dart',
            "import 'package:redpanda_light_client/src/../crypto_testing.dart';",
          ),
        ]) {
          expect(_kinds(path, source), {
            Violation.testingOnly,
          }, reason: '$source in $path');
        }
      });
    });

    test('Random constructions are counted in code only (review finding '
        '2-7)', () {
      expect(
        CryptoImportRule.countRandomConstructions('''
import 'dart:math';
import 'dart:math' as math;

/// Random.secure() in a doc comment.
final a = Random.secure();
final b = Random();
final c = Random(42);
final d = math.Random.secure();
final e = Random . secure ();
final f = Random.secure;
final g = Random.new;
const s = 'Random.secure()';
'''),
        7,
      );
      expect(
        CryptoImportRule.countRandomConstructions('''
final Random? injected;
void f(Random random, SecureRandom other) {
  random.nextInt(3);
  MyRandom();
  RandomSource source;
}
'''),
        0,
      );
    });

    test('pubspec dependency names', () {
      expect(
        pubspecDependencyNames('''
name: demo
environment:
  sdk: ^3.12.0
# comment
dependencies:
  flutter:
    sdk: flutter

  # a comment
  cryptography: ^2.7.0
  local_pkg:
    path: packages/local_pkg
  pinned: 0.5.42
dev_dependencies:
  test: ^1.25.6
flutter:
  uses-material-design: true
  assets:
    - a
'''),
        {'flutter', 'cryptography', 'local_pkg', 'pinned', 'test'},
      );
    });
  });
}
