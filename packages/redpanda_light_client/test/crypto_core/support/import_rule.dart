/// The crypto import rule (MS-CA spec §8.1, acceptance criterion 2) as pure
/// functions over source text, so that `crypto_import_rule_test.dart` can
/// test the scanner itself on in-memory snippets.
///
/// Limits (accepted, documented):
///  * A directive URI must be a single string literal; adjacent-literal
///    concatenation (`import 'a' 'b';`) is not resolved.
///  * Symbols are matched by name, not by resolution: a class that merely
///    shares its name with a provider adapter counts as a use of it.
///  * Reflection-free Dart has no other way to reach a library, so imports,
///    exports, parts and names cover it.
library;

/// One `import`, `export` or `part` directive.
final class Directive {
  /// `import`, `export` or `part`.
  final String keyword;

  /// The URI and, for a conditional import/export, every alternative URI.
  final List<String> uris;

  /// 1-based line of the keyword.
  final int line;

  const Directive(this.keyword, this.uris, this.line);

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

  static final RegExp _directive = RegExp(
    r'^[ \t]*(import|export|part)\s+(?!of\b)([^;]*);',
    multiLine: true,
  );
  static final RegExp _placeholder = RegExp(r'"#(\d+)"');

  /// The directives of the file. `part of` is not one of them.
  List<Directive> get directives => [
    for (final match in _directive.allMatches(code))
      Directive(match.group(1)!, [
        for (final uri in _placeholder.allMatches(match.group(2)!))
          strings[int.parse(uri.group(1)!)],
      ], '\n'.allMatches(code.substring(0, match.start)).length + 1),
  ];

  /// Whether [identifier] occurs as a whole word in code (not in a comment
  /// or string literal).
  bool usesIdentifier(String identifier) => RegExp(
    '(?<![A-Za-z0-9_\$])${RegExp.escape(identifier)}(?![A-Za-z0-9_\$])',
  ).hasMatch(code);
}

/// Strips comments and string literals from Dart [source].
ScannedSource scanDartSource(String source) {
  final scanner = _Scanner(source)..code(stopAtClosingBrace: false);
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

/// The kinds of violation the rule knows. The ratchet pins them per file.
enum Violation {
  /// A crypto package is imported or exported outside `crypto/provider/`.
  cryptoPackage,

  /// A package is imported that the test has not classified as crypto or
  /// non-crypto.
  unclassifiedPackage,

  /// A file under `crypto/provider/` is imported (or included as a part)
  /// from outside `provider/` and the composition root.
  providerImport,

  /// A file under `crypto/provider/` is exported from outside `provider/`.
  providerExport,

  /// The name of a provider class is used outside `provider/` and the
  /// composition root.
  providerSymbol,

  /// `CryptoUtils` or one of its companion types is used.
  legacySymbol,

  /// `api/` imports something other than `dart:`, `package:meta` and
  /// `api/`; `suite/` something other than `dart:`, `api/` and `suite/`; or
  /// `provider/` something other than `dart:`, packages, `api/` and
  /// `provider/`.
  layering,

  /// `StandardSuites` is used outside `suite/` and the composition root, or
  /// an `AlgId(…)`/`SuiteId(…)` is constructed outside `api/`, `suite/`,
  /// `provider/` and the root (MS-CA spec §8.2: protocol code gets ids from
  /// codecs and suites from the registry, and cannot branch on a constant).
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

  /// The names of the classes declared under `crypto/provider/`.
  final Set<String> providerSymbols;

  static const String packageName = 'redpanda_light_client';
  static const String appPackageName = 'redpanda';
  static const String packageLib = 'packages/redpanda_light_client/lib/';
  static const String appLib = 'lib/';
  static const String cryptoDir = '${packageLib}src/crypto/';
  static const String providerDir = '${cryptoDir}provider/';
  static const String apiDir = '${cryptoDir}api/';
  static const String suiteDir = '${cryptoDir}suite/';
  static const String compositionRoot = '${cryptoDir}crypto_root.dart';

  /// The symbols of the legacy `crypto_utils.dart`.
  static const Set<String> legacySymbols = {
    'CryptoUtils',
    'Ed25519KeyPairBytes',
    'X25519KeyPairBytes',
    'GcmAuthenticationException',
  };

  /// The class that holds the registry rows and the id constants.
  static const String registryMirror = 'StandardSuites';

  /// `AlgId(` / `SuiteId(`: a constructor call or an object pattern, but
  /// not `AlgId.readFrom(` and not a mere type annotation.
  static final RegExp _idConstruction = RegExp(
    r'(?<![A-Za-z0-9_$])(AlgId|SuiteId)\s*\(',
  );

  /// The names of the classes, mixins, enums and extensions [source]
  /// declares.
  static Set<String> declaredTypeNames(String source) => {
    for (final match in RegExp(
      r'\b(?:class|mixin(?!\s+class\b)|enum|extension(?:\s+type)?)\s+'
      r'([A-Za-z_][A-Za-z0-9_]*)',
    ).allMatches(scanDartSource(source).code))
      if (match.group(1) != 'on') match.group(1)!,
  };

  /// Joins a relative URI to the directory of [fromPath] and normalises
  /// `.` and `..`.
  static String resolveRelative(String fromPath, String uri) {
    final parts = fromPath.split('/')..removeLast();
    for (final segment in uri.split('/')) {
      if (segment == '.' || segment.isEmpty) continue;
      if (segment == '..') {
        if (parts.isNotEmpty) parts.removeLast();
      } else {
        parts.add(segment);
      }
    }
    return parts.join('/');
  }

  /// What [uri], written in the file [fromPath], refers to: `dart:` for the
  /// SDK, `package:<name>` for another package, otherwise the repo-relative
  /// path of a file of this repo.
  static String target(String fromPath, String uri) {
    if (uri.startsWith('dart:')) return 'dart:';
    if (uri.startsWith('package:')) {
      final rest = uri.substring('package:'.length);
      final slash = rest.indexOf('/');
      final name = slash < 0 ? rest : rest.substring(0, slash);
      final path = slash < 0 ? '' : rest.substring(slash + 1);
      if (name == packageName) return '$packageLib$path';
      if (name == appPackageName) return '$appLib$path';
      return 'package:$name';
    }
    return resolveRelative(fromPath, uri);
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

        if (to.startsWith('package:')) {
          final name = to.substring('package:'.length);
          if (cryptoPackages.contains(name)) {
            if (!inProvider) {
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

        if (path.startsWith(apiDir) &&
            !(to == 'dart:' || to == 'package:meta' || to.startsWith(apiDir))) {
          findings.add(Finding(Violation.layering, 'api/: $where'));
        }
        if (path.startsWith(suiteDir) &&
            !(to == 'dart:' ||
                to.startsWith(apiDir) ||
                to.startsWith(suiteDir))) {
          findings.add(Finding(Violation.layering, 'suite/: $where'));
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
    final inSuite = path.startsWith(suiteDir);
    if (!inSuite && !isRoot && scanned.usesIdentifier(registryMirror)) {
      findings.add(Finding(Violation.registryAccess, registryMirror));
    }
    if (!inSuite && !isRoot && !inProvider && !path.startsWith(apiDir)) {
      final literal = _idConstruction.firstMatch(scanned.code);
      if (literal != null) {
        findings.add(
          Finding(Violation.registryAccess, '${literal.group(1)}(…) literal'),
        );
      }
    }
    for (final symbol in legacySymbols) {
      if (scanned.usesIdentifier(symbol)) {
        findings.add(Finding(Violation.legacySymbol, symbol));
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
