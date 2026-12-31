import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:hex/hex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

/// The files of the pictures:
/// `<Application Support>/pictures/<hashed chat>/<id>-<in|out>.jpg`.
class PictureFiles {
  /// [keep] names the files which have a row; see [name]. All others go before
  /// the first write.
  PictureFiles({
    required Future<List<String>> Function() keep,
    Future<Directory> Function()? support,
  }) : _keep = keep, // ignore: prefer_initializing_formals
       _support = support ?? getApplicationSupportDirectory;

  final Future<List<String>> Function() _keep;
  final Future<Directory> Function() _support;
  Future<void>? _cleaned;

  /// The name of a picture's file, relative to [directory].
  static String name(String chat, String id, {required bool outgoing}) {
    final hash = HEX.encode(crypto.digest.hash(utf8.encode(chat)));
    return '${hash.substring(0, 32)}/$id-${outgoing ? 'out' : 'in'}.jpg';
  }

  Future<Directory> directory() async =>
      Directory('${(await _support()).path}/pictures');

  Future<File> file(String name) async =>
      File('${(await directory()).path}/$name');

  /// Deletes what has no row, once per run.
  Future<void> cleanUp() => _cleaned ??= () async {
    try {
      final root = await directory();
      if (!await root.exists()) return;
      final keep = {for (final n in await _keep()) '${root.path}/$n'};
      await for (final entry in root.list(recursive: true)) {
        if (entry is File && !keep.contains(entry.path)) await entry.delete();
      }
    } catch (e) {
      debugPrint('PictureFiles: clean-up (${e.runtimeType})');
    }
  }();

  /// Writes beside the file and renames. Throws if the storage does not take
  /// it, leaving nothing.
  Future<void> write(String name, Uint8List bytes) async {
    await cleanUp();
    final target = await file(name);
    final root = await directory();
    await target.parent.create(recursive: true);
    excludeFromBackup(root.path);
    final part = File('${target.path}.tmp');
    try {
      await part.writeAsBytes(bytes, flush: true);
      await part.rename(target.path);
    } catch (_) {
      await _delete(part);
      rethrow;
    }
  }

  Future<void> delete(Iterable<String> names) async {
    for (final n in names) {
      final target = await file(n);
      await _delete(target);
      await _delete(File('${target.path}.tmp'));
      // Only an empty one goes.
      try {
        await target.parent.delete();
      } on FileSystemException {
        // other pictures of the chat
      }
    }
  }

  static Future<void> _delete(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException catch (e) {
      debugPrint('PictureFiles: delete (${e.runtimeType})');
    }
  }
}

/// iOS would back the pictures up. Sets `kCFURLIsExcludedFromBackupKey` on
/// [path] through CoreFoundation; does nothing elsewhere and never throws.
void excludeFromBackup(String path) {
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
    final yes = lib.lookup<Pointer<Void>>('kCFBooleanTrue').value;

    final encoded = utf8.encode(path);
    final buffer = malloc(encoded.length);
    if (buffer == nullptr) return;
    try {
      buffer.asTypedList(encoded.length).setAll(0, encoded);
      final url = create(nullptr, buffer, encoded.length, 1);
      if (url == nullptr) return;
      set(url, key, yes, nullptr);
      release(url);
    } finally {
      free(buffer);
    }
  } catch (e) {
    debugPrint('PictureFiles: backup exclusion (${e.runtimeType})');
  }
}
