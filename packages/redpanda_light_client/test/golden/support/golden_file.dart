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
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

class GoldenFile {
  GoldenFile(this.name) : _file = File('test/golden/fixtures/$name.json') {
    if (_file.existsSync()) {
      _data = jsonDecode(_file.readAsStringSync()) as Map<String, dynamic>;
    } else if (!recording) {
      throw StateError(
        'golden fixture ${_file.path} not found — run the tests with the '
        'package root as working directory',
      );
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

  /// Writes the file in record mode; call from `tearDownAll`.
  void saveIfRecording() {
    if (!recording) return;
    _file.parent.createSync(recursive: true);
    _file.writeAsStringSync(
      '${const JsonEncoder.withIndent(' ').convert(_data)}\n',
    );
  }
}
