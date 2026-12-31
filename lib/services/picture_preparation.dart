import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:image/image.dart' as img;

/// Upper limit for the JPEG a chat picture is sent as.
const int maxPictureBytes = 50 * 1024;

/// Only JPEG is scaled while it is decoded. Everything else is held in full
/// first, so a small file with a huge size could take all the memory.
const int _maxPixelsInFull = 50 * 1000 * 1000;

/// A JPEG beyond this is not decoded at all: a progressive one is held in full.
const int _maxJpegPixels = 200 * 1000 * 1000;

const List<int> _sides = [1280, 960, 720, 480, 360, 240];
const List<int> _qualities = [80, 70, 60, 50, 40];

/// The picture is in no format this device can read, or cannot be processed.
class PictureUnreadableException implements Exception {
  const PictureUnreadableException({this.tooLarge = false});

  /// It has more pixels than are decoded.
  final bool tooLarge;

  @override
  String toString() => 'PictureUnreadableException';
}

/// Turns [original] into a new JPEG of at most [maxPictureBytes].
///
/// Only the decoded pixels go into the result, so no metadata of the original
/// (place, time, device) can come along. The orientation of the photo is
/// applied to the pixels and transparency becomes white.
///
/// Uses `dart:ui`, so it runs on the root isolate only; scaling and encoding
/// run in an isolate of their own.
Future<Uint8List> preparePicture(Uint8List original) async {
  try {
    final (pixels, width, height) = await _decode(original);
    return await _encodeInIsolate(pixels, width, height);
  } on PictureUnreadableException {
    rethrow;
  } catch (_) {
    // The cause is dropped on purpose: it may quote content.
    throw const PictureUnreadableException();
  }
}

/// The premultiplied RGBA pixels, upright, no side above the largest of
/// [_sides].
Future<(Uint8List, int, int)> _decode(Uint8List original) async {
  final isJpeg =
      original.length > 2 && original[0] == 0xff && original[1] == 0xd8;
  final buffer = await ui.ImmutableBuffer.fromUint8List(original);
  // Takes over the buffer and disposes it.
  final codec = await ui.instantiateImageCodecWithSize(
    buffer,
    getTargetSize: (width, height) {
      if (width * height > (isJpeg ? _maxJpegPixels : _maxPixelsInFull)) {
        throw const PictureUnreadableException(tooLarge: true);
      }
      final longer = max(width, height);
      if (longer <= _sides.first) return const ui.TargetImageSize();
      final scale = _sides.first / longer;
      return ui.TargetImageSize(
        width: max(1, (width * scale).round()),
        height: max(1, (height * scale).round()),
      );
    },
  );
  try {
    final image = (await codec.getNextFrame()).image;
    try {
      final data = await image.toByteData();
      return (data!.buffer.asUint8List(), image.width, image.height);
    } finally {
      image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

// A function of its own, so that the closure sent to the isolate captures
// nothing but the plain arguments.
Future<Uint8List> _encodeInIsolate(Uint8List pixels, int width, int height) =>
    Isolate.run(() => _encode(pixels, width, height));

Uint8List _encode(Uint8List rgba, int width, int height) {
  final rgb = Uint8List(width * height * 3);
  for (var from = 0, to = 0; to < rgb.length; from += 4, to += 3) {
    // Premultiplied pixels over white.
    final white = 255 - rgba[from + 3];
    rgb[to] = min(255, rgba[from] + white);
    rgb[to + 1] = min(255, rgba[from + 1] + white);
    rgb[to + 2] = min(255, rgba[from + 2] + white);
  }
  final full = img.Image.fromBytes(
    width: width,
    height: height,
    bytes: rgb.buffer,
    numChannels: 3,
  );

  for (final side in _sides) {
    final scale = min(1.0, side / max(width, height));
    final scaled = scale == 1.0
        ? full
        : img.copyResize(
            full,
            width: max(1, (width * scale).round()),
            height: max(1, (height * scale).round()),
            interpolation: img.Interpolation.average,
          );
    for (final quality in _qualities) {
      final jpeg = img.encodeJpg(scaled, quality: quality);
      if (jpeg.length <= maxPictureBytes) return jpeg;
    }
  }
  throw StateError('picture does not fit');
}
