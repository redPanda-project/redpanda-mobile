import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/repositories/profile_repository.dart';
import 'package:redpanda/screens/contact/new_contact_screen.dart';
import 'package:redpanda/screens/home/home_screen.dart';
import 'package:redpanda/screens/onboarding/onboarding_screen.dart';
import 'package:redpanda/services/contact_code_service.dart';
import 'package:redpanda/shared/app_theme.dart';
import 'package:redpanda/shared/providers.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/test_database.dart';

void main() {
  late AppDatabase db;
  late FakeRedPandaClient client;
  late GoRouter router;

  setUp(() {
    // The camera has no platform side here.
    for (final name in ['method', 'event', 'deviceOrientation']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            MethodChannel('dev.steenbakker.mobile_scanner/scanner/$name'),
            (_) async => null,
          );
    }
    db = createTestDatabase();
    client = FakeRedPandaClient();
    router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const HomeScreen()),
        GoRoute(path: '/start', builder: (_, _) => const OnboardingScreen()),
        GoRoute(
          path: '/code',
          builder: (_, state) =>
              const NewContactScreen(initialTab: NewContactTab.myCode),
        ),
        GoRoute(
          path: '/join',
          builder: (_, state) =>
              NewContactScreen(injectedCode: state.extra as String?),
        ),
        GoRoute(path: '/chat/:id', builder: (_, _) => const Text('chat')),
      ],
    );
  });

  tearDown(() async {
    await client.disconnect();
    await db.close();
  });

  Future<void> pumpApp(WidgetTester tester, {double textScale = 1}) =>
      tester.pumpWidget(
        ProviderScope(
          overrides: [
            dbProvider.overrideWithValue(db),
            redPandaClientProvider.overrideWithValue(client),
          ],
          child: MaterialApp.router(
            theme: buildAppTheme(Brightness.light),
            routerConfig: router,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(textScale)),
              child: child!,
            ),
          ),
        ),
      );

  /// Real crypto and database work needs real time between the frames.
  Future<void> pumpUntil(WidgetTester tester, Finder finder) async {
    final elapsed = Stopwatch()..start();
    while (finder.evaluate().isEmpty) {
      if (elapsed.elapsed > const Duration(seconds: 10)) {
        fail('$finder not found');
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  }

  void smallPhone(WidgetTester tester) {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  testWidgets('the first start asks for a name within the limit', (
    tester,
  ) async {
    smallPhone(tester);
    router.go('/start');
    await pumpApp(tester, textScale: 2);
    await pumpUntil(tester, find.text('What is your name?'));

    await tester.enterText(find.byType(TextField), 'a' * 17);
    await tester.pump();
    expect(find.textContaining('Too long'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );

    await tester.enterText(find.byType(TextField), ' Mia ');
    await tester.pump();
    await tester.ensureVisible(find.text('Get Started'));
    await tester.pump();
    await tester.tap(find.text('Get Started'));
    await pumpUntil(tester, find.text('Add your first contact'));
    expect(await tester.runAsync(() => ProfileRepository(db).ownName()), 'Mia');
    await unmount(tester);
  });

  testWidgets('the empty overview offers both ways, without a plus', (
    tester,
  ) async {
    smallPhone(tester);
    await pumpApp(tester, textScale: 2);
    await pumpUntil(tester, find.text('Add your first contact'));
    expect(find.text('Scan a code'), findsOneWidget);
    expect(find.text('Show my code'), findsOneWidget);
    expect(find.byTooltip('Settings'), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(tester.takeException(), isNull);
    await unmount(tester);
  });

  testWidgets('an unused code is no chat; used, it is "New contact"', (
    tester,
  ) async {
    await pumpApp(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(HomeScreen)),
    );
    await tester.runAsync(
      () => container.read(contactCodeServiceProvider).openCode(),
    );
    await pumpUntil(tester, find.text('Add your first contact'));
    expect(find.text('New contact'), findsNothing);

    await tester.runAsync(
      () => db
          .update(db.channels)
          .write(const ChannelsCompanion(counterpartOhId: Value('00'))),
    );
    await pumpUntil(tester, find.text('New contact'));
    await unmount(tester);
  });

  testWidgets('the own code is refused', (tester) async {
    final code = (await tester.runAsync(() async {
      await pumpApp(tester);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(HomeScreen)),
      );
      return container.read(contactCodeServiceProvider).openCode();
    }))!;
    router.push('/join', extra: code.toJson());
    await pumpUntil(tester, find.text('This is your own code.'));
    final rows = (await tester.runAsync(() => db.select(db.channels).get()))!;
    expect(rows.single.openCode, isTrue);
    await unmount(tester);
  });

  testWidgets('switching keeps the code; once used it asks for the name', (
    tester,
  ) async {
    smallPhone(tester);
    router.go('/code');
    await pumpApp(tester, textScale: 1.3);
    await pumpUntil(tester, find.text('Getting your code ready…'));

    await tester.tap(find.text('Scan'));
    await tester.pump();
    expect(find.byType(MobileScanner), findsOneWidget);
    await tester.tap(find.text('My code'));
    await tester.pump();
    expect(find.byType(MobileScanner), findsNothing);
    final rows = (await tester.runAsync(() => db.select(db.channels).get()))!;
    expect(rows, hasLength(1));
    expect(tester.takeException(), isNull);

    await tester.runAsync(
      () => db
          .update(db.channels)
          .write(const ChannelsCompanion(counterpartOhId: Value('00'))),
    );
    await pumpUntil(tester, find.text('Who scanned your code?'));
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    await tester.enterText(find.byType(TextField), 'Ben');
    await tester.pump();
    await tester.ensureVisible(find.text('Save'));
    await tester.pump();
    await tester.tap(find.text('Save'));
    await pumpUntil(tester, find.text('chat'));
    final named = (await tester.runAsync(() => db.select(db.channels).get()))!;
    expect(named.single.label, 'Ben');
    expect(named.single.openCode, isFalse);
    await unmount(tester);
  });
}
