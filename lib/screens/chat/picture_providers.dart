import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:redpanda/repositories/chat_picture_repository.dart';
import 'package:redpanda/services/gallery_saver.dart';
import 'package:redpanda/services/picture_picker.dart';
import 'package:redpanda/services/picture_preparation.dart';
import 'package:redpanda/services/picture_service.dart';
import 'package:redpanda/shared/providers.dart';

final picturePickerProvider = Provider<PicturePicker>((_) => PicturePicker());

final picturePreparerProvider = Provider<Future<Uint8List> Function(Uint8List)>(
  (_) => preparePicture,
);

final gallerySaverProvider = Provider<GallerySaver>((_) => GallerySaver());

/// Reads the file of a picture by its name; null if it is not there.
final pictureReaderProvider = Provider<Future<Uint8List?> Function(String)>((
  ref,
) {
  return (name) async {
    final file = await ref.read(pictureServiceProvider).files.file(name);
    return await file.exists() ? await file.readAsBytes() : null;
  };
});

final pictureBytesProvider = FutureProvider.autoDispose
    .family<Uint8List?, String>(
      (ref, name) => ref.watch(pictureReaderProvider)(name),
    );

final chatPicturesProvider = StreamProvider.autoDispose
    .family<ChatPictures, String>(
      (ref, chat) => ChatPictureRepository(ref.watch(dbProvider)).watch(chat),
    );
