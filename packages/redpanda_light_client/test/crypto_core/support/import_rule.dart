/// The crypto import rule (MS-CA spec §8.1, acceptance criterion 2) as pure
/// functions over source text, so that `crypto_import_rule_test.dart` can
/// test the scanner itself on in-memory snippets.
///
/// Directive URIs are compared after normalisation: adjacent string
/// literals are joined, percent-encoding is decoded and `.`/`..`/empty
/// segments are resolved, in relative and in `package:` URIs alike. A URI
/// the rule cannot resolve that way (a backslash escape, a malformed
/// percent-escape, a scheme other than `dart:`/`package:`, an absolute path)
/// is a violation by itself ([Violation.opaqueUri]).
///
/// Limits (accepted, documented):
///  * Symbols are matched by name, not by resolution: anything that merely
///    shares its name with a public top-level declaration of `provider/`
///    counts as a use of it. That errs on the loud side.
///  * A library is reached through its directives, and its public
///    declarations through their names. Members reached without naming a
///    provider declaration (an instance handed out behind a port type by the
///    composition root) are the intended access path and are not findings.
///  * Two directives on one line are not both found; `dart format`, which CI
///    enforces, puts each on its own line.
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

  /// The condition of a conditional import: `if (dart.library.io == "x")`.
  static final RegExp _condition = RegExp(r'\([^()]*\)');

  /// One URI: a string literal, or several adjacent ones (which Dart joins).
  static final RegExp _adjacentLiterals = RegExp(r'"#\d+"(?:\s*"#\d+")*');

  /// The directives of the file. `part of` is not one of them. Adjacent
  /// string literals are joined into one URI; the string a conditional
  /// import compares with is not a URI.
  List<Directive> get directives => [
    for (final match in _directive.allMatches(code))
      Directive(match.group(1)!, [
        for (final uri in _adjacentLiterals.allMatches(
          match.group(2)!.replaceAll(_condition, ' '),
        ))
          [
            for (final part in _placeholder.allMatches(uri.group(0)!))
              strings[int.parse(part.group(1)!)],
          ].join(),
      ], '\n'.allMatches(code.substring(0, match.start)).length + 1),
  ];

  /// How often [identifier] occurs as a whole word in code (not in a
  /// comment or string literal).
  int countIdentifier(String identifier) => RegExp(
    '(?<![A-Za-z0-9_\$])${RegExp.escape(identifier)}(?![A-Za-z0-9_\$])',
  ).allMatches(code).length;

  /// Whether [identifier] occurs as a whole word in code.
  bool usesIdentifier(String identifier) => countIdentifier(identifier) > 0;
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

/// The kinds of violation the rule knows.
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

  /// The name of a public top-level declaration of `provider/` (class,
  /// mixin, enum, extension, typedef, function, variable, getter, setter)
  /// is used outside `provider/` and the composition root.
  providerSymbol,

  /// A directive URI the rule cannot resolve to a library: see the library
  /// doc. Reported everywhere, also inside `provider/`.
  opaqueUri,

  /// `CryptoUtils` or one of its companion types is used.
  legacySymbol,

  /// `api/` imports something other than `dart:`, `package:meta` and
  /// `api/`; `suite/` something other than `dart:`, `api/` and `suite/`; or
  /// `provider/` something other than `dart:`, packages, `api/` and
  /// `provider/`.
  layering,

  /// `StandardSuites` is used outside `suite/` and the composition root, or
  /// an id is made from a literal outside `api/`, `suite/`, `provider/` and
  /// the root: `AlgId(…)`/`SuiteId(…)`, the tear-offs `AlgId.new`/
  /// `SuiteId.new`, or `readFrom(` with a list literal (MS-CA spec §8.2:
  /// protocol code gets ids from codecs and suites from the registry).
  ///
  /// This is a text check for the obvious forms, not a proof. It does not
  /// see an id decoded from bytes that are constant elsewhere
  /// (`SuiteId.readFrom(someConstList)`), nor a branch on an id's printed or
  /// encoded form (`id.toString() == '0x0181'`, `id.toBytes()[1] == 1`).
  /// Those need review.
  registryAccess,
}

/// One finding: what, and where.
final class Finding {
  final Violation violation;
  final String detail;

  /// What the ratchet pins for a grandfathered kind: `package:<name>` for
  /// [Violation.cryptoPackage], the symbol for [Violation.legacySymbol].
  /// Null for the kinds that are never grandfathered.
  final String? pin;

  /// How many uses this finding stands for (occurrences of a legacy
  /// symbol; 1 for a directive).
  final int count;

  const Finding(this.violation, this.detail, {this.pin, this.count = 1});

  @override
  String toString() => '${violation.name}: $detail';
}

/// The pinned uses of [findings]: pin → number of uses.
Map<String, int> pinnedUses(Iterable<Finding> findings) {
  final uses = <String, int>{};
  for (final finding in findings) {
    final pin = finding.pin;
    if (pin != null) uses[pin] = (uses[pin] ?? 0) + finding.count;
  }
  return uses;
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

  /// What [target] returns for a URI the rule cannot resolve.
  static const String opaque = 'opaque:';

  /// `AlgId(` / `SuiteId(`: a constructor call or an object pattern, but
  /// not `AlgId.readFrom(bytes)` and not a mere type annotation.
  static final RegExp _idConstruction = RegExp(
    r'(?<![A-Za-z0-9_$])(AlgId|SuiteId)\s*\(',
  );

  /// `AlgId.new` / `SuiteId.new`: the constructor as a tear-off or call.
  static final RegExp _idTearOff = RegExp(
    r'(?<![A-Za-z0-9_$])(AlgId|SuiteId)\s*\.\s*new(?![A-Za-z0-9_$])',
  );

  /// `AlgId.readFrom([…` / `SuiteId.readFrom(const <int>[…`: decoding a
  /// list literal is a literal id.
  static final RegExp _idFromLiteralBytes = RegExp(
    r'(?<![A-Za-z0-9_$])(AlgId|SuiteId)\s*\.\s*readFrom\s*\(\s*'
    r'(?:const\s*)?(?:<[^<>]*>\s*)?\[',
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
  static List<String> _topLevelChunks(String code) {
    final chunks = <String>[];
    final flat = StringBuffer();
    var depth = 0;
    void end() {
      final chunk = flat.toString().trim();
      if (chunk.isNotEmpty) chunks.add(chunk);
      flat.clear();
    }

    for (var i = 0; i < code.length; i++) {
      final c = code[i];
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

        if (to.startsWith('package:')) {
          final name = to.substring('package:'.length);
          if (cryptoPackages.contains(name)) {
            if (!inProvider) {
              findings.add(Finding(Violation.cryptoPackage, where, pin: to));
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
      final tearOff = _idTearOff.firstMatch(scanned.code);
      if (tearOff != null) {
        findings.add(
          Finding(Violation.registryAccess, '${tearOff.group(1)}.new'),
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
    }
    for (final symbol in legacySymbols) {
      final count = scanned.countIdentifier(symbol);
      if (count > 0) {
        findings.add(
          Finding(
            Violation.legacySymbol,
            '$symbol (${count}x)',
            pin: symbol,
            count: count,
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
