import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gal/gal.dart';
import 'package:redpanda/services/gallery_saver.dart';

void main() {
  final jpeg = Uint8List.fromList([1, 2, 3]);

  Matcher fails(GallerySaveFailure failure) => throwsA(
    isA<GallerySaveException>().having((e) => e.failure, 'failure', failure),
  );

  test('saves once access is granted', () async {
    final saved = <Uint8List>[];
    await GallerySaver(
      requestAccess: () async => true,
      put: (bytes) async => saved.add(bytes),
    ).save(jpeg);
    expect(saved, [jpeg]);
  });

  test('saves nothing without access', () async {
    var puts = 0;
    final saver = GallerySaver(
      requestAccess: () async => false,
      put: (_) async => puts++,
    );
    await expectLater(saver.save(jpeg), fails(GallerySaveFailure.accessDenied));
    expect(puts, 0);
  });

  test('plugin errors are typed', () async {
    for (final (type, failure) in [
      (GalExceptionType.permissionDenied, GallerySaveFailure.accessDenied),
      (GalExceptionType.notEnoughSpace, GallerySaveFailure.noSpace),
      (GalExceptionType.unexpected, GallerySaveFailure.failed),
    ]) {
      final saver = GallerySaver(
        requestAccess: () async => true,
        put: (_) async => throw GalException(
          type: type,
          platformException: PlatformException(code: type.code),
          stackTrace: StackTrace.empty,
        ),
      );
      await expectLater(saver.save(jpeg), fails(failure));
    }
  });
}
