import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/services/backup_setting.dart';
import 'package:redpanda/services/picture_files.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Like the plugin: the cache has the new value before the platform answers.
class _Refusing implements SharedPreferences {
  _Refusing({required this.throws});

  final bool throws;
  bool? _cached;

  @override
  bool? getBool(String key) => _cached;

  @override
  Future<bool> setBool(String key, bool value) async {
    _cached = value;
    if (throws) throw StateError('platform');
    return false;
  }

  @override
  Future<void> reload() async => _cached = null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory root;
  late List<(String, bool)> marks;

  setUp(() {
    root = Directory.systemTemp.createTempSync('backup');
    addTearDown(() => root.deleteSync(recursive: true));
    marks = [];
    SharedPreferences.setMockInitialValues({});
  });

  BackupSetting setting() => BackupSetting(
    documents: () async => Directory('${root.path}/docs'),
    support: () async => Directory('${root.path}/support'),
    exclude: (path, excluded) =>
        marks.add((path.substring(root.path.length + 1), excluded)),
  );

  List<(String, bool)> all(bool excluded) => [
    for (final path in [
      'docs',
      'docs/redpanda_db.sqlite',
      'docs/redpanda_db.sqlite-journal',
      'docs/redpanda_db.sqlite-wal',
      'docs/redpanda_db.sqlite-shm',
      'support/pictures',
    ])
      (path, excluded),
  ];

  test('by default the chats are in the backup', () async {
    expect(await setting().included(), isTrue);
    await setting().apply();
    expect(marks, all(false));
  });

  test('switched off everything is taken out, at once and at the next '
      'start', () async {
    await setting().setIncluded(false);
    expect(marks, all(true));

    marks.clear();
    await setting().apply();
    expect(marks, all(true));
  });

  test('switched on again everything is taken back', () async {
    await setting().setIncluded(false);
    marks.clear();
    await setting().setIncluded(true);
    expect(marks, all(false));
  });

  for (final throws in [false, true]) {
    test('a store which ${throws ? 'throws' : 'says no'} leaves the old '
        'choice and marks nothing', () async {
      final prefs = _Refusing(throws: throws);
      final refused = BackupSetting(
        preferences: () async => prefs,
        exclude: (path, excluded) => marks.add((path, excluded)),
      );
      await expectLater(refused.setIncluded(false), throwsA(anything));
      expect(await refused.included(), isTrue);
      expect(marks, isEmpty);
    });
  }

  for (final included in [true, false]) {
    test('a picture written with the switch ${included ? 'on' : 'off'} '
        'follows it', () async {
      SharedPreferences.setMockInitialValues({BackupSetting.key: included});
      final files = PictureFiles(
        keep: () async => [],
        support: () async => Directory('${root.path}/support'),
        backup: setting(),
      );
      await files.write('c/1-in.jpg', Uint8List(1));
      expect(marks, [('support/pictures', !included)]);
    });
  }
}
