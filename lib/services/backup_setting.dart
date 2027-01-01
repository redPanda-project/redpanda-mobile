import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Takes [path] out of the backup, or back into it.
typedef ExcludeFromBackup = void Function(String path, bool excluded);

/// Whether the chats are part of the iPhone backup; by default they are.
///
/// The database is `<Documents>/redpanda_db.sqlite` (the default of
/// drift_flutter). The marks have no effect off iOS.
class BackupSetting {
  BackupSetting({
    Future<SharedPreferences> Function()? preferences,
    Future<Directory> Function()? documents,
    Future<Directory> Function()? support,
    ExcludeFromBackup? exclude,
  }) : _preferences = preferences ?? SharedPreferences.getInstance,
       _documents = documents ?? getApplicationDocumentsDirectory,
       _support = support ?? getApplicationSupportDirectory,
       _exclude = exclude ?? excludeFromBackup;

  static const String key = 'backup.include_chats';

  final Future<SharedPreferences> Function() _preferences;
  final Future<Directory> Function() _documents;
  final Future<Directory> Function() _support;
  final ExcludeFromBackup _exclude;

  Future<bool> included() async => (await _preferences()).getBool(key) ?? true;

  /// Throws if the platform did not store it.
  Future<void> setIncluded(bool on) async {
    final prefs = await _preferences();
    var stored = false;
    try {
      stored = await prefs.setBool(key, on);
    } finally {
      // The cache has the new value already.
      if (!stored) await prefs.reload();
    }
    if (!stored) throw StateError('not stored');
    await apply();
  }

  /// Marks the database, what sqlite puts beside it and the pictures. Again
  /// at every start, as files are made anew. Never throws.
  Future<void> apply() async {
    try {
      // The folder too: the journal comes and goes with each write.
      final documents = (await _documents()).path;
      final database = '$documents/redpanda_db.sqlite';
      await mark([
        documents,
        database,
        '$database-journal',
        '$database-wal',
        '$database-shm',
        '${(await _support()).path}/pictures',
      ]);
    } catch (e) {
      debugPrint('BackupSetting: apply (${e.runtimeType})');
    }
  }

  /// Marks [paths] as the setting says. Never throws.
  Future<void> mark(List<String> paths) async {
    try {
      // Nothing waits between reading and marking: the latest choice wins.
      final excluded = !await included();
      for (final path in paths) {
        _exclude(path, excluded);
      }
    } catch (e) {
      debugPrint('BackupSetting: mark (${e.runtimeType})');
    }
  }
}

final backupSettingProvider = Provider<BackupSetting>((ref) => BackupSetting());

/// Sets `kCFURLIsExcludedFromBackupKey` on [path] through CoreFoundation; does
/// nothing off iOS and never throws.
void excludeFromBackup(String path, bool excluded) {
  if (!Platform.isIOS) return;
  try {
    final lib = DynamicLibrary.process();
    final malloc = lib
        .lookupFunction<
          Pointer<Uint8> Function(IntPtr),
          Pointer<Uint8> Function(int)
        >('malloc');
    final free = lib
        .lookupFunction<
          Void Function(Pointer<Uint8>),
          void Function(Pointer<Uint8>)
        >('free');
    final create = lib
        .lookupFunction<
          Pointer<Void> Function(Pointer<Void>, Pointer<Uint8>, IntPtr, Uint8),
          Pointer<Void> Function(Pointer<Void>, Pointer<Uint8>, int, int)
        >('CFURLCreateFromFileSystemRepresentation');
    final set = lib
        .lookupFunction<
          Uint8 Function(
            Pointer<Void>,
            Pointer<Void>,
            Pointer<Void>,
            Pointer<Void>,
          ),
          int Function(
            Pointer<Void>,
            Pointer<Void>,
            Pointer<Void>,
            Pointer<Void>,
          )
        >('CFURLSetResourcePropertyForKey');
    final release = lib
        .lookupFunction<
          Void Function(Pointer<Void>),
          void Function(Pointer<Void>)
        >('CFRelease');
    final key = lib
        .lookup<Pointer<Void>>('kCFURLIsExcludedFromBackupKey')
        .value;
    final value = lib
        .lookup<Pointer<Void>>(excluded ? 'kCFBooleanTrue' : 'kCFBooleanFalse')
        .value;

    final encoded = utf8.encode(path);
    final buffer = malloc(encoded.length);
    if (buffer == nullptr) return;
    try {
      buffer.asTypedList(encoded.length).setAll(0, encoded);
      final type = FileSystemEntity.typeSync(path);
      final isDirectory = type == FileSystemEntityType.directory ? 1 : 0;
      final url = create(nullptr, buffer, encoded.length, isDirectory);
      if (url == nullptr) return;
      // Marking what is not there fails, and that is expected.
      if (set(url, key, value, nullptr) == 0 &&
          type != FileSystemEntityType.notFound) {
        debugPrint('BackupSetting: not marked (excluded: $excluded)');
      }
      release(url);
    } finally {
      free(buffer);
    }
  } catch (e) {
    debugPrint('BackupSetting: exclusion (${e.runtimeType})');
  }
}
