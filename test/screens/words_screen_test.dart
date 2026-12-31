import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/repositories/channel_repository.dart';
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

  /// Holds back the saving of "Yes".
  Completer<void>? saving;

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
  Future<void> confirmCompared(String conversationId) async {
    await saving?.future;
    confirmed.add(conversationId);
  }
}

/// Holds back the removal of a chat.
class _Client extends FakeRedPandaClient {
  Completer<void>? removing;

  @override
  Future<void> removeChannel(String channelId) async {
    await removing?.future;
    await super.removeChannel(channelId);
  }
}

final _words = PairingWords(
  const ['river', 'lamp', 'winter', 'stone'],
  Uint8List(16),
  compared: false,
);

void main() {
  late AppDatabase db;
  late _Client client;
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
    AuroraSky.load = (_) async => throw StateError('not in this test');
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
    client = _Client();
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

  Future<void> nameArrives(WidgetTester tester) async {
    await tester.runAsync(
      () => container
          .read(channelRepositoryProvider)
          .takeContactName('mia', 'Nora'),
    );
    await settle(tester);
  }

  testWidgets('a name which has arrived is shown and not asked for', (
    tester,
  ) async {
    await start(tester, label: 'New contact', creator: true);
    pairing.view = _words;
    await open(tester);
    await nameArrives(tester);
    expect(find.text('You and Nora are connected'), findsOneWidget);
    expect(
      find.text('Does Nora see the same light and these words?'),
      findsOneWidget,
    );
    await tap(tester, find.text('Yes, the same'));
    expect(find.text('Who scanned your code?'), findsNothing);
    expect(pageStack(router), ['/', '/chat/mia']);
    await end(tester);
  });

  testWidgets('a name which arrives while it is asked for is taken', (
    tester,
  ) async {
    await start(tester, label: 'New contact', creator: true);
    pairing.view = _words;
    await open(tester);
    await tap(tester, find.text('Yes, the same'));
    expect(find.text('Who scanned your code?'), findsOneWidget);
    await nameArrives(tester);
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
    expect(find.text('Remove Mia?'), findsOneWidget);
    await tap(tester, find.text('Cancel'));
    expect(find.text('Do not write anything yet'), findsOneWidget);
    expect(
      (await tester.runAsync(() => db.select(db.channels).get()))!,
      hasLength(1),
    );
    await tap(tester, find.text('Remove and start again'));
    await tap(tester, find.text('Remove'));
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
    // the words bring the name with them
    expect(find.text('Who scanned your code?'), findsNothing);
    expect(pageStack(router).last, endsWith('/words'));
    await end(tester);
  });

  for (final second in ['No, it is different', 'Yes, the same']) {
    testWidgets('a second tap at the place of "$second" does nothing', (
      tester,
    ) async {
      await start(tester);
      pairing.view = _words;
      await open(tester);
      final first = tester.getCenter(find.text('No, it is different'));
      final next = tester.getCenter(find.text(second));
      await tester.tapAt(first);
      await tester.pump(const Duration(milliseconds: 100));
      // There is a button of the red page under the finger now.
      expect(
        find
            .byType(OutlinedButton)
            .evaluate()
            .any((e) => tester.getRect(find.byWidget(e.widget)).contains(next)),
        isTrue,
      );
      await tester.tapAt(next);
      await settle(tester);
      expect(find.text('Do not write anything yet'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        (await tester.runAsync(() => db.select(db.channels).get()))!,
        hasLength(1),
      );
      await end(tester);
    });
  }

  testWidgets('while "Yes" is saved, "No" does nothing', (tester) async {
    await start(tester);
    pairing
      ..view = _words
      ..saving = Completer<void>();
    await open(tester);
    await tap(tester, find.text('Yes, the same'));
    await tap(tester, find.text('No, it is different'));
    expect(find.text('Do not write anything yet'), findsNothing);
    pairing.saving!.complete();
    await settle(tester);
    expect(pageStack(router), ['/', '/chat/mia']);
    await end(tester);
  });

  for (final system in [false, true]) {
    testWidgets('leaving while removing opens nothing later '
        '(${system ? 'system back' : 'button'})', (tester) async {
      await start(tester);
      pairing.view = const PairingFailed();
      unawaited(router.push('/chat/mia'));
      await settle(tester);
      await open(tester);
      client.removing = Completer<void>();
      await tap(tester, find.text('Remove and start again'));
      await tap(tester, find.text('Remove'));
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      for (final button in tester.widgetList<OutlinedButton>(
        find.byType(OutlinedButton),
      )) {
        expect(button.onPressed, isNull);
      }
      if (system) {
        await tester.binding.handlePopRoute();
        await settle(tester);
      } else {
        await tap(tester, find.byTooltip('Back'));
      }
      client.removing!.complete();
      await settle(tester);
      expect(pageStack(router), ['/']);
      await end(tester);
    });
  }

  testWidgets('the words lie on the veil, the sky stands still when covered', (
    tester,
  ) async {
    await start(tester);
    pairing.view = _words;
    await open(tester);
    // The light takes two seconds to rise.
    await tester.pump(const Duration(seconds: 3));
    await settle(tester);
    final words = find.byKey(const Key('pairing-words'));
    expect(
      find.ancestor(
        of: words,
        matching: find.byWidgetPredicate(
          (w) => w is ColoredBox && w.color == PairingColors.veil,
        ),
      ),
      findsOneWidget,
    );
    expect(tester.binding.transientCallbackCount, 1);
    unawaited(
      showDialog<void>(
        context: tester.element(words),
        builder: (_) => const AlertDialog(title: Text('over it')),
      ),
    );
    await settle(tester);
    expect(tester.binding.transientCallbackCount, 0);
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
