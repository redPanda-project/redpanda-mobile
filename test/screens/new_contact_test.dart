import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/repositories/channel_repository.dart';
import 'package:redpanda/repositories/outbound_handle_repository.dart';
import 'package:redpanda/repositories/profile_repository.dart';
import 'package:redpanda/screens/contact/change_name_dialog.dart';
import 'package:redpanda/screens/contact/new_contact_screen.dart';
import 'package:redpanda/screens/contact/scan_view.dart';
import 'package:redpanda/screens/home/home_screen.dart';
import 'package:redpanda/screens/onboarding/onboarding_screen.dart';
import 'package:redpanda/services/contact_code_service.dart';
import 'package:redpanda/shared/app_theme.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/test_database.dart';

class _UnsavableNames extends DriftChannelRepository {
  _UnsavableNames(super.db);

  @override
  Future<void> setName(String conversationId, String name) async =>
      throw StateError('disk full');
}

/// Holds the storing of a scanned channel back.
class _SlowAdds extends DriftChannelRepository {
  _SlowAdds(super.db, this.gate);

  final Future<void> gate;

  @override
  Future<bool> addChannel(Channel channel) async {
    await gate;
    return super.addChannel(channel);
  }
}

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
        GoRoute(
          path: '/channels/:id/words',
          builder: (_, _) => const Text('words'),
        ),
      ],
    );
  });

  tearDown(() async {
    await client.disconnect();
    await db.close();
  });

  Future<void> pumpApp(
    WidgetTester tester, {
    double textScale = 1,
    ChannelRepository? channels,
  }) => tester.pumpWidget(
    ProviderScope(
      overrides: [
        dbProvider.overrideWithValue(db),
        redPandaClientProvider.overrideWithValue(client),
        if (channels != null)
          channelRepositoryProvider.overrideWithValue(channels),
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

  testWidgets('a replaced code which is used turns up; the page does not '
      'ask for its name', (tester) async {
    router.go('/code');
    await pumpApp(tester);
    await pumpUntil(tester, find.text('New code'));
    Future<List<ChannelRow>> rows() async =>
        (await tester.runAsync(() => db.select(db.channels).get()))!;
    final first = (await rows()).single.conversationId;

    await tester.ensureVisible(find.text('New code'));
    await tester.pump();
    await tester.tap(find.text('New code'));
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(await rows(), hasLength(2));

    await tester.runAsync(
      () =>
          (db.update(db.channels)..where((t) => t.conversationId.equals(first)))
              .write(const ChannelsCompanion(counterpartOhId: Value('00'))),
    );
    router.go('/');
    await pumpUntil(tester, find.text('New contact'));
    expect(find.text('Who scanned your code?'), findsNothing);
    await unmount(tester);
  });

  testWidgets('the replaced code being used leaves the newer one shown', (
    tester,
  ) async {
    router.go('/code');
    await pumpApp(tester);
    await pumpUntil(tester, find.text('New code'));
    final first = (await tester.runAsync(
      () => db.select(db.channels).getSingle(),
    ))!.conversationId;
    await tester.ensureVisible(find.text('New code'));
    await tester.pump();
    await tester.tap(find.text('New code'));
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.runAsync(
      () =>
          (db.update(db.channels)..where((t) => t.conversationId.equals(first)))
              .write(const ChannelsCompanion(counterpartOhId: Value('00'))),
    );
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('Who scanned your code?'), findsNothing);
    expect(find.text('New code'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('a name of a scanned code that cannot be saved is said so', (
    tester,
  ) async {
    router.go('/code');
    await pumpApp(tester, channels: _UnsavableNames(db));
    await pumpUntil(tester, find.text('New code'));
    await tester.runAsync(
      () => db
          .update(db.channels)
          .write(
            const ChannelsCompanion(
              counterpartOhId: Value('00'),
              pairing: Value(null),
            ),
          ),
    );
    await pumpUntil(tester, find.text('Who scanned your code?'));
    await tester.enterText(find.byType(TextField), 'Ben');
    await tester.pump();
    await tester.ensureVisible(find.text('Save'));
    await tester.pump();
    await tester.tap(find.text('Save'));
    await pumpUntil(tester, find.text('Could not save the name.'));
    expect(find.text('chat'), findsNothing);
    await unmount(tester);
  });

  testWidgets('a changed name that cannot be saved is said so', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showChangeNameDialog(
                context,
                _UnsavableNames(db),
                'chan',
                'Mia',
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Could not save the name.'), findsOneWidget);
  });

  Future<OHRegistration> registration(String? channelId) async {
    final keypair = await OHKeypair.generate();
    return OHRegistration(
      ohId: OHRegistration.idFor(keypair.publicKeyBytes, protocol24: false),
      keypair: keypair,
      expiresAtMs: DateTime.now()
          .add(const Duration(days: 7))
          .millisecondsSinceEpoch,
      channelId: channelId,
      serverEndpoint: 'localhost:59558',
    );
  }

  testWidgets('the code is ready once a mailbox is stored', (tester) async {
    router.go('/code');
    await pumpApp(tester);
    await pumpUntil(tester, find.text('Getting your code ready…'));
    await tester.runAsync(() async {
      final channel = await db.select(db.channels).getSingle();
      await OutboundHandleRepository(
        db,
      ).save(await registration(channel.conversationId));
    });
    await pumpUntil(tester, find.text('Let your contact scan this'));
    await unmount(tester);
  });

  testWidgets('a failed registration is tried again while the page is open', (
    tester,
  ) async {
    router.go('/code');
    await pumpApp(tester);
    await pumpUntil(tester, find.text('Getting your code ready…'));
    client.ohRegistrationFactory = registration;
    await tester.pump(const Duration(seconds: 31));
    await pumpUntil(tester, find.text('Let your contact scan this'));
    await unmount(tester);
  });

  testWidgets('back from the settings, a refused camera is tried again', (
    tester,
  ) async {
    var asked = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('dev.steenbakker.mobile_scanner/scanner/method'),
      (call) async {
        if (call.method == 'state') return 0;
        if (call.method == 'request') {
          asked++;
          return false;
        }
        return null;
      },
    );
    router.go('/join');
    await pumpApp(tester);
    await pumpUntil(tester, find.textContaining('Allow the camera'));
    expect(asked, 1);

    Future<void> go(List<AppLifecycleState> states) async {
      for (final state in states) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump(const Duration(seconds: 1));
    }

    // The question for the permission itself only makes the app inactive.
    await go([AppLifecycleState.inactive, AppLifecycleState.resumed]);
    expect(asked, 1);
    await go([
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]);
    expect(asked, 2);
    await unmount(tester);
  });

  testWidgets('a scan done under another page is said, and the scanner '
      'goes on', (tester) async {
    Future<String> code(int seed) async => (await tester.runAsync(
      () => Channel.fromSecret(
        'Nora $seed',
        List.filled(32, seed),
        isCreator: false,
      ),
    ))!.toJson();
    final first = await code(1);
    final second = await code(2);
    final gate = Completer<void>();
    await pumpApp(tester, channels: _SlowAdds(db, gate.future));
    unawaited(router.push('/join', extra: first));
    await pumpUntil(tester, find.byType(ScanView));
    await tester.pump(const Duration(seconds: 1));
    unawaited(
      showDialog<void>(
        context: router.routerDelegate.navigatorKey.currentContext!,
        builder: (_) => const AlertDialog(title: Text('over it')),
      ),
    );
    gate.complete();
    await pumpUntil(tester, find.text('Nora 1 added'));
    expect(find.text('words'), findsNothing);
    Navigator.of(tester.element(find.text('over it'))).pop();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    tester.widget<ScanView>(find.byType(ScanView)).onCode(second);
    await pumpUntil(tester, find.text('words'));
    await unmount(tester);
  });

  testWidgets('a name said after leaving the scanner is the cleaned one', (
    tester,
  ) async {
    final code = (await tester.runAsync(
      () => Channel.fromSecret(
        'No\u202era  \n1',
        List.filled(32, 1),
        isCreator: false,
      ),
    ))!.toJson();
    final gate = Completer<void>();
    await pumpApp(tester, channels: _SlowAdds(db, gate.future));
    unawaited(router.push('/join', extra: code));
    await pumpUntil(tester, find.byType(ScanView));
    await tester.pump(const Duration(seconds: 1));
    unawaited(
      showDialog<void>(
        context: router.routerDelegate.navigatorKey.currentContext!,
        builder: (_) => const AlertDialog(title: Text('over it')),
      ),
    );
    gate.complete();
    await pumpUntil(tester, find.text('Nora 1 added'));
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
          .write(
            const ChannelsCompanion(
              counterpartOhId: Value('00'),
              pairing: Value(null),
            ),
          ),
    );
    await pumpUntil(tester, find.text('Who scanned your code?'));
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    // Set by the system rather than typed: the button follows the content.
    tester.widget<TextField>(find.byType(TextField)).controller!.text = 'Ben';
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

  testWidgets('a name that arrives does not take away what is being typed', (
    tester,
  ) async {
    router.go('/code');
    await pumpApp(tester);
    await pumpUntil(tester, find.text('New code'));
    await tester.runAsync(
      () => db
          .update(db.channels)
          .write(
            const ChannelsCompanion(
              counterpartOhId: Value('00'),
              pairing: Value(null),
            ),
          ),
    );
    await pumpUntil(tester, find.text('Who scanned your code?'));
    await tester.enterText(find.byType(TextField), 'B');
    await tester.runAsync(() async {
      final row = await db.select(db.channels).getSingle();
      await DriftChannelRepository(
        db,
      ).takeContactName(row.conversationId, 'Ben');
    });
    // Long enough for the page to go on, if it wrongly did.
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('Who scanned your code?'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '');
    await pumpUntil(tester, find.text('chat'));
    await unmount(tester);
  });

  testWidgets('a new code that comes after the shown one was used is '
      'dropped; a failed one is said', (tester) async {
    router.go('/code');
    late _SlowCodes codes;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dbProvider.overrideWithValue(db),
          redPandaClientProvider.overrideWithValue(client),
          contactCodeServiceProvider.overrideWith(
            (ref) => codes = _SlowCodes(
              ref.watch(channelRepositoryProvider),
              (_) async {},
              ref.watch(outboundHandleRepositoryProvider),
              client,
            ),
          ),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await pumpUntil(tester, find.text('New code'));
    final first = (await tester.runAsync(
      () => db.select(db.channels).getSingle(),
    ))!;

    Future<void> tapNewCode() async {
      await tester.ensureVisible(find.text('New code'));
      await tester.pump();
      await tester.tap(find.text('New code'));
    }

    await tapNewCode();
    codes.next.completeError(StateError('no'));
    await pumpUntil(tester, find.text('Could not make a new code.'));

    codes.next = Completer<Channel>();
    // Out of the way of the button.
    tester
        .state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger))
        .removeCurrentSnackBar();
    await tester.pumpAndSettle();
    final asked = codes.asked;
    await tapNewCode();
    expect(codes.asked, asked + 1);
    await tester.runAsync(
      () => db
          .update(db.channels)
          .write(
            const ChannelsCompanion(
              counterpartOhId: Value('00'),
              pairing: Value(null),
            ),
          ),
    );
    await pumpUntil(tester, find.text('Who scanned your code?'));
    final other = (await tester.runAsync(
      () => Channel.fromSecret('x', List.filled(32, 7), isCreator: true),
    ))!;
    await tester.runAsync(() => DriftChannelRepository(db).addOpenCode(other));
    codes.next.complete(other);
    // Long enough for the page to take the new code, if it wrongly did.
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.enterText(find.byType(TextField), 'Ben');
    await tester.pump();
    await tester.ensureVisible(find.text('Save'));
    await tester.pump();
    await tester.tap(find.text('Save'));
    await pumpUntil(tester, find.text('chat'));
    final rows = (await tester.runAsync(() => db.select(db.channels).get()))!;
    expect(
      rows.singleWhere((r) => r.label == 'Ben').conversationId,
      first.conversationId,
    );
    await unmount(tester);
  });

  test('the code made last is shown again, whatever its date says', () async {
    final channels = DriftChannelRepository(db);
    final first = await Channel.fromSecret(
      'a',
      List.filled(32, 1),
      isCreator: true,
    );
    final second = await Channel.fromSecret(
      'b',
      List.filled(32, 2),
      isCreator: true,
    );
    await channels.addOpenCode(first);
    await (db.update(
      db.channels,
    )).write(ChannelsCompanion(lastSeen: Value(DateTime(2999))));
    await channels.addOpenCode(second);
    expect((await channels.unusedCode())!.id, second.id);
  });
}

class _SlowCodes extends ContactCodeService {
  _SlowCodes(super.channels, super.register, super.handles, super.client);

  Completer<Channel> next = Completer<Channel>();
  int asked = 0;

  @override
  Future<Channel> newCode() {
    asked++;
    return next.future;
  }
}
