import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/repositories/message_repository.dart';
import 'package:redpanda/main.dart';
import 'package:redpanda/router.dart';
import 'package:redpanda/screens/pairing/aurora_sky.dart';
import 'package:redpanda/screens/pairing/words_screen.dart';
import 'package:redpanda/services/group_service.dart';
import 'package:redpanda/services/outbox_service.dart';
import 'package:redpanda/services/pairing_service.dart';
import 'package:redpanda/shared/page_on_top.dart';
import 'package:redpanda/shared/providers.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/test_database.dart';

/// Shows what the test says instead of running a comparison.
class _Pairing extends PairingService {
  _Pairing(super.db, super.messages, super.client, super.outbox);

  PairingView view = const PairingWaiting();
  final _changes = StreamController<PairingView>.broadcast();
  final confirmed = <String>[];

  void show(PairingView next) => _changes.add(view = next);

  @override
  void start() {}

  @override
  Stream<PairingView> watch(String conversationId) => Stream.multi((listener) {
    listener.add(view);
    final sub = _changes.stream.listen(listener.add);
    listener.onCancel = sub.cancel;
  });

  @override
  Future<void> confirmCompared(String conversationId) async =>
      confirmed.add(conversationId);
}

final _words = PairingWords(
  const ['river', 'lamp', 'winter', 'stone'],
  Uint8List(16),
  compared: false,
);

void main() {
  late AppDatabase db;
  late FakeRedPandaClient client;
  late _Pairing pairing;
  late ProviderContainer container;
  late GoRouter router;
  var vibrations = 0;

  setUp(() {
    for (final name in ['method', 'event', 'deviceOrientation']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            MethodChannel('dev.steenbakker.mobile_scanner/scanner/$name'),
            (_) async => null,
          );
    }
    vibrations = 0;
    // Drawing the program in software takes seconds for each frame.
    AuroraSky.load = () async => throw StateError('not in this test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'HapticFeedback.vibrate') vibrations++;
          return null;
        });
  });

  tearDown(AuroraSky.resetLoader);

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> start(
    WidgetTester tester, {
    String label = 'Mia',
    bool creator = false,
  }) async {
    db = createTestDatabase();
    client = FakeRedPandaClient();
    await db
        .into(db.users)
        .insert(UsersCompanion.insert(uuid: 'me', username: 'Ben'));
    await db
        .into(db.channels)
        .insert(
          ChannelsCompanion.insert(
            conversationId: 'mia',
            label: label,
            encryptionKey: '00' * 32,
            authPublicKey: '00' * 32,
            authPrivateKey: Value(creator ? '00' * 32 : null),
            channelSecret: Value('00' * 32),
            counterpartOhId: Value('aa' * 20),
          ),
        );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dbProvider.overrideWithValue(db),
          redPandaClientProvider.overrideWithValue(client),
          pairingServiceProvider.overrideWith(
            (ref) => pairing = _Pairing(
              db,
              ref.watch(messageRepositoryProvider),
              client,
              ref.watch(outboxServiceProvider),
            ),
          ),
        ],
        child: const MyApp(),
      ),
    );
    container = ProviderScope.containerOf(tester.element(find.byType(MyApp)));
    router = container.read(routerProvider);
    await settle(tester);
    router.go('/');
    await settle(tester);
  }

  Future<void> open(WidgetTester tester) async {
    unawaited(router.push('/channels/mia/words'));
    await settle(tester);
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await settle(tester);
    await tester.tap(finder);
    await settle(tester);
  }

  Future<void> end(WidgetTester tester) async {
    await tester.runAsync(container.read(groupServiceProvider).stop);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
    await client.disconnect();
    await db.close();
  }

  testWidgets('waiting: the late hint and the way to the chats', (
    tester,
  ) async {
    await start(tester);
    await open(tester);
    expect(find.text('Code scanned'), findsOneWidget);
    expect(find.textContaining('Taking long?'), findsNothing);
    await tester.pump(const Duration(minutes: 2));
    expect(find.textContaining('Taking long?'), findsOneWidget);
    await tap(tester, find.text('Go to my chats'));
    expect(pageStack(router), ['/']);
    // Words arriving now neither open a page nor vibrate.
    pairing.show(_words);
    await settle(tester);
    expect(pageStack(router), ['/']);
    expect(vibrations, 0);
    await end(tester);
  });

  testWidgets('words: one label, one vibration, then the chat', (tester) async {
    final semantics = tester.ensureSemantics();
    await start(tester);
    await open(tester);
    pairing.show(_words);
    await settle(tester);
    pairing.show(PairingWords(_words.words, _words.light, compared: true));
    await settle(tester);
    expect(vibrations, 1);
    expect(find.text('You and Mia are connected'), findsOneWidget);
    expect(
      find.text('Does Mia see the same light and these words?'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('Words: river, lamp, winter, stone'),
      findsOneWidget,
    );
    await tap(tester, find.text('Yes, the same'));
    expect(pairing.confirmed, ['mia']);
    expect(pageStack(router), ['/', '/chat/mia']);
    semantics.dispose();
    await end(tester);
  });

  testWidgets('the one who showed the code names the contact first', (
    tester,
  ) async {
    await start(tester, label: 'New contact', creator: true);
    pairing.view = _words;
    await open(tester);
    expect(vibrations, 0);
    expect(find.text('You are connected'), findsOneWidget);
    expect(
      find.text('Does your contact see the same light and these words?'),
      findsOneWidget,
    );
    await tap(tester, find.text('Yes, the same'));
    expect(find.text('Who scanned your code?'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Nora');
    await tester.pump();
    await tap(tester, find.text('Save'));
    expect(pageStack(router), ['/', '/chat/mia']);
    expect(find.text('Nora'), findsOneWidget);
    await end(tester);
  });

  testWidgets('different words: look again, or remove and start again', (
    tester,
  ) async {
    await start(tester);
    pairing.view = _words;
    unawaited(router.push('/chat/mia'));
    await settle(tester);
    await open(tester);
    await tap(tester, find.text('No, it is different'));
    expect(find.text('Do not write anything yet'), findsOneWidget);
    await tap(tester, find.text('Look again'));
    expect(find.text('Yes, the same'), findsOneWidget);
    await tap(tester, find.text('No, it is different'));
    await tap(tester, find.text('Remove and start again'));
    expect(pageStack(router), ['/', '/channels/join']);
    expect(
      (await tester.runAsync(() => db.select(db.channels).get()))!,
      isEmpty,
    );
    await end(tester);
  });

  testWidgets('a failed comparison offers to remove or to leave', (
    tester,
  ) async {
    await start(tester);
    pairing.view = const PairingFailed();
    await open(tester);
    expect(find.text('The words could not be compared'), findsOneWidget);
    expect(find.text('Remove and start again'), findsOneWidget);
    expect(find.byType(OutlinedButton), findsNWidgets(2));
    await tap(tester, find.text('Go to my chats'));
    expect(pageStack(router), ['/']);
    await end(tester);
  });

  testWidgets('the menu of a chat leads to the words and back', (tester) async {
    await start(tester);
    unawaited(router.push('/chat/mia'));
    await settle(tester);
    await tap(tester, find.byTooltip('More'));
    await tap(tester, find.text('Compare words'));
    expect(find.text('Code scanned'), findsOneWidget);
    await tap(tester, find.byTooltip('Back'));
    expect(pageStack(router), ['/', '/chat/mia']);

    pairing.show(const PairingNone());
    await settle(tester);
    await tap(tester, find.byTooltip('More'));
    expect(find.text('Change name'), findsOneWidget);
    expect(find.text('Compare words'), findsNothing);
    await end(tester);
  });

  Future<void> useCode(WidgetTester tester) async {
    final code = (await tester.runAsync(
      () => (db.select(
        db.channels,
      )..where((t) => t.openCode.equals(true))).getSingle(),
    ))!;
    await tester.runAsync(
      () =>
          (db.update(db.channels)
                ..where((t) => t.conversationId.equals(code.conversationId)))
              .write(const ChannelsCompanion(counterpartOhId: Value('00'))),
    );
    await settle(tester);
  }

  testWidgets('the code page goes on to the words once the code is used', (
    tester,
  ) async {
    await start(tester);
    unawaited(router.push('/channels/create'));
    await settle(tester);
    await useCode(tester);
    expect(pageStack(router), hasLength(2));
    expect(pageStack(router).last, endsWith('/words'));
    await end(tester);
  });

  testWidgets('a used code does not open the words over another page', (
    tester,
  ) async {
    await start(tester);
    unawaited(router.push('/channels/create'));
    await settle(tester);
    unawaited(router.push('/settings'));
    await settle(tester);
    await useCode(tester);
    expect(pageStack(router), ['/', '/channels/create', '/settings']);
    await end(tester);
  });

  testWidgets('a used code does not open the words while scanning', (
    tester,
  ) async {
    await start(tester);
    unawaited(router.push('/channels/create'));
    await settle(tester);
    await tap(tester, find.text('Scan'));
    await useCode(tester);
    expect(pageStack(router), ['/', '/channels/create']);
    await tap(tester, find.text('My code'));
    expect(find.text('Who scanned your code?'), findsOneWidget);
    await end(tester);
  });

  test('all text is readable over the brightest light', () {
    // No light is brighter than white.
    final under = Color.alphaBlend(PairingColors.veil, Colors.white);
    double contrast(Color a, Color b) {
      final x = a.computeLuminance(), y = b.computeLuminance();
      return ((x > y ? x : y) + 0.05) / ((x > y ? y : x) + 0.05);
    }

    for (final color in [PairingColors.text, PairingColors.soft]) {
      expect(contrast(color, under), greaterThan(4.5));
      expect(contrast(color, PairingColors.red), greaterThan(4.5));
    }
    for (final ink in [PairingColors.ink, PairingColors.red]) {
      expect(contrast(ink, PairingColors.text), greaterThan(4.5));
    }
  });
}
