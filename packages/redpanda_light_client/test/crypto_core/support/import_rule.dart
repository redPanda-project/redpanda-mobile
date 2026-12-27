/// The crypto import rule (MS-CA spec §8.1, acceptance criterion 2) as pure
/// functions over source text, so that `crypto_import_rule_test.dart` can
/// test the scanner itself on in-memory snippets.
///
/// Directive URIs are compared after normalisation: adjacent string
/// literals are joined, percent-encoding is decoded and `.`/`..`/empty
/// segments are resolved, in relative and in `package:` URIs alike. A URI
/// the rule cannot resolve that way (a backslash escape, a malformed
/// percent-escape, a scheme other than `dart:`/`package:`, an absolute path)
/// is a violation by itself ([Violation.opaqueUri]), and so is a URI that
/// resolves to a file of this repo whose name does not end in `.dart`: the
/// scan reads `*.dart` files only, so such a library would go unchecked.
/// Likewise a URI that resolves to a file of this repo outside
/// [CryptoImportRule.scannedRoots] (`../../test/x.dart` from `lib/`, a file
/// of another directory under `packages/`): the scan never reads it.
///
/// Limits (accepted, documented):
///  * Symbols are matched by name, not by resolution: anything that merely
///    shares its name with a public top-level declaration of `provider/`
///    counts as a use of it. That errs on the loud side.
///  * A library is reached through its directives, and its public
///    declarations through their names. Members reached without naming a
///    provider declaration (an instance handed out behind a port type by the
///    composition root) are the intended access path and are not findings.
///  * Directives are found by scanning the comment- and string-free code
///    for the keywords at directive position (see
///    [ScannedSource.directives]), not by parsing. The scan does not depend
///    on line breaks or spacing, so `// dart format off` cannot hide one.
///  * Aliases of provider names in the composition root are caught in their
///    plain forms only, see [Violation.providerLeak].
library;

/// One `import`, `export` or `part` directive.
final class Directive {
  /// `import`, `export` or `part`.
  final String keyword;

  /// The URI and, for a conditional import/export, every alternative URI.
  final List<String> uris;

  /// 1-based line of the keyword.
  final int line;

  /// The `show` and `hide` combinators in source order, each with the names
  /// it lists (`export 'a.dart' show A, B hide C;` → show {A, B}, hide {C}).
  final List<({String keyword, Set<String> names})> combinators;

  const Directive(
    this.keyword,
    this.uris,
    this.line, {
    this.combinators = const [],
  });

  @override
  String toString() => '$keyword ${uris.join(' | ')} (line $line)';
}

/// A Dart source reduced to what the rule needs.
final class ScannedSource {
  /// The source with comments removed and every string literal replaced by
  /// a `"#n"` placeholder; code inside string interpolations is kept. Line
  /// breaks are preserved.
  final String code;

  /// The contents of the string literals, by placeholder number.
  final List<String> strings;

  const ScannedSource(this.code, this.strings);

  static final RegExp _placeholder = RegExp(r'"#(\d+)"');

  /// The condition of a conditional import: `if (dart.library.io == "x")`.
  static final RegExp _condition = RegExp(r'\([^()]*\)');

  /// One URI: a string literal, or several adjacent ones (which Dart joins).
  static final RegExp _adjacentLiterals = RegExp(r'"#\d+"(?:\s*"#\d+")*');

  /// A `show` or `hide` combinator keyword.
  static final RegExp _combinator = RegExp(
    r'(?<![A-Za-z0-9_$])(show|hide)(?![A-Za-z0-9_$])',
  );

  /// The combinators of a directive [tail] (the code after the keyword up
  /// to the `;`, conditions removed): the names after each `show`/`hide`
  /// up to the next one. URIs, `deferred` and `as p` precede the first
  /// combinator in Dart's grammar and are not part of a list.
  static List<({String keyword, Set<String> names})> _combinators(String tail) {
    final code = tail.replaceAll(_adjacentLiterals, ' ');
    final keywords = _combinator.allMatches(code).toList();
    return [
      for (var k = 0; k < keywords.length; k++)
        (
          keyword: keywords[k].group(1)!,
          names: {
            for (final name
                in code
                    .substring(
                      keywords[k].end,
                      k + 1 < keywords.length
                          ? keywords[k + 1].start
                          : code.length,
                    )
                    .split(','))
              if (name.trim().isNotEmpty) name.trim(),
          },
        ),
    ];
  }

  /// A directive keyword followed by a string literal, with any or no
  /// whitespace in between. `part of 'x.dart'` and `part of a.b` do not
  /// match (no literal follows the keyword), nor does a declaration that
  /// merely uses the built-in identifier as its name (`part() {}`).
  static final RegExp _keywordAndLiteral = RegExp(
    r'(?<![A-Za-z0-9_$])(import|export|part)\s*(?="#\d+")',
  );

  /// Metadata right before a keyword: `@a`, `@a.b`, `@a.B<int>` (an
  /// argument list ends in `)` and is handled by the caller).
  static final RegExp _annotationBefore = RegExp(
    r'@\s*[A-Za-z_$][A-Za-z0-9_$]*(?:\s*\.\s*[A-Za-z_$][A-Za-z0-9_$]*)*'
    r'(?:\s*<[^;{}()]*>)?$',
  );

  /// The directives of the file. `part of` is not one of them. Adjacent
  /// string literals are joined into one URI; the string a conditional
  /// import compares with is not a URI, every alternative URI is one.
  ///
  /// A directive is `import`, `export` or `part` followed by a string
  /// literal, outside every bracket, at directive position: at the start of
  /// the file (a first-line script tag `#!…` is a comment), or after a `;`
  /// (another directive, `library;`, a declaration), a `}` or metadata
  /// (`@a`, `@a.b(…)`). Whitespace and line
  /// breaks play no role, so `import'x.dart';`, `library;import 'x.dart';`,
  /// `@Foo() import 'x.dart';` and two directives on one line are all found.
  /// Comments and string contents are gone before the scan and cannot fake
  /// or hide one.
  List<Directive> get directives {
    final found = <Directive>[];
    // Bracket depth before each offset; directives exist at depth 0 only.
    final depthAt = List<int>.filled(code.length + 1, 0);
    var depth = 0;
    for (var i = 0; i < code.length; i++) {
      depthAt[i] = depth;
      final c = code[i];
      if (c == '(' || c == '[' || c == '{') depth++;
      if ((c == ')' || c == ']' || c == '}') && depth > 0) depth--;
    }
    depthAt[code.length] = depth;

    for (final match in _keywordAndLiteral.allMatches(code)) {
      if (depthAt[match.start] != 0) continue;
      final before = code.substring(0, match.start).trimRight();
      final atDirectivePosition =
          before.isEmpty ||
          before.endsWith(';') ||
          before.endsWith('}') ||
          before.endsWith(')') ||
          _annotationBefore.hasMatch(before);
      if (!atDirectivePosition) continue;
      var end = match.end;
      while (end < code.length && !(code[end] == ';' && depthAt[end] == 0)) {
        end++;
      }
      final tail = code.substring(match.end, end).replaceAll(_condition, ' ');
      found.add(
        Directive(
          match.group(1)!,
          [
            for (final uri in _adjacentLiterals.allMatches(tail))
              [
                for (final part in _placeholder.allMatches(uri.group(0)!))
                  strings[int.parse(part.group(1)!)],
              ].join(),
          ],
          '\n'.allMatches(code.substring(0, match.start)).length + 1,
          combinators: _combinators(tail),
        ),
      );
    }
    return found;
  }

  /// Whether [identifier] occurs as a whole word in code (not in a comment
  /// or string literal).
  bool usesIdentifier(String identifier) => RegExp(
    '(?<![A-Za-z0-9_\$])${RegExp.escape(identifier)}(?![A-Za-z0-9_\$])',
  ).hasMatch(code);
}

/// Strips comments and string literals from Dart [source].
///
/// A script tag (`#!/usr/bin/env dart`) on the first line, after an
/// optional byte order mark, is a comment: dropped, its line break kept, so
/// that the directive after it is at the start of the code (review finding
/// r1-02 F1).
ScannedSource scanDartSource(String source) {
  final scanner = _Scanner(source);
  final start = source.startsWith('\uFEFF') ? 1 : 0;
  if (source.startsWith('#!', start)) {
    final lineEnd = source.indexOf('\n', start);
    scanner.i = lineEnd < 0 ? source.length : lineEnd;
  }
  scanner.code(stopAtClosingBrace: false);
  return ScannedSource(scanner.out.toString(), scanner.strings);
}

final class _Scanner {
  _Scanner(this.s);

  final String s;
  final StringBuffer out = StringBuffer();
  final List<String> strings = [];
  int i = 0;

  static bool _isIdentifierChar(String c) =>
      RegExp(r'[A-Za-z0-9_$]').hasMatch(c);

  bool _at(String text) => s.startsWith(text, i);

  /// Scans code. Inside a `${…}` interpolation ([stopAtClosingBrace])
  /// returns at the matching `}` without consuming it.
  void code({required bool stopAtClosingBrace}) {
    var depth = 0;
    while (i < s.length) {
      final c = s[i];
      if (_at('//')) {
        while (i < s.length && s[i] != '\n') {
          i++;
        }
      } else if (_at('/*')) {
        _blockComment();
      } else if (c == "'" || c == '"') {
        _string(raw: false);
      } else if (c == 'r' &&
          i + 1 < s.length &&
          (s[i + 1] == "'" || s[i + 1] == '"') &&
          (i == 0 || !_isIdentifierChar(s[i - 1]))) {
        i++;
        _string(raw: true);
      } else if (stopAtClosingBrace && c == '}' && depth == 0) {
        return;
      } else {
        if (c == '{') depth++;
        if (c == '}') depth--;
        out.write(c);
        i++;
      }
    }
  }

  /// Block comments nest in Dart. Line breaks are kept for line numbers.
  void _blockComment() {
    var depth = 0;
    while (i < s.length) {
      if (_at('/*')) {
        depth++;
        i += 2;
      } else if (_at('*/')) {
        depth--;
        i += 2;
        if (depth == 0) break;
      } else {
        if (s[i] == '\n') out.write('\n');
        i++;
      }
    }
    out.write(' ');
  }

  /// Scans one string literal starting at its opening quote. Emits a
  /// placeholder, then the code of its interpolations.
  void _string({required bool raw}) {
    final quote = s[i];
    final delimiter = _at(quote * 3) ? quote * 3 : quote;
    i += delimiter.length;
    final content = StringBuffer();
    final index = strings.length;
    strings.add('');
    out.write('"#$index"');
    while (i < s.length) {
      if (_at(delimiter)) {
        i += delimiter.length;
        break;
      }
      final c = s[i];
      if (!raw && c == r'\' && i + 1 < s.length) {
        content
          ..write(c)
          ..write(s[i + 1]);
        i += 2;
      } else if (!raw && _at(r'${')) {
        i += 2;
        out.write(' ');
        code(stopAtClosingBrace: true);
        out.write(' ');
        if (i < s.length) i++; // the closing brace
      } else if (!raw &&
          c == r'$' &&
          i + 1 < s.length &&
          RegExp(r'[A-Za-z_]').hasMatch(s[i + 1])) {
        i++;
        out.write(' ');
        while (i < s.length && RegExp(r'[A-Za-z0-9_]').hasMatch(s[i])) {
          out.write(s[i]);
          i++;
        }
        out.write(' ');
      } else {
        if (c == '\n') out.write('\n');
        content.write(c);
        i++;
      }
    }
    strings[index] = content.toString();
  }
}

/// The kinds of violation the rule knows.
enum Violation {
  /// A crypto package is imported (or included as a part) outside
  /// `crypto/provider/`, or exported anywhere, also inside `provider/`.
  ///
  /// Exports are banned in `provider/` too: the composition root imports
  /// `provider/` and may not import a crypto package itself, so the names
  /// of a crypto package can reach the root (and through its public
  /// surface the app) only by a re-export from `provider/`, which
  /// [providerLeak] would not see (it knows only the names declared in
  /// `provider/`).
  cryptoPackage,

  /// A package is imported that the test has not classified as crypto or
  /// non-crypto.
  unclassifiedPackage,

  /// A file under `crypto/provider/` is imported (or included as a part)
  /// from outside `provider/` and the composition root.
  providerImport,

  /// A file under `crypto/provider/` is exported from outside `provider/`.
  providerExport,

  /// The name of a public top-level declaration of `provider/` (class,
  /// mixin, enum, extension, typedef, function, variable, getter, setter)
  /// is used outside `provider/` and the composition root.
  providerSymbol,

  /// A directive URI the rule cannot resolve to a library, or one that
  /// resolves to a file of this repo (a relative URI, `package:` of the
  /// light client or of the app) that the scan never reads: its name does
  /// not end in `.dart`, or it lies outside [CryptoImportRule.scannedRoots].
  /// See the library doc. Reported for
  /// `import`, `export` and `part` and every conditional alternative,
  /// everywhere, also inside `provider/`. `dart:` and other packages'
  /// URIs are not affected.
  opaqueUri,

  /// A provider name in the composition root outside a function,
  /// constructor or method body: in a `typedef`, a field or top-level
  /// variable (its type or its initialiser, from which the type is
  /// inferred), a signature, a getter or an initialiser list. The root is
  /// exported through the barrel; a provider type in its public surface
  /// would hand the adapters to the app.
  ///
  /// A body is `{…}` or `=> …;` directly after a parameter list
  /// ([CryptoImportRule.declaredSurface]). Limit: an adapter instance
  /// handed out behind a port or `Object` type by a method is not a finding
  /// (that is the intended access path for ports); the positive list of the
  /// root's public top-level names and review cover what a new member
  /// returns.
  providerLeak,

  /// A testing-only entry point is used in shipped code: the
  /// `@visibleForTesting` members `overrideCryptoForTesting`,
  /// `overrideCryptoBuildForTesting`, `resetCryptoForTesting`, `CryptoRoot.standard`/`.of`/`.fromRegistry`
  /// and `SuiteRegistry.withTestSuites` outside the files that declare or
  /// re-export them, or a directive that names `crypto_testing.dart`. The
  /// analyzer's `invalid_use_of_visible_for_testing_member` does not fire
  /// across packages in every case; this check does not depend on it.
  ///
  /// Also a `typedef` of `CryptoRoot` or `SuiteRegistry`
  /// (`typedef R = CryptoRoot;`), anywhere in scope: `R.standard()` would
  /// otherwise build a root under a name the check does not know (review
  /// finding r1-02 F3).
  ///
  /// Limit: matched by name. A root built in a test and handed to shipped
  /// code as a value is by design (that is what the override does).
  testingOnly,

  /// A library of the crypto core ([CryptoImportRule.coreDirs],
  /// `crypto_root.dart`) is exported from a file other than the barrel,
  /// `crypto_testing.dart` (both with checked `show` lists) or a file of the
  /// same directory exporting it. The barrel re-exports protocol
  /// files under `src/crypto/` in full; an `export 'api/api.dart';` in one
  /// of them would bypass its `show` lists (review finding r1-0506 F1).
  coreExport,

  /// `api/` imports something other than `dart:` and `api/`; `suite/`
  /// something other than `dart:`, `package:meta`, `api/` and `suite/`;
  /// `proto/`, `policy/` or `identity/` something outside their list (see
  /// [CryptoImportRule.coreDirs]: besides `dart:` and `package:meta`,
  /// `proto/` sees `api/`, `policy/` also `suite/` and `proto/`, `identity/`
  /// also `policy/`); `network/v24/` something outside its list (see
  /// [CryptoImportRule.linkLayerDir]); or `provider/` something other than `dart:`, packages, `api/` and
  /// `provider/`.
  layering,

  /// A file under `lib/` of the package or of the app, outside
  /// `src/generated/`, imports or exports the generated messages of
  /// `crypto.proto`. `proto/` is the one reader of these messages: the
  /// generated code reads signed bytes differently from the node.
  generatedCrypto,

  /// `StandardSuites` is used outside `suite/` and the composition root, or
  /// an id is made from a literal outside `api/`, `suite/`, `provider/` and
  /// the root: `AlgId(…)`/`SuiteId(…)`, the tear-offs of `new`, `fromWire`
  /// and `readFrom`, `readFrom(` with a list literal, or `fromWire(`,
  /// `algId(` or `suiteId(` with a number literal (MS-CA spec §8.2: protocol
  /// code gets ids from codecs and suites from the registry). Also
  /// `algIdValue`/`suiteIdValue`, the numbers of ids, used outside the
  /// crypto core.
  ///
  /// This is a text check for the obvious forms, not a proof. It does not
  /// see an id decoded from bytes or a number that are constant elsewhere
  /// (`SuiteId.readFrom(someConstList)`, `SuiteId.fromWire(someConst)`), a
  /// literal wrapped in another expression
  /// (`SuiteId.readFrom(Uint8List.fromList([1, 0x11]))`,
  /// `SuiteId.fromWire(-(-0x0111))`, `SuiteId.fromWire(true ? 0x0111 : 0)`),
  /// a tear-off of `algId`/`suiteId` (common variable names),
  /// an alias of the id class (`typedef S = SuiteId;`), nor a branch on an
  /// id's printed or encoded form (`id.toString() == '0x0181'`,
  /// `id.toBytes()[1] == 1`). Those need review.
  registryAccess,
}

/// One finding: what, and where.
final class Finding {
  final Violation violation;
  final String detail;

  const Finding(this.violation, this.detail);

  @override
  String toString() => '${violation.name}: $detail';
}

/// The rule. Paths are repo-relative with `/` separators.
final class CryptoImportRule {
  CryptoImportRule({
    required this.cryptoPackages,
    required this.nonCryptoPackages,
    required this.providerSymbols,
  });

  /// Packages that implement cryptographic primitives.
  final Set<String> cryptoPackages;

  /// Every other package the two manifests name.
  final Set<String> nonCryptoPackages;

  /// The public top-level names declared under `crypto/provider/`, see
  /// [declaredTopLevelNames].
  final Set<String> providerSymbols;

  /// The directories the rule scans (repo-relative, with a trailing `/`):
  /// everything that ships or drives the shipped code. A directive in a
  /// scanned file may reach a repo file only inside them. Generated files
  /// there (`*.g.dart`, `*.pb.dart`) are scanned like any other.
  static const List<String> scannedRoots = [
    'packages/redpanda_light_client/lib/',
    'packages/redpanda_light_client/bin/',
    'packages/redpanda_light_client/tool/',
    'lib/',
    'integration_test/',
    'tool/',
  ];

  static const String packageName = 'redpanda_light_client';
  static const String appPackageName = 'redpanda';
  static const String packageLib = 'packages/redpanda_light_client/lib/';
  static const String appLib = 'lib/';
  static const String cryptoDir = '${packageLib}src/crypto/';
  static const String providerDir = '${cryptoDir}provider/';
  static const String apiDir = '${cryptoDir}api/';
  static const String suiteDir = '${cryptoDir}suite/';
  static const String protoDir = '${cryptoDir}proto/';
  static const String policyDir = '${cryptoDir}policy/';
  static const String identityDir = '${cryptoDir}identity/';

  /// The directories of the crypto core besides `provider/`. A library of
  /// one of them is exported only inside it, by the barrel and by
  /// [testingLibrary].
  static const List<String> coreDirs = [
    apiDir,
    suiteDir,
    protoDir,
    policyDir,
    identityDir,
  ];

  /// Where the generated messages of `crypto.proto` live
  /// (`crypto.pb.dart` and its companions).
  static const String generatedCrypto = '${generatedDir}crypto.pb';
  static const String generatedDir = '${packageLib}src/generated/';

  /// `proto/`, `policy/` and `identity/`: directory → the directories of the
  /// crypto core it may import. All three may also import `dart:` and
  /// `package:meta`.
  static const Map<String, List<String>> _upperLayers = {
    protoDir: [apiDir, protoDir],
    policyDir: [apiDir, suiteDir, protoDir, policyDir],
    identityDir: [apiDir, suiteDir, protoDir, policyDir, identityDir],
  };

  static bool _mayImport(String layer, String to) =>
      to == 'dart:' ||
      to == 'package:meta' ||
      _upperLayers[layer]!.any(to.startsWith);

  /// The protocol-24 link layer. It takes its ports from the caller: besides
  /// its own directory it imports only [_linkLayerImports], `package:meta` and
  /// the SDK without `dart:io`. It makes no id (the rules on ids below apply).
  static const String linkLayerDir = '${packageLib}src/network/v24/';

  static const List<String> _linkLayerImports = [
    apiDir,
    suiteDir,
    protoDir,
    policyDir,
    identityDir,
    linkLayerDir,
  ];

  static const String compositionRoot = '${cryptoDir}crypto_root.dart';

  /// The public library that re-exports the testing-only entry points for
  /// tests of the package and of the app. Nothing in scope may import it.
  static const String testingLibrary = '${packageLib}crypto_testing.dart';

  /// The package's public library, the barrel.
  static const String barrel = '${packageLib}redpanda_light_client.dart';

  /// The functions that swap the crypto core of the isolate.
  static const Set<String> testingOnlyFunctions = {
    'overrideCryptoForTesting',
    'overrideCryptoBuildForTesting',
    'resetCryptoForTesting',
  };

  /// `CryptoRoot.standard` / `.of` / `.fromRegistry`, called or torn off.
  static final RegExp _rootConstruction = RegExp(
    r'(?<![A-Za-z0-9_$])CryptoRoot\s*\.\s*(standard|of|fromRegistry)'
    r'(?![A-Za-z0-9_$])',
  );

  /// `SuiteRegistry.withTestSuites`, called or torn off.
  static final RegExp _testRegistryConstruction = RegExp(
    r'(?<![A-Za-z0-9_$])SuiteRegistry\s*\.\s*withTestSuites(?![A-Za-z0-9_$])',
  );

  /// `typedef R = CryptoRoot;`, `typedef R<T> = p.SuiteRegistry;`: an
  /// alias of a class whose constructors are testing-only.
  static final RegExp _testingClassTypedef = RegExp(
    r'(?<![A-Za-z0-9_$])typedef\s+[A-Za-z_$][A-Za-z0-9_$]*\s*'
    r'(?:<[^=;]*>\s*)?=\s*(?:[A-Za-z_$][A-Za-z0-9_$]*\s*\.\s*)?'
    r'(CryptoRoot|SuiteRegistry)\s*;',
  );

  /// `Random(…)`, `Random.secure(…)` and the tear-offs `Random.new` /
  /// `Random.secure`, with or without an import prefix.
  static final RegExp _randomConstruction = RegExp(
    r'(?<![A-Za-z0-9_$])Random\s*(?:\(|\.\s*(?:secure|new)(?![A-Za-z0-9_$]))',
  );

  /// How often [source] makes a `dart:math` random generator itself:
  /// `Random()`, `Random(seed)`, `Random.secure()` and their tear-offs, in
  /// code (comments and strings excluded).
  ///
  /// What this cannot see: a `Random` (or its bytes) passed in from
  /// elsewhere, a generator behind another name (`typedef R = Random;`, a
  /// subclass), randomness from `dart:ffi` or the platform, and whatever a
  /// package classified as non-crypto draws internally (`uuid`).
  static int countRandomConstructions(String source) =>
      _randomConstruction.allMatches(scanDartSource(source).code).length;

  /// The class that holds the registry rows and the id constants.
  static const String registryMirror = 'StandardSuites';

  /// What [target] returns for a URI the rule cannot resolve.
  static const String opaque = 'opaque:';

  /// `AlgId(` / `SuiteId(`: a constructor call or an object pattern, but
  /// not `AlgId.readFrom(bytes)` and not a mere type annotation.
  static final RegExp _idConstruction = RegExp(
    r'(?<![A-Za-z0-9_$])(AlgId|SuiteId)\s*\(',
  );

  /// `AlgId.new` / `SuiteId.new`: the constructor as a tear-off or call. And
  /// `fromWire` or `readFrom` not followed by its argument list, so torn off.
  static final RegExp _idTearOff = RegExp(
    r'(?<![A-Za-z0-9_$])(AlgId|SuiteId)\s*\.\s*'
    r'(new(?![A-Za-z0-9_$])|(?:fromWire|readFrom)(?![A-Za-z0-9_$])(?!\s*\())',
  );

  /// `AlgId.readFrom([…` / `SuiteId.readFrom((const <int>[…`: decoding a
  /// list literal is a literal id.
  static final RegExp _idFromLiteralBytes = RegExp(
    r'(?<![A-Za-z0-9_$])(AlgId|SuiteId)\s*\.\s*readFrom\s*\(\s*'
    r'(?:\(\s*)*(?:const\s*)?(?:<[^<>]*>\s*)?\[',
  );

  /// `AlgId.fromWire(0x0181)` or `fromWire((0x0181))`: a number literal is a
  /// literal id.
  static final RegExp _idFromLiteralNumber = RegExp(
    r'(?<![A-Za-z0-9_$])(AlgId|SuiteId)\s*\.\s*fromWire\s*\(\s*(?:\(\s*)*[0-9]',
  );

  /// `algId(0x0181)` or `suiteId((0x0111))`, the translations of `proto/`,
  /// with a number literal.
  static final RegExp _idTranslatedFromLiteral = RegExp(
    r'(?<![A-Za-z0-9_$])(algId|suiteId)\s*\(\s*(?:\(\s*)*[0-9]',
  );

  /// The translations of an id back to its number.
  static const Set<String> idValueFunctions = {'algIdValue', 'suiteIdValue'};

  /// The names of the classes, mixins, enums and extensions [source]
  /// declares.
  static Set<String> declaredTypeNames(String source) => {
    for (final match in RegExp(
      r'\b(?:class|mixin(?!\s+class\b)|enum|extension(?:\s+type)?)\s+'
      r'([A-Za-z_][A-Za-z0-9_]*)',
    ).allMatches(scanDartSource(source).code))
      if (match.group(1) != 'on') match.group(1)!,
  };

  /// The public and private top-level names [source] declares: classes,
  /// mixins, enums, named extensions, extension types, typedefs, functions,
  /// getters, setters and variables.
  ///
  /// Throws [FormatException] for a top-level declaration whose name it
  /// cannot tell (several variables in one declaration): rather loud than a
  /// name silently missed.
  static Set<String> declaredTopLevelNames(String source) => {
    for (final chunk in _topLevelChunks(scanDartSource(source).code))
      ?_declaredName(chunk),
  };

  /// The top-level declarations and directives of [code], each with the
  /// content of its bracket groups removed (`f(int a) {…}` → `f() {}`).
  static List<String> _topLevelChunks(String code) => [
    for (final chunk in _topLevel(code)) chunk.flat,
  ];

  /// The top-level declarations and directives of [code]: flattened as for
  /// [_topLevelChunks], and in full.
  static List<({String flat, String full})> _topLevel(String code) {
    final chunks = <({String flat, String full})>[];
    final flat = StringBuffer();
    final full = StringBuffer();
    var depth = 0;
    void end() {
      final chunk = flat.toString().trim();
      if (chunk.isNotEmpty) {
        chunks.add((flat: chunk, full: full.toString().trim()));
      }
      flat.clear();
      full.clear();
    }

    for (var i = 0; i < code.length; i++) {
      final c = code[i];
      full.write(c);
      if (c == '(' || c == '[' || c == '{') {
        if (depth == 0) flat.write(c);
        depth++;
      } else if (c == ')' || c == ']' || c == '}') {
        depth--;
        if (depth == 0) {
          flat.write(c);
          // A body ends the declaration; a map or closure after `=` or
          // `=>` does not.
          if (c == '}' && !flat.toString().contains('=')) end();
        }
      } else if (depth == 0) {
        if (c == ';') {
          end();
        } else {
          flat.write(c);
        }
      }
    }
    end();
    return chunks;
  }

  static bool _names(String code, String identifier) => RegExp(
    '(?<![A-Za-z0-9_\$])${RegExp.escape(identifier)}(?![A-Za-z0-9_\$])',
  ).hasMatch(code);

  /// The declared surface of [code]: everything except the bodies of
  /// functions, methods, factories and constructors. Type declarations are
  /// entered, so the members of a class are treated like top-level
  /// declarations.
  ///
  /// A body is the `{…}` or `=> …` that directly follows the parameter
  /// list. What stays, on purpose: typedefs, variables and fields with
  /// their initialisers (the type is inferred from them), getters with
  /// their bodies, signatures, and a constructor with an initialiser list
  /// as a whole.
  static String declaredSurface(String code) {
    final out = StringBuffer();
    for (final chunk in _topLevel(code)) {
      var text = chunk.flat.replaceAll(_annotation, ' ').trim();
      if (text.isEmpty || _directiveKeyword.hasMatch(text)) continue;
      while (_typeArguments.hasMatch(text)) {
        text = text.replaceAll(_typeArguments, '');
      }
      final full = chunk.full;
      final headEnd = RegExp(r'=|\{\}').firstMatch(text)?.start ?? text.length;
      final head = text.substring(0, headEnd).trim();
      final isTypedef = RegExp(r'^typedef\b').hasMatch(text);
      final open = full.indexOf('{');
      if (!isTypedef && _typeKeyword.hasMatch(head) && open >= 0) {
        out
          ..writeln(full.substring(0, open))
          ..writeln(
            declaredSurface(full.substring(open + 1, full.lastIndexOf('}'))),
          );
      } else if (!isTypedef &&
          head.replaceFirst(_bodyModifier, '').trim().endsWith('()')) {
        // The body starts at the first `{` or `=>` outside every bracket.
        var depth = 0;
        var end = full.length;
        for (var i = 0; i < full.length; i++) {
          final c = full[i];
          if (depth == 0 && (c == '{' || full.startsWith('=>', i))) {
            end = i;
            break;
          }
          if (c == '(' || c == '[' || c == '{') depth++;
          if (c == ')' || c == ']' || c == '}') depth--;
        }
        out.writeln(full.substring(0, end));
      } else {
        out.writeln(full);
      }
    }
    return out.toString();
  }

  static final RegExp _annotation = RegExp(r'@[A-Za-z0-9_.$]+(?:[ \t]*\(\))?');
  static final RegExp _typeArguments = RegExp(r'<[^<>]*>');
  static final RegExp _typeKeyword = RegExp(
    r'\b(?:class|mixin|enum|extension)\b',
  );
  static final RegExp _typeName = RegExp(
    r'\b(?:class|mixin(?!\s+class\b)|enum|extension(?:\s+type)?)\s+'
    r'([A-Za-z_$][A-Za-z0-9_$]*)',
  );
  static final RegExp _directiveKeyword = RegExp(
    r'^(?:import|export|part|library)\b',
  );
  static final RegExp _bodyModifier = RegExp(r'\b(?:async|sync)\s*\*?\s*$');
  static final RegExp _nameBeforeParameters = RegExp(
    r'([A-Za-z_$][A-Za-z0-9_$]*)\s*\(\)$',
  );
  static final RegExp _lastName = RegExp(r'([A-Za-z_$][A-Za-z0-9_$]*)$');
  static const Set<String> _notAName = {
    'Function',
    'void',
    'dynamic',
    'var',
    'final',
    'const',
    'late',
    'external',
    'typedef',
    'get',
    'set',
  };

  /// The name one flattened top-level [chunk] declares; null for a
  /// directive and for an unnamed extension.
  static String? _declaredName(String chunk) {
    var text = chunk.replaceAll(_annotation, ' ').trim();
    if (text.isEmpty || _directiveKeyword.hasMatch(text)) return null;
    while (_typeArguments.hasMatch(text)) {
      text = text.replaceAll(_typeArguments, '');
    }
    final headEnd = RegExp(r'=|\{\}').firstMatch(text)?.start ?? text.length;
    var head = text.substring(0, headEnd).trim();
    if (_typeKeyword.hasMatch(head)) {
      final name = _typeName.firstMatch(head)?.group(1);
      return name == 'on' ? null : name;
    }
    head = head.replaceFirst(_bodyModifier, '').trim();
    final name = (head.endsWith('()') ? _nameBeforeParameters : _lastName)
        .firstMatch(head)
        ?.group(1);
    if (name == null || _notAName.contains(name) || text.contains(',')) {
      throw FormatException(
        'cannot tell the name this top-level declaration introduces '
        '(declare one variable per statement)',
        chunk,
      );
    }
    return name;
  }

  static List<String> _normalised(Iterable<String> base, String path) {
    final parts = [...base];
    for (final segment in path.split('/')) {
      if (segment == '.' || segment.isEmpty) continue;
      if (segment == '..') {
        if (parts.isNotEmpty) parts.removeLast();
      } else {
        parts.add(segment);
      }
    }
    return parts;
  }

  /// Joins a relative URI to the directory of [fromPath] and normalises
  /// `.`, `..` and empty segments.
  static String resolveRelative(String fromPath, String uri) =>
      _normalised(fromPath.split('/')..removeLast(), uri).join('/');

  static final RegExp _scheme = RegExp(r'^[A-Za-z][A-Za-z0-9+.\-]*:');

  /// What [uri], written in the file [fromPath], refers to: `dart:` for the
  /// SDK, `package:<name>` for another package, the repo-relative path of a
  /// file of this repo, or [opaque] when the rule cannot tell.
  ///
  /// Percent-encoding is decoded first, and `.`/`..`/empty segments are
  /// resolved in `package:` paths too, so that
  /// `package:redpanda_light_client/src/crypto/api/../%70rovider/x.dart` is
  /// the provider file it loads.
  static String target(String fromPath, String uri) {
    if (uri.contains(r'\')) return opaque;
    final String decoded;
    try {
      decoded = Uri.decodeComponent(uri);
    } on ArgumentError {
      return opaque;
    }
    if (decoded.startsWith('dart:')) return 'dart:';
    if (decoded.startsWith('package:')) {
      final rest = decoded.substring('package:'.length);
      final slash = rest.indexOf('/');
      final name = slash < 0 ? rest : rest.substring(0, slash);
      final path = _normalised(
        const [],
        slash < 0 ? '' : rest.substring(slash + 1),
      ).join('/');
      if (name == packageName) return '$packageLib$path';
      if (name == appPackageName) return '$appLib$path';
      return 'package:$name';
    }
    if (_scheme.hasMatch(decoded) || decoded.startsWith('/')) return opaque;
    return resolveRelative(fromPath, decoded);
  }

  /// The findings for the file at [path] with content [source].
  List<Finding> check(String path, String source) {
    final scanned = scanDartSource(source);
    final findings = <Finding>[];
    final inProvider = path.startsWith(providerDir);
    final isRoot = path == compositionRoot;

    for (final directive in scanned.directives) {
      for (final uri in directive.uris) {
        final where = "${directive.keyword} '$uri' (line ${directive.line})";
        final to = target(path, uri);

        if (to == opaque) {
          findings.add(Finding(Violation.opaqueUri, where));
          continue;
        }
        if (to != 'dart:' &&
            !to.startsWith('package:') &&
            !to.endsWith('.dart')) {
          findings.add(
            Finding(
              Violation.opaqueUri,
              '$where: $to is not a .dart file, the rule does not scan it',
            ),
          );
          continue;
        }
        if (to != 'dart:' &&
            !to.startsWith('package:') &&
            !scannedRoots.any(to.startsWith)) {
          findings.add(
            Finding(
              Violation.opaqueUri,
              '$where: $to is outside the scanned directories, the rule '
              'does not scan it',
            ),
          );
          continue;
        }

        if (to.startsWith('package:')) {
          final name = to.substring('package:'.length);
          if (cryptoPackages.contains(name)) {
            if (!inProvider || directive.keyword == 'export') {
              findings.add(Finding(Violation.cryptoPackage, where));
            }
          } else if (!nonCryptoPackages.contains(name)) {
            findings.add(Finding(Violation.unclassifiedPackage, where));
          }
        }

        if (to.startsWith(providerDir) && !inProvider) {
          if (directive.keyword == 'export') {
            findings.add(Finding(Violation.providerExport, where));
          } else if (!isRoot) {
            findings.add(Finding(Violation.providerImport, where));
          }
        }

        if (directive.keyword == 'export' &&
            (coreDirs.any(to.startsWith) || to == compositionRoot) &&
            !(path == barrel ||
                path == testingLibrary ||
                coreDirs.any(
                  (dir) => path.startsWith(dir) && to.startsWith(dir),
                ))) {
          findings.add(Finding(Violation.coreExport, where));
        }

        if (to == testingLibrary && path != testingLibrary) {
          findings.add(Finding(Violation.testingOnly, where));
        }

        if (path.startsWith(apiDir) &&
            !(to == 'dart:' || to.startsWith(apiDir))) {
          findings.add(Finding(Violation.layering, 'api/: $where'));
        }
        if (path.startsWith(suiteDir) &&
            !(to == 'dart:' ||
                to == 'package:meta' ||
                to.startsWith(apiDir) ||
                to.startsWith(suiteDir))) {
          findings.add(Finding(Violation.layering, 'suite/: $where'));
        }
        if ((path.startsWith(packageLib) || path.startsWith(appLib)) &&
            !path.startsWith(generatedDir) &&
            to.startsWith(generatedCrypto)) {
          findings.add(Finding(Violation.generatedCrypto, where));
        }
        if (path.startsWith(linkLayerDir) &&
            !(to == 'dart:'
                ? !Uri.decodeComponent(uri).startsWith('dart:io')
                : to == 'package:meta' ||
                      _linkLayerImports.any(to.startsWith))) {
          findings.add(Finding(Violation.layering, 'network/v24/: $where'));
        }
        for (final layer in _upperLayers.keys) {
          if (path.startsWith(layer) && !_mayImport(layer, to)) {
            final name = layer.substring(cryptoDir.length);
            findings.add(Finding(Violation.layering, '$name: $where'));
          }
        }
        if (inProvider &&
            !(to == 'dart:' ||
                to.startsWith('package:') ||
                to.startsWith(apiDir) ||
                to.startsWith(providerDir))) {
          findings.add(Finding(Violation.layering, 'provider/: $where'));
        }
      }
    }

    if (!inProvider && !isRoot) {
      for (final symbol in providerSymbols) {
        if (scanned.usesIdentifier(symbol)) {
          findings.add(Finding(Violation.providerSymbol, symbol));
        }
      }
    }
    if (isRoot) {
      final surface = declaredSurface(scanned.code);
      for (final symbol in providerSymbols) {
        if (_names(surface, symbol)) {
          findings.add(
            Finding(
              Violation.providerLeak,
              '$symbol outside a function body (typedef, field, variable, '
              'getter, signature or initialiser list)',
            ),
          );
        }
      }
    }
    final inSuite = path.startsWith(suiteDir);
    if (!isRoot && path != testingLibrary) {
      for (final name in testingOnlyFunctions) {
        if (scanned.usesIdentifier(name)) {
          findings.add(Finding(Violation.testingOnly, name));
        }
      }
      final construction = _rootConstruction.firstMatch(scanned.code);
      if (construction != null) {
        findings.add(
          Finding(Violation.testingOnly, 'CryptoRoot.${construction.group(1)}'),
        );
      }
    }
    for (final alias in _testingClassTypedef.allMatches(scanned.code)) {
      findings.add(
        Finding(
          Violation.testingOnly,
          'typedef of ${alias.group(1)} (hides its testing-only '
          'constructors from this check)',
        ),
      );
    }
    if (!inSuite && _testRegistryConstruction.hasMatch(scanned.code)) {
      findings.add(
        Finding(Violation.testingOnly, 'SuiteRegistry.withTestSuites'),
      );
    }
    if (!inSuite && !isRoot && scanned.usesIdentifier(registryMirror)) {
      findings.add(Finding(Violation.registryAccess, registryMirror));
    }
    if (!isRoot &&
        !inProvider &&
        ![suiteDir, ..._upperLayers.keys].any(path.startsWith)) {
      for (final name in idValueFunctions) {
        if (scanned.usesIdentifier(name)) {
          findings.add(Finding(Violation.registryAccess, name));
        }
      }
    }
    if (!inSuite && !isRoot && !inProvider && !path.startsWith(apiDir)) {
      final translated = _idTranslatedFromLiteral.firstMatch(scanned.code);
      if (translated != null) {
        findings.add(
          Finding(
            Violation.registryAccess,
            '${translated.group(1)}(…) literal',
          ),
        );
      }
      final literal = _idConstruction.firstMatch(scanned.code);
      if (literal != null) {
        findings.add(
          Finding(Violation.registryAccess, '${literal.group(1)}(…) literal'),
        );
      }
      final tearOff = _idTearOff.firstMatch(scanned.code);
      if (tearOff != null) {
        findings.add(
          Finding(
            Violation.registryAccess,
            '${tearOff.group(1)}.${tearOff.group(2)} tear-off',
          ),
        );
      }
      final decoded = _idFromLiteralBytes.firstMatch(scanned.code);
      if (decoded != null) {
        findings.add(
          Finding(
            Violation.registryAccess,
            '${decoded.group(1)}.readFrom([…]) literal',
          ),
        );
      }
      final number = _idFromLiteralNumber.firstMatch(scanned.code);
      if (number != null) {
        findings.add(
          Finding(
            Violation.registryAccess,
            '${number.group(1)}.fromWire(…) literal',
          ),
        );
      }
    }
    return findings;
  }
}

/// The names under `dependencies:` and `dev_dependencies:` (and
/// `dependency_overrides:`) of a `pubspec.yaml`, read without a YAML parser:
/// the keys indented by exactly two spaces below those top-level keys.
Set<String> pubspecDependencyNames(String pubspec) {
  const sections = {'dependencies', 'dev_dependencies', 'dependency_overrides'};
  final names = <String>{};
  String? section;
  for (final line in pubspec.split('\n')) {
    final topLevel = RegExp(r'^([A-Za-z_][A-Za-z0-9_]*):').firstMatch(line);
    if (topLevel != null) {
      section = topLevel.group(1);
      continue;
    }
    if (!sections.contains(section)) continue;
    final entry = RegExp(r'^  ([A-Za-z_][A-Za-z0-9_]*):').firstMatch(line);
    if (entry != null) names.add(entry.group(1)!);
  }
  return names;
}
