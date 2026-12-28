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

  test('the main Android manifest turns backup and device transfer off', () {
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync().replaceAll(RegExp('<!--.*?-->', dotAll: true), '');
    final application = RegExp('<application[^>]*>').stringMatch(manifest);

    expect(application, contains('android:allowBackup="false"'));
    expect(application, contains('android:fullBackupContent="false"'));
    expect(
      application,
      contains('android:dataExtractionRules="@xml/data_extraction_rules"'),
    );
  });

  test('the data extraction rules exclude everything', () {
    final rules = File(
      'android/app/src/main/res/xml/data_extraction_rules.xml',
    ).readAsStringSync().replaceAll(RegExp('<!--.*?-->', dotAll: true), '');

    expect(rules, isNot(contains('<include')));
    // A section that is missing allows everything, so each one is checked.
    for (final section in ['cloud-backup', 'device-transfer']) {
      final bodies = RegExp(
        '<$section>(.*?)</$section>',
        dotAll: true,
      ).allMatches(rules).map((match) => match.group(1)!).toList();
      expect(bodies, hasLength(1), reason: section);

      final excluded = RegExp(
        r'<exclude\s+domain="([^"]*)"\s+path="\."\s*/>',
      ).allMatches(bodies.single).map((match) => match.group(1)!);
      expect(
        excluded,
        unorderedEquals([
          'root',
          'file',
          'database',
          'sharedpref',
          'external',
          'device_root',
          'device_file',
          'device_database',
          'device_sharedpref',
        ]),
        reason: section,
      );
    }
  });
}
