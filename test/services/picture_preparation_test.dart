import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:redpanda/services/picture_preparation.dart';

const _red = (255, 0, 0);
const _green = (0, 255, 0);
const _blue = (0, 0, 255);
const _black = (0, 0, 0);

/// Four coloured quarters: red, green / blue, black.
img.Image _quarters(int width, int height) {
  final image = img.Image(width: width, height: height);
  for (final pixel in image) {
    final right = pixel.x >= width / 2, bottom = pixel.y >= height / 2;
    final (r, g, b) = bottom
        ? (right ? _black : _blue)
        : (right ? _green : _red);
    pixel.setRgb(r, g, b);
  }
  return image;
}

const _secrets = [
  'MadeUpMaker',
  'MadeUpModel',
  '2031:05:06 07:08:09',
  'MadeUpOwner',
];

Uint8List _half(Uint8List bytes) => bytes.sublist(0, bytes.length ~/ 2);

/// A JPEG with made-up device, time and GPS data.
Uint8List _photo(img.Image image, {int orientation = 1}) {
  image.exif.imageIfd
    ..['Make'] = img.IfdValueAscii(_secrets[0])
    ..['Model'] = img.IfdValueAscii(_secrets[1])
    ..['DateTime'] = img.IfdValueAscii(_secrets[2])
    ..['Artist'] = img.IfdValueAscii(_secrets[3])
    ..orientation = orientation;
  image.exif.gpsIfd
    ..['GPSLatitudeRef'] = img.IfdValueAscii('N')
    ..['GPSLatitude'] = img.IfdValueRational(52, 1);
  return img.encodeJpg(image, quality: 95);
}

/// The markers of all segments in front of the picture data.
List<int> _markers(Uint8List jpeg) {
  expect(jpeg.sublist(0, 2), [0xFF, 0xD8]);
  final markers = <int>[];
  var at = 2;
  while (true) {
    expect(jpeg[at], 0xFF);
    final marker = jpeg[at + 1];
    markers.add(marker);
    if (marker == 0xDA) return markers;
    at += 2 + (jpeg[at + 2] << 8 | jpeg[at + 3]);
  }
}

bool _contains(Uint8List bytes, String text) =>
    latin1.decode(bytes).contains(text);

void _expectColor(img.Image image, int x, int y, (int, int, int) color) {
  final pixel = image.getPixel(x, y);
  expect(pixel.r, closeTo(color.$1, 40), reason: 'red at $x,$y');
  expect(pixel.g, closeTo(color.$2, 40), reason: 'green at $x,$y');
  expect(pixel.b, closeTo(color.$3, 40), reason: 'blue at $x,$y');
}

Future<img.Image> _prepared(Uint8List original) async {
  final jpeg = await preparePicture(original);
  expect(jpeg.length, lessThanOrEqualTo(maxPictureBytes));
  for (final marker in [0xE1, 0xE2, 0xED]) {
    expect(_markers(jpeg), isNot(contains(marker)));
  }
  return img.decodeJpg(jpeg)!;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('nothing of the original metadata comes along', () async {
    final original = _photo(_quarters(64, 48));
    expect(_markers(original), contains(0xE1));
    for (final secret in _secrets) {
      expect(_contains(original, secret), isTrue, reason: secret);
    }

    final result = await preparePicture(original);

    for (final marker in [0xE1, 0xE2, 0xED]) {
      expect(_markers(result), isNot(contains(marker)));
    }
    for (final secret in [..._secrets, 'Exif', 'GPS']) {
      expect(_contains(result, secret), isFalse, reason: secret);
    }
    expect(img.decodeJpg(result)!.exif.isEmpty, isTrue);
  });

  // Where the stored quarters red, green, blue, black end up, per EXIF
  // orientation: upper left, upper right, lower left, lower right.
  const upright = {
    1: [_red, _green, _blue, _black],
    2: [_green, _red, _black, _blue],
    3: [_black, _blue, _green, _red],
    4: [_blue, _black, _red, _green],
    5: [_red, _blue, _green, _black],
    6: [_blue, _red, _black, _green],
    7: [_black, _green, _blue, _red],
    8: [_green, _black, _red, _blue],
  };

  for (final MapEntry(key: orientation, value: colors) in upright.entries) {
    test('orientation $orientation is applied to a large picture', () async {
      final result = await _prepared(
        _photo(_quarters(1600, 800), orientation: orientation),
      );

      final turned = orientation >= 5;
      expect((result.width, result.height), turned ? (640, 1280) : (1280, 640));
      final w = result.width, h = result.height;
      _expectColor(result, w ~/ 4, h ~/ 4, colors[0]);
      _expectColor(result, w * 3 ~/ 4, h ~/ 4, colors[1]);
      _expectColor(result, w ~/ 4, h * 3 ~/ 4, colors[2]);
      _expectColor(result, w * 3 ~/ 4, h * 3 ~/ 4, colors[3]);
    });
  }

  test('a picture that hardly compresses still fits', () async {
    final random = Random(1);
    final noise = img.Image(width: 4000, height: 3000);
    for (final pixel in noise) {
      pixel.setRgb(
        random.nextInt(256),
        random.nextInt(256),
        random.nextInt(256),
      );
    }
    // PNG, which needs no lossy step that would smooth the noise.
    final result = await _prepared(img.encodePng(noise, level: 1));

    expect(max(result.width, result.height), lessThanOrEqualTo(1280));
    expect(result.width / result.height, closeTo(4 / 3, 0.01));
  });

  test('one pixel stays one pixel', () async {
    final result = await _prepared(img.encodePng(_quarters(1, 1)));
    expect((result.width, result.height), (1, 1));
  });

  test('a very long narrow picture', () async {
    final result = await _prepared(img.encodePng(_quarters(6000, 2)));
    expect((result.width, result.height), (1280, 1));
  });

  test('transparency becomes white', () async {
    final image = img.Image(width: 40, height: 20, numChannels: 4);
    for (final pixel in image) {
      // Left fully transparent, right black at about half.
      pixel.setRgba(0, 0, 0, pixel.x < 20 ? 0 : 128);
    }

    final result = await _prepared(img.encodePng(image));

    _expectColor(result, 8, 10, (255, 255, 255));
    _expectColor(result, 32, 10, (127, 127, 127));
  });

  test('a small file with a huge size is refused', () async {
    final huge = img.encodePng(
      img.Image(
        width: 8000,
        height: 8000,
        format: img.Format.uint1,
        numChannels: 1,
      ),
    );
    expect(huge.length, lessThan(200 * 1024));
    await expectLater(
      preparePicture(huge),
      throwsA(isA<PictureUnreadableException>()),
    );
  });

  test('a JPEG of more than 200 megapixels by its header is refused', () async {
    final jpeg = img.encodeJpg(img.Image(width: 16, height: 16));
    // The height and width of the start of frame.
    var at = 0;
    while (jpeg[at] != 0xff || jpeg[at + 1] != 0xc0) {
      at++;
    }
    jpeg.setRange(at + 5, at + 9, [0x3a, 0x98, 0x3a, 0x98]); // 15000 x 15000
    await expectLater(
      preparePicture(jpeg),
      throwsA(
        isA<PictureUnreadableException>().having(
          (e) => e.tooLarge,
          'tooLarge',
          true,
        ),
      ),
    );
  });

  for (final (name, bytes) in [
    ('empty input', Uint8List(0)),
    ('half a photo', _half(_photo(_quarters(400, 300)))),
    ('garbage', Uint8List.fromList(List.generate(2000, (i) => i * 31 % 251))),
    ('a cut off header', Uint8List.fromList([0xFF, 0xD8, 0xFF])),
  ]) {
    test('$name cannot be read', () async {
      await expectLater(
        preparePicture(bytes),
        throwsA(isA<PictureUnreadableException>()),
      );
    });
  }
}
