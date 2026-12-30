import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:redpanda/services/picture_picker.dart';

class _FakePicker extends Fake implements ImagePicker {
  XFile? file;
  Object? error;
  LostDataResponse lost = LostDataResponse.empty();
  (ImageSource, double?, double?, bool)? asked;

  @override
  Future<XFile?> pickImage({
    required ImageSource source,
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    CameraDevice preferredCameraDevice = CameraDevice.rear,
    bool requestFullMetadata = true,
  }) async {
    asked = (source, maxWidth, maxHeight, requestFullMetadata);
    if (error != null) throw error!;
    return file;
  }

  @override
  Future<LostDataResponse> retrieveLostData() async => lost;
}

void main() {
  late Directory base, cache, outside;
  late _FakePicker plugin;

  setUp(() {
    base = Directory.systemTemp.createTempSync('picker');
    cache = Directory('${base.path}/cache')..createSync();
    outside = Directory('${base.path}/cache-not')..createSync();
    plugin = _FakePicker();
  });
  tearDown(() => base.deleteSync(recursive: true));

  PicturePicker picker({bool android = true, bool copies = true}) =>
      PicturePicker(
        picker: plugin,
        android: android,
        handsOverCopies: copies,
        ownDirectories: () async => [cache],
      );

  File write(String path) => File(path)
    ..createSync(recursive: true)
    ..writeAsBytesSync([1, 2, 3]);

  test('returns the bytes and deletes the copy in the own cache', () async {
    final copy = write('${cache.path}/uuid/photo.jpg');
    plugin.file = XFile(copy.path);

    final bytes = await picker().pick(ImageSource.camera);

    expect(bytes, Uint8List.fromList([1, 2, 3]));
    expect(copy.existsSync(), isFalse);
    expect(plugin.asked, (ImageSource.camera, 2048.0, 2048.0, false));
  });

  test('never deletes a file outside the own directories', () async {
    final original = write('${outside.path}/photo.jpg');
    final dotted = write('${base.path}/other.jpg');
    final linked = write('${outside.path}/linked.jpg');
    Link('${cache.path}/link.jpg').createSync(linked.path);

    for (final path in [
      original.path,
      '${cache.path}/../other.jpg',
      '${cache.path}/link.jpg',
    ]) {
      plugin.file = XFile(path);
      expect(await picker().pick(ImageSource.gallery), isNotNull);
    }

    expect(original.existsSync(), isTrue);
    expect(dotted.existsSync(), isTrue);
    expect(linked.existsSync(), isTrue);
  });

  test('deletes nothing where the plugin returns the original', () async {
    final original = write('${cache.path}/photo.jpg');
    plugin.file = XFile(original.path);

    await picker(copies: false).pick(ImageSource.gallery);

    expect(original.existsSync(), isTrue);
  });

  test('cancelled is null', () async {
    expect(await picker().pick(ImageSource.gallery), isNull);
  });

  test('a refused permission and other errors are typed', () async {
    Matcher fails(PicturePickFailure failure) => throwsA(
      isA<PicturePickException>().having((e) => e.failure, 'failure', failure),
    );

    plugin.error = PlatformException(code: 'camera_access_denied');
    await expectLater(
      picker().pick(ImageSource.camera),
      fails(PicturePickFailure.accessDenied),
    );
    plugin.error = PlatformException(code: 'no_available_camera');
    await expectLater(
      picker().pick(ImageSource.camera),
      fails(PicturePickFailure.failed),
    );
    plugin
      ..error = null
      ..file = XFile('${cache.path}/gone.jpg');
    await expectLater(
      picker().pick(ImageSource.gallery),
      fails(PicturePickFailure.failed),
    );
  });

  test('a picture chosen before Android ended the app', () async {
    expect(await picker().retrieveLost(), isNull);

    final copy = write('${cache.path}/lost.jpg');
    plugin.lost = LostDataResponse(file: XFile(copy.path));
    expect(await picker(android: false).retrieveLost(), isNull);
    expect(await picker().retrieveLost(), [1, 2, 3]);
    expect(copy.existsSync(), isFalse);

    plugin.lost = LostDataResponse(
      exception: PlatformException(code: 'camera_access_denied'),
    );
    await expectLater(
      picker().retrieveLost(),
      throwsA(isA<PicturePickException>()),
    );
  });
}
