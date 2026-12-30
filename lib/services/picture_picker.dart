import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show PlatformException;
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

export 'package:image_picker/image_picker.dart' show ImageSource;

enum PicturePickFailure { accessDenied, failed }

class PicturePickException implements Exception {
  const PicturePickException(this.failure);

  final PicturePickFailure failure;

  @override
  String toString() => 'PicturePickException(${failure.name})';
}

/// Takes a picture with the camera or lets the user choose one.
///
/// On Android and iOS the plugin hands over a copy in the app's own cache or
/// temp directory, which is deleted once read. A file anywhere else is never
/// touched.
class PicturePicker {
  PicturePicker({
    ImagePicker? picker,
    bool? android,
    bool? handsOverCopies,
    Future<List<Directory>> Function()? ownDirectories,
  }) : _picker = picker ?? ImagePicker(),
       _android = android ?? Platform.isAndroid,
       // The desktop plugins return the user's own file.
       _handsOverCopies =
           handsOverCopies ?? (Platform.isAndroid || Platform.isIOS),
       _ownDirectories = ownDirectories ?? _appDirectories;

  /// The plugin scales down to this before it hands the picture over, which
  /// keeps very large photos out of memory.
  static const double maxSide = 2048;

  final ImagePicker _picker;
  final bool _android;
  final bool _handsOverCopies;
  final Future<List<Directory>> Function() _ownDirectories;

  static Future<List<Directory>> _appDirectories() async => [
    // Android: the cache directory, where the plugin writes.
    await getTemporaryDirectory(),
    // iOS: the plugin writes to NSTemporaryDirectory, not to Caches.
    if (Platform.isIOS) Directory.systemTemp,
  ];

  /// The picture's bytes, or null if the user cancelled.
  Future<Uint8List?> pick(ImageSource source) => _guard(() async {
    final file = await _picker.pickImage(
      source: source,
      maxWidth: maxSide,
      maxHeight: maxSide,
      requestFullMetadata: false,
    );
    return file == null ? null : _consume(file);
  });

  /// Android may end the app while the camera or the gallery is open. This
  /// returns the picture chosen then, once, or null if there is none.
  Future<Uint8List?> retrieveLost() async {
    if (!_android) return null;
    return _guard(() async {
      final response = await _picker.retrieveLostData();
      final error = response.exception;
      if (error != null) throw error;
      final file = response.file;
      return file == null ? null : _consume(file);
    });
  }

  Future<Uint8List?> _guard(Future<Uint8List?> Function() action) async {
    try {
      return await action();
    } on PlatformException catch (e) {
      // camera_access_denied, camera_access_restricted, photo_access_denied...
      throw PicturePickException(
        e.code.contains('access')
            ? PicturePickFailure.accessDenied
            : PicturePickFailure.failed,
      );
    } catch (_) {
      // Dropped: the message may contain a path.
      throw const PicturePickException(PicturePickFailure.failed);
    }
  }

  Future<Uint8List> _consume(XFile file) async {
    try {
      return await file.readAsBytes();
    } finally {
      await _deleteCopy(file.path);
    }
  }

  Future<void> _deleteCopy(String path) async {
    if (!_handsOverCopies) return;
    try {
      // Links are resolved first, so that only the real place counts.
      final file = await File(path).resolveSymbolicLinks();
      for (final directory in await _ownDirectories()) {
        final root = await directory.resolveSymbolicLinks();
        if (file.startsWith('$root${Platform.pathSeparator}')) {
          await File(file).delete();
          return;
        }
      }
    } on FileSystemException {
      // The system empties these directories on its own.
    }
  }
}
