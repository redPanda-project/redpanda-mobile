import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  // The debug and profile manifests are not part of a release build.
  test('the main Android manifest declares the INTERNET permission', () {
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();

    expect(
      manifest,
      contains('<uses-permission android:name="android.permission.INTERNET"/>'),
    );
  });
}
