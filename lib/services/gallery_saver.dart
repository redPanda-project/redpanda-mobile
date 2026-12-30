import 'dart:typed_data';

import 'package:gal/gal.dart';

enum GallerySaveFailure { accessDenied, noSpace, failed }

class GallerySaveException implements Exception {
  const GallerySaveException(this.failure);

  final GallerySaveFailure failure;

  @override
  String toString() => 'GallerySaveException(${failure.name})';
}

/// Copies a picture into the device's gallery, asking for the right to add
/// pictures only.
class GallerySaver {
  GallerySaver({
    Future<bool> Function()? requestAccess,
    Future<void> Function(Uint8List bytes)? put,
  }) : _requestAccess = requestAccess ?? Gal.requestPermission,
       _put = put ?? _putImage;

  final Future<bool> Function() _requestAccess;
  final Future<void> Function(Uint8List bytes) _put;

  static Future<void> _putImage(Uint8List bytes) =>
      Gal.putImageBytes(bytes, name: 'redpanda');

  Future<void> save(Uint8List jpeg) async {
    try {
      if (!await _requestAccess()) {
        throw const GallerySaveException(GallerySaveFailure.accessDenied);
      }
      await _put(jpeg);
    } on GallerySaveException {
      rethrow;
    } on GalException catch (e) {
      throw GallerySaveException(switch (e.type) {
        GalExceptionType.permissionDenied => GallerySaveFailure.accessDenied,
        GalExceptionType.notEnoughSpace => GallerySaveFailure.noSpace,
        _ => GallerySaveFailure.failed,
      });
    } catch (_) {
      throw const GallerySaveException(GallerySaveFailure.failed);
    }
  }
}
