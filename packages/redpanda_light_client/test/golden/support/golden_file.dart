/// Fixture access for the golden tests (T189 / MS-CA phase 1).
///
/// A [GoldenFile] is one JSON file under `test/golden/fixtures/`. In a normal
/// run it is read-only: [GoldenFile.pin] compares a value the code produced
/// with the stored one, [GoldenFile.frozen] hands out stored bytes the code
/// has to open.
///
/// The files were written once, on `main` = `4f7f329` (before the crypto
/// refactoring), by running the tests with `RP_GOLDEN_RECORD=1`. In that mode
/// `pin` stores instead of comparing and `frozen` runs its producer and stores
/// the result. **Never record again to turn a red golden test green** — a red
/// golden test means the bytes changed, which is exactly what these tests
/// exist to catch (see `test/golden/README.md`).
///
/// A run in record mode never passes: after writing its file every
/// [GoldenFile] fails the run ([GoldenFile.saveIfRecording]), so a stray
/// `RP_GOLDEN_RECORD=1` in a shell or in CI cannot turn the comparisons off
/// unnoticed.
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

/// The file [fileName] under `test/golden/fixtures/`, found from the package
/// root and from the repository root as working directory (`flutter test`
/// runs with either). The file itself need not exist yet (record mode); the
/// fixtures directory must.
File goldenFixture(String fileName) {
  for (final root in const ['.', 'packages/redpanda_light_client']) {
    final directory = Directory('$root/test/golden/fixtures');
    if (directory.existsSync()) return File('${directory.path}/$fileName');
  }
  throw StateError(
    'test/golden/fixtures not found from ${Directory.current.path} — run '
    'the tests with the package root or the repository root as working '
    'directory',
  );
}

class GoldenFile {
  GoldenFile(this.name) : _file = goldenFixture('$name.json') {
    if (_file.existsSync()) {
      _data = jsonDecode(_file.readAsStringSync()) as Map<String, dynamic>;
    } else if (!recording) {
      throw StateError('golden fixture ${_file.path} not found');
    }
  }

  /// Record mode — see the library comment. Off in every normal run.
  static final bool recording = Platform.environment['RP_GOLDEN_RECORD'] == '1';

  final String name;
  final File _file;
  Map<String, dynamic> _data = <String, dynamic>{};

  /// Pins a value without internal randomness: [actual] (a JSON value — hex
  /// string, number, list or map) must equal the stored value for [key].
  void pin(String key, Object? actual) {
    if (recording) {
      _data[key] = actual;
      return;
    }
    expect(
      _data.containsKey(key),
      isTrue,
      reason: 'golden fixture $name.json has no entry "$key"',
    );
    expect(actual, equals(_data[key]), reason: 'golden value "$key" changed');
  }

  /// Bytes (or any JSON value) produced once on `main` and stored. In a
  /// normal run [produce] is not called.
  Future<T> frozen<T>(String key, Future<T> Function() produce) async {
    if (recording) {
      final value = await produce();
      _data[key] = value;
      // Round-trip through JSON so record mode sees the same types as a
      // normal run.
      return jsonDecode(jsonEncode(value)) as T;
    }
    expect(
      _data.containsKey(key),
      isTrue,
      reason: 'golden fixture $name.json has no entry "$key"',
    );
    return _data[key] as T;
  }

  /// Writes the file in record mode and then fails the run; call from
  /// `tearDownAll`. Does nothing in a normal run.
  void saveIfRecording() {
    if (!recording) return;
    _file.writeAsStringSync(
      '${const JsonEncoder.withIndent(' ').convert(_data)}\n',
    );
    fail(
      'RP_GOLDEN_RECORD=1: ${_file.path} was written and nothing in this '
      'file was compared with it. A run in record mode never passes — run '
      'again without the variable (see test/golden/README.md).',
    );
  }
}
