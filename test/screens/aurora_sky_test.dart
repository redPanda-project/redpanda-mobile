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

  for (final name in ['aurora', 'aurora_breath']) {
    testWidgets('the program $name loads', (tester) async {
      await tester.runAsync(
        () => FragmentProgram.fromAsset('shaders/$name.frag'),
      );
      expect(tester.takeException(), isNull);
    });
  }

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

  for (final hertz in [60, 90, 120]) {
    testWidgets('at $hertz frames a second it draws about 30 pictures', (
      tester,
    ) async {
      addTearDown(AuroraSky.resetClock);
      var changes = 0;
      AuroraSky.clock = () => (changes++).toDouble();
      AuroraSky.load = (_) async => throw StateError('no shader');
      await tester.pumpWidget(sky());
      await tester.pump();
      changes = 0;
      for (var i = 0; i < hertz; i++) {
        await tester.pump(Duration(microseconds: 1000000 ~/ hertz));
      }
      expect(changes, inInclusiveRange(28, 30));
    });
  }

  testWidgets('with less movement it is one still picture', (tester) async {
    await tester.pumpWidget(sky(less: true));
    await loaded(tester);
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('without the program it is a plain gradient', (tester) async {
    AuroraSky.load = (_) async => throw StateError('no shader');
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
