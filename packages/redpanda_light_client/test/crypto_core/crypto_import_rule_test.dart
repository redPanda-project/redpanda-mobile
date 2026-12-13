/// The crypto import rule as a ratchet (MS-CA spec §8.1 and acceptance
/// criterion 2; PLAN §2 "Import-Regel").
///
/// Scope: the package's `lib/`, `bin/`, `tool/` and the app's `lib/`.
///
///  * Crypto packages are imported or exported only under
///    `lib/src/crypto/provider/`.
///  * Files under `crypto/provider/` are imported only from `provider/` and
///    from the composition root `crypto_root.dart`, and exported by nobody
///    else — not by the root, not by the barrel. The app cannot reach them.
///  * `api/` imports only `dart:` (and `package:meta`); `suite/` only
///    `dart:` and `api/`.
///  * The names of the provider classes, and `CryptoUtils` with its
///    companion types, are not used outside `provider/` and the root.
///  * `StandardSuites` is used only in `suite/` and the root, and no
///    `AlgId(…)`/`SuiteId(…)` is constructed outside `api/`, `suite/`,
///    `provider/` and the root (spec §8.2: protocol code cannot branch on an
///    algorithm constant, because it cannot name one).
///
/// Tests (`test/`) are out of scope on purpose: golden and differential
/// tests need a reference that is independent of the code under test.
///
/// **Ratchet.** [legacyViolations] lists the files that still break the
/// rule, with the kinds of violation each one has. The test fails when a
/// file not on the list breaks the rule, when a listed file breaks it in a
/// new way, **and** when a listed file no longer does — so the list can
/// only shrink, and cannot go stale. The step that dissolves `CryptoUtils`
/// empties it.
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
const Set<Violation> _symbol = {Violation.legacySymbol};
const Set<Violation> _symbolAndPackage = {
  Violation.legacySymbol,
  Violation.cryptoPackage,
};

/// The files that still break the rule, with exactly the kinds of violation
/// each has today. Shorten it when you migrate a file; never add to it.
///
/// 16 users of `CryptoUtils` (15 in the package, 1 in the app), the class
/// itself, and the 4 direct importers of `package:crypto` (3 of which are
/// also `CryptoUtils` users): 18 files.
const Map<String, Set<Violation>> legacyViolations = {
  // The class itself: imports package:cryptography, declares the symbols.
  '$_pkg/crypto/crypto_utils.dart': _symbolAndPackage,
  // LINK
  '$_pkg/security/gcm_framed_codec.dart': _symbol,
  '$_pkg/network/active_peer.dart': _symbol,
  '$_pkg/models/key_pair.dart': _symbol,
  '$_pkg/models/node_id.dart': _symbolAndPackage,
  // ONION
  '$_pkg/garlic/garlic_builder.dart': _symbol,
  '$_pkg/garlic/rgb_builder.dart': _symbol,
  // E2E
  '$_pkg/crypto/ratchet.dart': _symbol,
  '$_pkg/crypto/message_crypto_v3.dart': _symbol,
  '$_pkg/crypto/message_crypto_v4.dart': _symbol,
  '$_pkg/crypto/group_crypto.dart': _symbol,
  'lib/services/group_service.dart': _symbol,
  // Signatures / direct identities
  '$_pkg/crypto/oh_keypair.dart': _symbol,
  '$_pkg/crypto/channel_rendezvous.dart': _symbolAndPackage,
  '$_pkg/crypto/rendezvous_manager.dart': _symbol,
  '$_pkg/domain/channel.dart': _symbolAndPackage,
  '$_pkg/client/redpanda_light_client.dart': _symbol,
  // sha256 from package:crypto only.
  '$_pkg/diagnostics/rp_diag.dart': {Violation.cryptoPackage},
};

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

CryptoImportRule _rule({Set<String> providerSymbols = const {'FooAdapter'}}) =>
    CryptoImportRule(
      cryptoPackages: cryptoPackages,
      nonCryptoPackages: nonCryptoPackages,
      providerSymbols: providerSymbols,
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
              ...CryptoImportRule.declaredTypeNames(entry.value),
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
        'still does, in exactly the listed ways', () {
      final actual = <String, List<Finding>>{};
      for (final entry in sources.entries) {
        final findings = rule.check(entry.key, entry.value);
        if (findings.isNotEmpty) actual[entry.key] = findings;
      }

      final problems = <String>[];
      for (final entry in actual.entries) {
        final expected = legacyViolations[entry.key] ?? const <Violation>{};
        final kinds = {for (final f in entry.value) f.violation};
        final added = kinds.difference(expected);
        if (added.isNotEmpty) {
          problems.add(
            '${entry.key}: new violation\n'
            '${entry.value.where((f) => added.contains(f.violation)).map((f) => '    $f').join('\n')}',
          );
        }
      }
      for (final entry in legacyViolations.entries) {
        if (!sources.containsKey(entry.key)) {
          problems.add(
            '${entry.key}: on the legacy list but the file is gone — remove '
            'the entry',
          );
          continue;
        }
        final kinds = {
          for (final f in actual[entry.key] ?? const <Finding>[]) f.violation,
        };
        final fixed = entry.value.difference(kinds);
        if (fixed.isNotEmpty) {
          problems.add(
            '${entry.key}: no longer has ${fixed.map((v) => v.name).join(', ')}'
            ' — shorten the legacy list (the ratchet only turns one way)',
          );
        }
      }
      expect(
        problems,
        isEmpty,
        reason:
            'Crypto import rule (test/crypto_core/crypto_import_rule_test.dart):'
            '\n${problems.join('\n')}\n',
      );
    });

    test('the legacy list names 18 files: 17 with CryptoUtils symbols, 5 '
        'with a crypto package import', () {
      expect(legacyViolations, hasLength(18));
      expect(
        legacyViolations.values.where(
          (v) => v.contains(Violation.legacySymbol),
        ),
        hasLength(17),
      );
      expect(
        legacyViolations.values.where(
          (v) => v.contains(Violation.cryptoPackage),
        ),
        hasLength(5),
      );
      for (final kinds in legacyViolations.values) {
        expect(
          kinds.difference(_symbolAndPackage),
          isEmpty,
          reason: 'only the two legacy kinds may be grandfathered',
        );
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

    test('several directives on one line are not required to be found, but '
        'a directive after a comment or annotation line is', () {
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

    test('layering: api/ imports only dart:, package:meta and api/', () {
      expect(
        _kinds('$crypto/api/ports.dart', '''
import 'dart:typed_data';
import 'package:meta/meta.dart';
import 'ids.dart';
export 'keys.dart';
'''),
        isEmpty,
      );
      for (final source in [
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

    test('layering: suite/ imports only dart:, api/ and suite/', () {
      expect(
        _kinds('$crypto/suite/suite_registry.dart', '''
import 'dart:typed_data';
import '../api/api.dart';
import 'suites.dart';
export 'registry_rows.dart';
'''),
        isEmpty,
      );
      for (final source in [
        "import 'package:meta/meta.dart';",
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
      expect(_kinds('$crypto/crypto_root.dart', source), isEmpty);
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
      const source = 'final id = StandardSuites.linkC1;';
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
