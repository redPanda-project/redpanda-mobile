// What both duo tests need to send a picture without a gallery.

import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:redpanda/repositories/picture_repository.dart';
import 'package:redpanda/screens/chat/picture_providers.dart';
import 'package:redpanda/services/picture_files.dart';
import 'package:redpanda/services/picture_picker.dart';
import 'package:redpanda/services/picture_service.dart';
import 'package:redpanda/shared/providers.dart';

const pictureCaption = 'Hills';

/// Hands out a drawing instead of opening the gallery.
class DrawnPicker extends PicturePicker {
  @override
  Future<Uint8List?> pick(ImageSource source) async {
    final picture = img.Image(width: 640, height: 480);
    img.fill(picture, color: img.ColorRgb8(178, 208, 226));
    img.fillCircle(
      picture,
      x: 160,
      y: 480,
      radius: 260,
      color: img.ColorRgb8(128, 164, 128),
    );
    return img.encodeJpg(picture);
  }
}

final drawnPicker = picturePickerProvider.overrideWithValue(DrawnPicker());

/// The bytes of the only picture of this direction, once it is complete.
Future<Uint8List?> completePicture(
  ProviderContainer container, {
  required bool outgoing,
}) async {
  final db = container.read(dbProvider);
  final rows = await (db.select(
    db.pictures,
  )..where((t) => t.outgoing.equals(outgoing))).get();
  final complete = outgoing ? SendState.complete : PictureState.complete;
  if (rows.length != 1 || rows.single.state != complete) return null;
  final row = rows.single;
  final file = await container
      .read(pictureServiceProvider)
      .files
      .file(PictureFiles.name(row.conversationId, row.id, outgoing: outgoing));
  return file.readAsBytes();
}
