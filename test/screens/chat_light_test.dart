// The light behind the head of a chat, and the page behind the name.
@Timeout(Duration(seconds: 90))
library;

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show Value;
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/aurora_look.dart';
import 'package:redpanda/router.dart';
import 'package:redpanda/screens/chat/chat_screen.dart';
import 'package:redpanda/screens/pairing/aurora_sky.dart';
import 'package:redpanda/screens/pairing/light_screen.dart';
import 'package:redpanda/screens/pairing/words_screen.dart';
import 'package:redpanda/services/pairing_service.dart';
import 'package:redpanda/shared/app_theme.dart';
import 'package:redpanda/shared/providers.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/test_database.dart';

const _chat = 'chat';

PairingWords _words({required bool compared, DateTime? at}) => PairingWords(
  const ['river', 'lamp', 'winter', 'stone'],
  Uint8List(16),
  compared: compared,
  comparedAt: at,
);

void main() {
  late AppDatabase db;
  late FakeRedPandaClient client;
  late GoRouter router;

  setUp(() async {
    db = createTestDatabase();
    client = FakeRedPandaClient();
    await db
        .into(db.channels)
        .insert(
          ChannelsCompanion.insert(
            conversationId: _chat,
            label: 'Mia',
            encryptionKey: '00' * 32,
            authPublicKey: '01' * 32,
            channelSecret: const Value('s'),
          ),
        );
    router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const Scaffold()),
        GoRoute(
          path: '/chat/:id',
          builder: (_, state) =>
              ChatScreen(conversationId: state.pathParameters['id']!),
        ),
        GoRoute(
          path: '/channels/:id/words',
          builder: (_, _) => const Scaffold(body: Text('comparison')),
        ),
        GoRoute(
          path: '/channels/:id/light',
          builder: (_, state) =>
              LightScreen(conversationId: state.pathParameters['id']!),
        ),
        GoRoute(path: '/other', builder: (_, _) => const Scaffold()),
      ],
    );
    router.go('/chat/$_chat');
  });

  tearDown(() async {
    AuroraSky.resetClock();
    AuroraSky.resetLoader();
    await client.disconnect();
    await db.close();
  });

  Future<void> pump(
    WidgetTester tester,
    PairingView view, {
    bool less = false,
    Brightness brightness = Brightness.light,
    double inset = 0,
  }) async {
    tester.view
      ..physicalSize = const Size(390, 844)
      ..devicePixelRatio = 1
      ..padding = FakeViewPadding(top: inset);
    addTearDown(tester.view.reset);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dbProvider.overrideWithValue(db),
          redPandaClientProvider.overrideWithValue(client),
          routerProvider.overrideWithValue(router),
          pairingViewProvider.overrideWith((ref, id) => Stream.value(view)),
        ],
        child: MaterialApp.router(
          theme: buildAppTheme(brightness),
          routerConfig: router,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: less),
            child: child!,
          ),
        ),
      ),
    );
    // Without `pumpAndSettle`: the sky of the light page never settles.
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> later(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 1));
  }

  testWidgets('the name leads to the light once compared, with the day', (
    tester,
  ) async {
    await pump(tester, _words(compared: true, at: DateTime(2026, 12, 30)));
    await tester.tap(find.text('Mia'));
    await later(tester);

    expect(find.text('Your light with Mia'), findsOneWidget);
    expect(find.text('river, lamp,\nwinter, stone'), findsOneWidget);
    expect(find.text('Compared on 30 December 2026'), findsOneWidget);
    await tester.tap(find.text('Back to the chat'));
    await later(tester);
    expect(find.byType(LightScreen), findsNothing);
    await unmount(tester);
  });

  testWidgets('without a stored day it only says compared', (tester) async {
    await pump(tester, _words(compared: true));
    await tester.tap(find.text('Mia'));
    await later(tester);
    expect(find.text('Compared'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('before that it leads to the comparison, which stays in the '
      'menu', (tester) async {
    await pump(tester, _words(compared: false));
    await tester.tap(find.byTooltip('More'));
    await later(tester);
    expect(find.text('Compare words'), findsOneWidget);
    await tester.tapAt(const Offset(5, 500));
    await later(tester);

    await tester.tap(find.text('Mia'));
    await later(tester);
    expect(find.text('comparison'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('a chat without words has no light and the name does nothing', (
    tester,
  ) async {
    await pump(tester, const PairingNone());
    expect(find.byType(AuroraSky), findsNothing);
    await tester.tap(find.text('Mia'));
    await later(tester);
    expect(router.state.uri.path, '/chat/$_chat');
    await unmount(tester);
  });

  testWidgets('it takes a few pictures a second, and none while covered, in '
      'the background or with less movement', (tester) async {
    var pictures = 0;
    AuroraSky.clock = () => (pictures++).toDouble();
    Future<int> inASecond() async {
      pictures = 0;
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(microseconds: 16667));
      }
      return pictures;
    }

    await pump(tester, _words(compared: true));
    expect(await inASecond(), inInclusiveRange(4, 5));
    // No frames are asked for in between.
    expect(tester.binding.transientCallbackCount, 0);

    router.push('/other').ignore();
    await later(tester);
    expect(await inASecond(), 0);
    router.pop();
    await later(tester);
    expect(await inASecond(), inInclusiveRange(4, 5));

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(await inASecond(), 0);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(await inASecond(), inInclusiveRange(4, 5));
    await unmount(tester);

    await pump(tester, _words(compared: true), less: true);
    expect(await inASecond(), 0);
    await unmount(tester);
  });

  testWidgets('the texts of the bar keep 4.5:1 over the densest spot of every '
      'light', (tester) async {
    const size = Size(390, 210);
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var worst = double.infinity;
    var spent = 0;
    var drawn = 0;
    for (final (strength, colors) in [
      (chatLightLight, AppColors.light),
      (chatLightDark, AppColors.dark),
    ]) {
      for (final palette in AuroraLook.palettes) {
        final key = GlobalKey();
        var time = 0.0;
        AuroraSky.clock = () => time += 3;
        await tester.pumpWidget(
          RepaintBoundary(
            key: key,
            child: AuroraSky.breath(
              key: ValueKey((palette, strength)),
              look: AuroraLook(palette, 2, 5),
              strength: strength,
              under: colors == AppColors.light
                  ? chatLightUnderLight
                  : chatLightUnderDark,
              edge: 100,
            ),
          ),
        );
        for (var i = 0; i < 4; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
        var densest = 0;
        for (var picture = 0; picture < 5; picture++) {
          final clock = Stopwatch()..start();
          await tester.pump(AuroraSky.breathStep);
          await tester.runAsync(() async {
            final boundary =
                key.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            final image = await boundary.toImage();
            final bytes = (await image.toByteData(
              format: ui.ImageByteFormat.rawStraightRgba,
            ))!.buffer.asUint8List();
            spent += clock.elapsedMicroseconds;
            drawn++;
            for (var i = 0; i < bytes.length; i += 4) {
              final alpha = bytes[i + 3];
              if (alpha > densest) densest = alpha;
              if (alpha == 0) continue;
              final over = Color.alphaBlend(
                Color.fromARGB(alpha, bytes[i], bytes[i + 1], bytes[i + 2]),
                colors.bg,
              );
              final a = colors.ink.computeLuminance() + 0.05;
              final b = over.computeLuminance() + 0.05;
              final contrast = a > b ? a / b : b / a;
              if (contrast < worst) worst = contrast;
            }
            image.dispose();
          });
        }
        // There is something to see, and never more than allowed.
        expect(densest, greaterThan(255 * strength * 0.4));
        expect(densest, lessThanOrEqualTo((255 * strength).ceil() + 1));
      }
    }
    expect(worst, greaterThanOrEqualTo(4.5));
    // ignore: avoid_print
    print(
      'light: worst contrast ${worst.toStringAsFixed(1)}, '
      '${spent ~/ drawn} us a picture here (software, no phone)',
    );
    await unmount(tester);
  });

  testWidgets('above the ramp the light has its full strength', (tester) async {
    AuroraSky.clock = () => 7;
    tester.view
      ..physicalSize = const Size(390, 210)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // The light over the bar down to where it starts to get thinner.
    Future<int> light(double under) async {
      final key = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: AuroraSky.breath(
            key: ValueKey(under),
            look: AuroraLook.waiting,
            strength: chatLightLight,
            under: under,
            edge: 100,
            moving: false,
          ),
        ),
      );
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      var sum = 0;
      await tester.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage();
        final bytes = (await image.toByteData(
          format: ui.ImageByteFormat.rawStraightRgba,
        ))!.buffer.asUint8List();
        for (var i = 3; i < 390 * 48 * 4; i += 4) {
          sum += bytes[i];
        }
        image.dispose();
      });
      return sum;
    }

    final whole = await light(chatLightLight);
    expect(whole, greaterThan(0));
    expect(await light(chatLightUnderLight), greaterThan(whole * 0.98));
    await unmount(tester);
  });

  testWidgets('the small texts of the list keep 4.5:1 over the light from the '
      'lower edge of the bar on', (tester) async {
    AuroraSky.clock = () => 7;
    for (final brightness in Brightness.values) {
      final colors = brightness == Brightness.light
          ? AppColors.light
          : AppColors.dark;
      for (final inset in [0.0, 24.0, 44.0]) {
        for (var palette = 0; palette < AuroraLook.palettes.length; palette++) {
          await pump(
            tester,
            PairingWords(
              const ['a', 'b', 'c', 'd'],
              Uint8List(16)..[0] = palette,
              compared: true,
            ),
            brightness: brightness,
            inset: inset,
          );
          for (var i = 0; i < 3; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)),
            );
            await tester.pump();
          }
          final edge = tester.getRect(find.byType(AppBar)).bottom.round();
          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.descendant(
              of: find.byType(AuroraSky),
              matching: find.byType(RepaintBoundary),
            ),
          );
          var worst = double.infinity;
          var seen = 0;
          await tester.runAsync(() async {
            final image = await boundary.toImage();
            final bytes = (await image.toByteData(
              format: ui.ImageByteFormat.rawStraightRgba,
            ))!.buffer.asUint8List();
            for (var i = edge * image.width * 4; i < bytes.length; i += 4) {
              final alpha = bytes[i + 3];
              if (alpha > seen) seen = alpha;
              final over = Color.alphaBlend(
                Color.fromARGB(alpha, bytes[i], bytes[i + 1], bytes[i + 2]),
                colors.bg,
              );
              final b = over.computeLuminance() + 0.05;
              for (final text in [colors.soft, colors.read, colors.warn]) {
                final a = text.computeLuminance() + 0.05;
                final contrast = a > b ? a / b : b / a;
                if (contrast < worst) worst = contrast;
              }
            }
            image.dispose();
          });
          final where = '$brightness, inset $inset, palette $palette';
          // The light still runs out below the bar.
          expect(seen, greaterThan(0), reason: where);
          expect(worst, greaterThanOrEqualTo(4.5), reason: where);
          await unmount(tester);
          router.go('/chat/$_chat');
        }
      }
    }
  });

  testWidgets('with a large font the bar is as high as its texts are drawn', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await pump(tester, _words(compared: true));

    final bar = tester.getRect(find.byType(AppBar));
    final drawn =
        tester.getSize(find.text('Mia')).height +
        tester.getSize(find.text('Waiting for your contact')).height;
    expect(bar.height - drawn, lessThanOrEqualTo(16));
    await unmount(tester);
  });

  testWidgets('without the program it is a plain gradient', (tester) async {
    AuroraSky.load = (_) async => throw StateError('no shader');
    await pump(tester, _words(compared: true));
    expect(
      find.descendant(
        of: find.byType(AuroraSky),
        matching: find.byType(CustomPaint),
      ),
      paints..rect(),
    );
    expect(tester.takeException(), isNull);
    await unmount(tester);
  });
}
