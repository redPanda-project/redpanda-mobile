/// The crypto import rule (MS-CA spec §8.1 and acceptance criterion 2).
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
///  * `api/` imports only `dart:` (and `package:meta`); `suite/` only
///    `dart:` and `api/`.
///  * The public top-level names of `provider/` (classes, functions,
///    variables, typedefs) are not used outside `provider/` and the root.
///  * `StandardSuites` is used only in `suite/` and the root, and no id is
///    made from a literal outside `api/`, `suite/`, `provider/` and the
///    root: no `AlgId(…)`/`SuiteId(…)`, no `AlgId.new`/`SuiteId.new`, no
///    `readFrom([…])` of a list literal (spec §8.2). That covers the plain
///    ways to name an algorithm constant. It is a text check, not a proof:
///    comparing `id.toString()` or `id.toBytes()` with a literal, or
///    decoding a constant defined elsewhere, is not detected and stays a
///    matter of review.
///  * Every directive URI resolves to a library the rule can classify.
///
/// Tests (`test/`) are out of scope on purpose: golden and differential
/// tests need a reference that is independent of the code under test.
///
/// There are no exceptions: no file is grandfathered. Code that needs a
/// primitive takes a port from `crypto_root.dart` (`crypto.link`,
/// `crypto.onion`, `crypto.e2e`, `crypto.signatures`, `crypto.random`,
/// `crypto.digest`).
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
  group('the repo obeys the rule', () {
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

    test('no file in scope breaks the rule', () {
      final problems = <String>[
        for (final entry in sources.entries)
          for (final finding in rule.check(entry.key, entry.value))
            '${entry.key}: $finding',
      ];
      expect(
        problems,
        isEmpty,
        reason:
            'Crypto import rule (test/crypto_core/crypto_import_rule_test.dart)'
            ' — take a port from crypto_root.dart instead:'
            '\n${problems.join('\n')}\n',
      );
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
        scanDartSource(source).usesIdentifier('FooAdapter');

    test('found in code', () {
      expect(uses('final x = FooAdapter.randomBytes(4);'), isTrue);
      expect(uses('class A { FooAdapter? u; }'), isTrue);
      expect(uses('void f(List<FooAdapter> l) {}'), isTrue);
      expect(uses('a(FooAdapter.keyLength)'), isTrue);
    });

    test('not found in comments', () {
      expect(uses('// FooAdapter.sign'), isFalse);
      expect(uses('/// Uses [FooAdapter].\nclass A {}'), isFalse);
      expect(uses('/* FooAdapter /* FooAdapter */ FooAdapter */'), isFalse);
    });

    test('not found in string literals', () {
      expect(uses("const s = 'FooAdapter';"), isFalse);
      expect(uses('const s = "use FooAdapter.sign";'), isFalse);
      expect(uses("const s = '''\nFooAdapter\n''';"), isFalse);
      expect(uses("const s = r'\$FooAdapter';"), isFalse);
      expect(uses(r"const s = 'escaped \' FooAdapter';"), isFalse);
      expect(uses(r"const s = '\$FooAdapter';"), isFalse);
    });

    test('found inside string interpolation', () {
      expect(uses(r"final s = 'n=${FooAdapter.keyLength}';"), isTrue);
      expect(uses(r"final s = 'n=$FooAdapter';"), isTrue);
      expect(
        uses(r"""final s = 'a ${m['k'] + "${FooAdapter.x}"} b';"""),
        isTrue,
      );
    });

    test('code after a string with quotes in an interpolation is still '
        'code', () {
      expect(
        uses(r"""
final s = 'a ${m['k']} b';
final t = FooAdapter.x;
"""),
        isTrue,
      );
      expect(
        uses(r"""
final s = 'a ${m['k']} b'; // FooAdapter
"""),
        isFalse,
      );
    });

    test('only whole words match', () {
      expect(uses('MyFooAdapter.x();'), isFalse);
      expect(uses('FooAdapterTest.x();'), isFalse);
      expect(uses('foo_adapter.x();'), isFalse);
      expect(uses(r'$FooAdapter.x();'), isFalse);
      expect(uses('x.FooAdapter'), isTrue);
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
