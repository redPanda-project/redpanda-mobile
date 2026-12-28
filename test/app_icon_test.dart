import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

/// Width, height and colour type from the IHDR chunk of a PNG.
({int width, int height, int colourType}) _header(String path) {
  final bytes = File(path).readAsBytesSync();
  final data = ByteData.sublistView(bytes);
  expect(bytes.sublist(1, 4), 'PNG'.codeUnits, reason: path);
  return (
    width: data.getUint32(16),
    height: data.getUint32(20),
    colourType: data.getUint8(25),
  );
}

/// The files of an Xcode icon set with their pixel sizes.
Map<String, int> _iconSet(String folder) {
  final contents =
      jsonDecode(File('$folder/Contents.json').readAsStringSync())
          as Map<String, dynamic>;
  return {
    for (final image in contents['images'] as List<dynamic>)
      '$folder/${image['filename']}':
          (double.parse((image['size'] as String).split('x').first) *
                  int.parse((image['scale'] as String).replaceAll('x', '')))
              .round(),
  };
}

const _res = 'android/app/src/main/res';
const _densities = {
  'mdpi': 1.0,
  'hdpi': 1.5,
  'xhdpi': 2.0,
  'xxhdpi': 3.0,
  'xxxhdpi': 4.0,
};

void main() {
  test('every iOS icon has its size and no alpha channel', () {
    final icons = _iconSet('ios/Runner/Assets.xcassets/AppIcon.appiconset');
    expect(icons, isNotEmpty);
    for (final MapEntry(key: path, value: size) in icons.entries) {
      final png = _header(path);
      expect((png.width, png.height), (size, size), reason: path);
      // 2 is truecolour without alpha.
      expect(png.colourType, 2, reason: path);
    }
  });

  test('every macOS icon has its size', () {
    final icons = _iconSet('macos/Runner/Assets.xcassets/AppIcon.appiconset');
    expect(icons, isNotEmpty);
    for (final MapEntry(key: path, value: size) in icons.entries) {
      final png = _header(path);
      expect((png.width, png.height), (size, size), reason: path);
    }
  });

  test('the adaptive icon resources exist in every density', () {
    final xml = File(
      '$_res/mipmap-anydpi-v26/ic_launcher.xml',
    ).readAsStringSync();
    for (final layer in ['background', 'foreground', 'monochrome']) {
      expect(xml, contains('<$layer '));
    }
    final references = RegExp(r'@(\w+)/(\w+)').allMatches(xml).toList();
    expect(references, hasLength(3));
    for (final reference in references) {
      final type = reference[1]!;
      final name = reference[2]!;
      if (type == 'color') {
        expect(
          File('$_res/values/$name.xml').readAsStringSync(),
          contains('<color name="$name">'),
        );
        continue;
      }
      for (final MapEntry(key: density, value: factor) in _densities.entries) {
        final png = _header('$_res/$type-$density/$name.png');
        expect(png.width, (108 * factor).round(), reason: '$name $density');
      }
    }
  });

  test('the foreground service uses the notification icon', () {
    final service = File(
      'android/app/src/main/kotlin/com/example/redpanda/RpForegroundService.kt',
    ).readAsStringSync();
    expect(service, contains('.setSmallIcon(R.drawable.ic_notification)'));
    for (final MapEntry(key: density, value: factor) in _densities.entries) {
      final png = _header('$_res/drawable-$density/ic_notification.png');
      expect(png.width, (24 * factor).round(), reason: density);
    }
  });
}
