import 'dart:ui' show FragmentProgram;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/domain/aurora_look.dart';
import 'package:redpanda/screens/pairing/aurora_sky.dart';

void main() {
  tearDown(AuroraSky.resetLoader);

  Widget sky({bool moving = true, bool less = false}) => MaterialApp(
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: less),
        child: AuroraSky(look: AuroraLook.waiting, power: 1, moving: moving),
      ),
    ),
  );

  Future<void> loaded(WidgetTester tester) async {
    // The program is drawn in software here: few pixels.
    tester.view
      ..physicalSize = const Size(24, 48)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(seconds: 1));
    }
  }

  testWidgets('the program loads', (tester) async {
    await tester.runAsync(
      () => FragmentProgram.fromAsset('shaders/aurora.frag'),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('it moves, and stops when told to and in the background', (
    tester,
  ) async {
    await tester.pumpWidget(sky());
    await loaded(tester);
    expect(tester.binding.transientCallbackCount, 1);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(sky(moving: false));
    await tester.pump();
    expect(tester.binding.transientCallbackCount, 0);

    await tester.pumpWidget(sky());
    await tester.pump();
    expect(tester.binding.transientCallbackCount, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(tester.binding.transientCallbackCount, 0);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(tester.binding.transientCallbackCount, 1);
  });

  testWidgets('with less movement it is one still picture', (tester) async {
    await tester.pumpWidget(sky(less: true));
    await loaded(tester);
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('without the program it is a plain gradient', (tester) async {
    AuroraSky.load = () async => throw StateError('no shader');
    await tester.pumpWidget(sky(less: true));
    await loaded(tester);
    expect(
      find.descendant(
        of: find.byType(AuroraSky),
        matching: find.byType(CustomPaint),
      ),
      paints..rect(),
    );
    expect(tester.takeException(), isNull);
  });
}
