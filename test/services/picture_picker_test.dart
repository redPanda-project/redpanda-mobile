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
  late Directory base, cache;
  late _FakePicker plugin;

  setUp(() {
    base = Directory.systemTemp.createTempSync('picker');
    cache = Directory('${base.path}/cache')..createSync();
    plugin = _FakePicker();
  });
  tearDown(() => base.deleteSync(recursive: true));

  const id = '0b5f3f0e-7c1d-4a52-9d0e-2f6a1c9b8e77';

  PicturePicker picker({bool android = true, bool copies = true}) =>
      PicturePicker(
        picker: plugin,
        android: android,
        copies: () async => copies ? cache : null,
      );

  File write(String path) => File(path)
    ..createSync(recursive: true)
    ..writeAsBytesSync([1, 2, 3]);

  test('returns the bytes and deletes the copy in the own cache', () async {
    final copy = write('${cache.path}/$id/photo.jpg');
    plugin.file = XFile(copy.path);

    final bytes = await picker().pick(ImageSource.camera);

    expect(bytes, Uint8List.fromList([1, 2, 3]));
    expect(copy.existsSync(), isFalse);
    expect(plugin.asked, (ImageSource.camera, 2048.0, 2048.0, false));
  });

  test('removes what earlier calls left, and nothing else', () async {
    final others = [
      write('${base.path}/$id/photo.jpg'),
      write('${cache.path}/photo.jpg'),
      write('${cache.path}/other/$id/photo.jpg'),
      write('${cache.path}/$id-notes.txt'),
    ];
    final target = write('${base.path}/linked/photo.jpg');

    for (final (ends, throws) in [
      (() => plugin.file = null, false),
      (() => plugin.error = PlatformException(code: 'no_camera'), true),
    ]) {
      final left = [
        write('${cache.path}/$id/IMG_1.jpg'),
        write('${cache.path}/${id}8123456789.jpg'),
        write('${cache.path}/image_picker_4711.jpg'),
      ];
      Link(
        '${cache.path}/${id.replaceFirst('0', '1')}',
      ).createSync(target.parent.path);
      ends();
      final call = picker().pick(ImageSource.gallery);
      await (throws
          ? expectLater(call, throwsA(isA<PicturePickException>()))
          : call);

      for (final file in left) {
        expect(file.existsSync(), isFalse, reason: file.path);
      }
    }

    for (final file in [...others, target]) {
      expect(file.existsSync(), isTrue, reason: file.path);
    }
  });

  test('leaves the copy of a call that is still open', () async {
    final copy = write('${cache.path}/${id}1.jpg');
    plugin.error = PlatformException(code: 'already_active');

    await expectLater(
      picker().pick(ImageSource.camera),
      throwsA(isA<PicturePickException>()),
    );

    expect(copy.existsSync(), isTrue);
  });

  test('deletes nothing where the plugin returns the original', () async {
    final original = write('${cache.path}/$id/photo.jpg');
    plugin.file = XFile(original.path);

    expect(await picker(copies: false).pick(ImageSource.gallery), isNotNull);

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

    final copy = write('${cache.path}/$id/lost.jpg');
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

  test('removes the smaller copy the plugin makes', () async {
    final smaller = write('${cache.path}/scaled_IMG_7.jpg');

    await picker().pick(ImageSource.gallery);

    expect(smaller.existsSync(), isFalse);
  });

  test('an empty answer about a lost picture removes nothing', () async {
    final copy = write('${cache.path}/scaled_IMG_7.jpg');
    plugin.lost = LostDataResponse.empty();

    expect(await picker().retrieveLost(), isNull);

    expect(copy.existsSync(), isTrue);
  });
}
