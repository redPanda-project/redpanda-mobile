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
/// On Android and iOS the plugin works with copies in the app's own cache or
/// temp directory. They carry the metadata of the photo, so every call removes
/// all of them at its end, also those of an earlier call that was cancelled,
/// failed or was cut off with the app.
class PicturePicker {
  PicturePicker({
    ImagePicker? picker,
    bool? android,
    Future<Directory?> Function()? copies,
  }) : _picker = picker ?? ImagePicker(),
       _android = android ?? Platform.isAndroid,
       _copies = copies ?? _copiesDirectory;

  final ImagePicker _picker;
  final bool _android;
  final Future<Directory?> Function() _copies;

  /// Where the plugin puts its copies, or null on the desktop, where it hands
  /// over the user's own file.
  static Future<Directory?> _copiesDirectory() async {
    if (Platform.isAndroid) return getTemporaryDirectory();
    if (Platform.isIOS) return Directory.systemTemp;
    return null;
  }

  /// The names the plugin gives: a random id as a folder or in front of
  /// ".jpg" on Android, "image_picker_..." on iOS, and "scaled_" in front of
  /// the name of the original for the smaller copy.
  static final RegExp _copyName = RegExp(
    r'^([0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}(-?\d+\.jpg)?$|image_picker_|scaled_)',
  );

  /// The longer side the plugin shrinks to, so that a huge photo is not held
  /// in full while it is prepared.
  static const double _maxSide = 2048;

  /// The picture's bytes, or null if the user cancelled.
  Future<Uint8List?> pick(ImageSource source) => _guard(() async {
    final file = await _picker.pickImage(
      source: source,
      maxWidth: _maxSide,
      maxHeight: _maxSide,
      requestFullMetadata: false,
    );
    return file?.readAsBytes();
  });

  /// Android may end the app while the camera or the gallery is open. This
  /// returns the picture chosen then, once, or null if there is none.
  Future<Uint8List?> retrieveLost() async {
    if (!_android) return null;
    // An empty answer removes nothing: the plugin may still be writing.
    var answered = false;
    return _guard(() async {
      final response = await _picker.retrieveLostData();
      final error = response.exception;
      answered = error != null || response.file != null;
      if (error != null) throw error;
      return response.file?.readAsBytes();
    }, clean: () => answered);
  }

  Future<Uint8List?> _guard(
    Future<Uint8List?> Function() action, {
    bool Function()? clean,
  }) async {
    var ended = true;
    try {
      return await action();
    } on PlatformException catch (e) {
      // Another call is still open and needs its copy.
      ended = e.code != 'already_active';
      // camera_access_denied, camera_access_restricted, photo_access_denied...
      throw PicturePickException(
        e.code.contains('access')
            ? PicturePickFailure.accessDenied
            : PicturePickFailure.failed,
      );
    } catch (_) {
      // Dropped: the message may contain a path.
      throw const PicturePickException(PicturePickFailure.failed);
    } finally {
      if (ended && (clean?.call() ?? true)) await _removeCopies();
    }
  }

  Future<void> _removeCopies() async {
    try {
      final directory = await _copies();
      if (directory == null) return;
      await for (final entry in directory.list(followLinks: false)) {
        final name = entry.path.split(Platform.pathSeparator).last;
        if (!_copyName.hasMatch(name)) continue;
        try {
          await entry.delete(recursive: true);
        } on FileSystemException {
          // The next call tries again.
        }
      }
    } catch (_) {
      // Must not hide the picture or the error of the call itself.
    }
  }
}
