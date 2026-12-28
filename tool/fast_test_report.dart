// Turns the json reporter files of one tool/t run into a few lines (T252).
// Arguments: repo root, mode (names|changed), elapsed milliseconds.
// .t/runs has one line per runner: json file, exit code, test files (tabs).
import 'dart:convert';
import 'dart:io';

late final String root;

void main(List<String> args) {
  root = args[0];
  var passed = 0, failed = 0, skipped = 0;
  var bad = false;
  final runs = File('$root/.t/runs');
  for (final line in runs.existsSync() ? runs.readAsLinesSync() : <String>[]) {
    final [json, exit, ...files] = line.trimRight().split('\t');
    // A file of the package is reported relative to the package directory.
    final base = files.first.startsWith('packages/')
        ? '${files.first.split('/').take(2).join('/')}/'
        : '';
    final suites = <int, String>{};
    final tests = <int, Map<String, dynamic>>{};
    final errors = <int, Map<String, dynamic>>{};
    final prints = <int, StringBuffer>{};
    final counted = <String>{};
    final failures = <int>{};
    var done = false;
    final out = File(json);
    for (final raw in out.existsSync() ? out.readAsLinesSync() : <String>[]) {
      final Map<String, dynamic> e;
      try {
        e = jsonDecode(raw) as Map<String, dynamic>;
      } on FormatException {
        continue; // cut off by a killed runner; "done" is then missing
      }
      switch (e['type']) {
        case 'suite':
          final path = e['suite']['path'] as String;
          suites[e['suite']['id']] = path.startsWith('/')
              ? path.replaceFirst('$root/', '')
              : '$base$path';
        case 'testStart':
          tests[e['test']['id']] = e['test'];
        case 'print':
          (prints[e['testID']] ??= StringBuffer()).writeln(e['message']);
        case 'error':
          errors.putIfAbsent(e['testID'], () => e);
          failures.add(e['testID']);
        case 'testDone':
          final id = e['testID'] as int;
          if (e['result'] != 'success') failures.add(id);
          if (e['hidden'] == true) break;
          counted.add(suites[tests[id]!['suiteID']]!);
          if (e['skipped'] == true) {
            skipped++;
          } else if (!failures.contains(id)) {
            passed++;
          }
        case 'done':
          done = true;
      }
    }
    for (final id in failures) {
      failed++;
      final test = tests[id]!;
      final file = suites[test['suiteID']]!;
      counted.add(file);
      stdout.writeln(describe(file, test, errors[id], '${prints[id] ?? ''}'));
    }
    // Without "done" the runner died; that is reported below.
    if (done && args[1] == 'names') {
      for (final file in files.where((f) => !counted.contains(f))) {
        bad = true;
        stdout.writeln(
          '0 tests in $file (e2e/lab tags are excluded; check the #part)',
        );
      }
    }
    // 79: no test ran, reported above as "0 tests".
    if (!done || (exit != '0' && exit != '79' && failures.isEmpty)) {
      bad = true;
      stdout.writeln(
        'FAIL runner ${done ? 'exited' : 'ended without "done", exit'} $exit: '
        '${files.join(' ')}',
      );
    }
  }
  final total = passed + failed + skipped;
  final ok = !bad && failed == 0 && total > 0;
  stdout.writeln(
    '${ok ? 'OK' : 'FAILED'} $total tests, $failed failed, $skipped skipped, '
    '${(int.parse(args[2]) / 1000).toStringAsFixed(1)}s (log .t/test.log)',
  );
  exitCode = ok ? 0 : 1;
}

String describe(
  String file,
  Map<String, dynamic> test,
  Map<String, dynamic>? error,
  String printed,
) {
  var reason = '${error?['error'] ?? 'no error reported'}';
  var trace = '${error?['stackTrace'] ?? ''}';
  // testWidgets prints the exception and reports only a pointer to it.
  final thrown = RegExp(r'was thrown[^\n]*:\n').firstMatch(printed);
  if (reason.startsWith('Test failed. See exception logs') && thrown != null) {
    reason = printed.substring(thrown.end);
    trace = reason;
  }
  final lines = reason
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .toList();
  final compiler = lines.where((l) => l.contains('Error: ')).take(3);
  var first = lines.isEmpty ? '' : lines.first;
  if ('${test['name']}'.startsWith('loading ') && compiler.isNotEmpty) {
    first = compiler.join(' | ');
  } else if (first.startsWith('Expected:') && lines.length > 1) {
    first = '$first ${lines[1]}';
  }
  first = first.replaceAll('$root/', '');
  if (first.length > 200) first = '${first.substring(0, 200)}...';
  // The frame in the test file, else the line where the test is declared.
  final base = RegExp.escape(file.split('/').last);
  final frame = RegExp('$base[ :](\\d+)').firstMatch(trace);
  final line = frame?.group(1) ?? test['root_line'] ?? test['line'];
  final name = '${test['name']}';
  final label = name.startsWith('loading ') ? 'load' : name;
  return 'FAIL $file${line == null ? '' : ':$line'} $label: $first';
}
