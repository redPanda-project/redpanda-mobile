import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:hex/hex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:redpanda/services/backup_setting.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

/// The files of the pictures:
/// `<Application Support>/pictures/<hashed chat>/<id>-<in|out>.jpg`.
class PictureFiles {
  /// [keep] names the files which have a row; see [name]. All others go before
  /// the first write.
  PictureFiles({
    required Future<List<String>> Function() keep,
    Future<Directory> Function()? support,
    BackupSetting? backup,
  }) : _keep = keep, // ignore: prefer_initializing_formals
       _support = support ?? getApplicationSupportDirectory,
       _backup = backup ?? BackupSetting();

  final Future<List<String>> Function() _keep;
  final Future<Directory> Function() _support;
  final BackupSetting _backup;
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
    await _backup.mark([root.path]);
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
