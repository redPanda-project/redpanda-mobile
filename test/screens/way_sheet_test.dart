import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/message_lifecycle.dart';
import 'package:redpanda/screens/chat/delivery_sheet.dart';
import 'package:redpanda/screens/pairing/words_screen.dart';
import 'package:redpanda/services/pairing_service.dart';
import 'package:redpanda/shared/app_theme.dart';
import 'package:redpanda/shared/providers.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/test_database.dart';
import '../helpers/way_world.dart';

void main() {
  late AppDatabase db;
  var retried = 0;

  setUp(() {
    db = createTestDatabase();
    retried = 0;
  });
  tearDown(() => db.close());

  /// Opens the sheet of [message] on a screen of [width].
  Future<void> open(
    WidgetTester tester,
    Message message, {
    double width = 390,
    double height = 1600,
    double scale = 1,
    Brightness brightness = Brightness.light,
    bool compared = true,
    bool read = true,
    String? waiting,
    bool still = false,
    bool settle = true,
  }) async {
    tester.view
      ..physicalSize = Size(width, height)
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, _) => Scaffold(
            body: TextButton(
              onPressed: () => showDeliveryDetails(
                context,
                message,
                isOut: false,
                read: read,
                waiting: waiting,
                onRetry: () => retried++,
              ),
              child: const Text('open'),
            ),
          ),
        ),
        GoRoute(
          path: '/channels/:id/words',
          builder: (context, _) => const Scaffold(body: Text('words page')),
        ),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dbProvider.overrideWithValue(db),
          redPandaClientProvider.overrideWithValue(FakeRedPandaClient()),
          peerStatsSnapshotProvider.overrideWith(
            (ref) => Stream.value(waySnapshot()),
          ),
          pairingViewProvider.overrideWith(
            (ref, id) => Stream.value(
              PairingWords(
                const ['river', 'lamp', 'winter', 'stone'],
                Uint8List(16),
                compared: compared,
              ),
            ),
          ),
        ],
        child: MaterialApp.router(
          theme: buildAppTheme(brightness),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: still),
            child: child!,
          ),
          routerConfig: router,
        ),
      ),
    );
    await tester.tap(find.text('open'));
    if (settle) await tester.pumpAndSettle();
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  const three = [Copy.stored, Copy.pickedUp, Copy.silent];

  for (final copies in [1, 2, 3]) {
    testWidgets('$copies ways have $copies columns', (tester) async {
      await open(tester, await seedWay(db, copies: three.sublist(0, copies)));
      expect(find.byIcon(Icons.mail_outline), findsNWidgets(copies));
      expect(find.byIcon(Icons.dns_outlined), findsNWidgets(copies * 4));
      expect(find.text('Written'), findsNothing);
      await close(tester);
    });
  }

  testWidgets('without stored ways the lines of times stay', (tester) async {
    final message = await seedWay(db, copies: [Copy.stored]);
    await db.delete(db.messageWays).go();
    await open(tester, message);
    expect(find.text('Written'), findsOneWidget);
    expect(find.byIcon(Icons.mail_outline), findsNothing);
    await close(tester);
  });

  testWidgets('what each part says', (tester) async {
    await open(tester, await seedWay(db, copies: three));
    Finder inBubble(String text) => find.descendant(
      of: find.byKey(const Key('way-callout')),
      matching: find.textContaining(text),
    );

    await tap(tester, find.text('Mailbox 2'));
    expect(inBubble('Picked up by Mia'), findsOneWidget);
    expect(inBubble('This server says it stored it.'), findsOneWidget);
    await tap(tester, find.text('Mailbox 2'));
    expect(find.byKey(const Key('way-callout')), findsNothing);

    // The entry of the first way.
    await tap(tester, find.byIcon(Icons.dns_outlined).at(3));
    expect(inBubble('Entry, node '), findsOneWidget);
    expect(inBubble('Answers in'), findsOneWidget);
    await tap(tester, find.byKey(const Key('way-callout')));

    await tap(tester, find.text('Push'));
    expect(inBubble('never what or from whom'), findsOneWidget);
    await tap(tester, find.text('Mia'));
    expect(inBubble('Yours does not know it.'), findsOneWidget);
    await close(tester);
  });

  testWidgets('words not compared lead to the words', (tester) async {
    await open(
      tester,
      await seedWay(db, copies: [Copy.stored]),
      compared: false,
    );
    await tap(tester, find.text('Not compared yet'));
    expect(find.text('words page'), findsOneWidget);
    await close(tester);
  });

  testWidgets('a receipt which arrives is shown while open', (tester) async {
    final message = await seedWay(
      db,
      copies: [Copy.unanswered],
      status: MessageStatus.sent,
      read: false,
      written: DateTime.now(),
    );
    await open(tester, message, read: false);
    expect(find.text('Waiting'), findsOneWidget);
    expect(find.text('On its way.'), findsOneWidget);

    await (db.update(db.messageWays)).write(
      MessageWaysCompanion(
        status: const Value(0),
        serverTimeMs: Value(DateTime.now().millisecondsSinceEpoch),
        answeredAt: Value(DateTime.now().millisecondsSinceEpoch),
      ),
    );
    await (db.update(db.messages)).write(
      MessagesCompanion(
        status: const Value(MessageStatus.routed),
        routedAt: Value(DateTime.now()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Waiting'), findsNothing);
    expect(find.textContaining('Stored '), findsOneWidget);
    expect(find.text('In the mailbox.'), findsOneWidget);
    await close(tester);
  });

  testWidgets('the missing receipt is said once its time has passed', (
    tester,
  ) async {
    final message = await seedWay(
      db,
      copies: [Copy.unanswered],
      status: MessageStatus.sent,
      read: false,
      written: DateTime.now(),
    );
    await open(tester, message, read: false);
    expect(find.text('Waiting'), findsOneWidget);
    // The sheet reads the real clock, its timer runs in the time of the test.
    await (db.update(db.messageWays)).write(
      MessageWaysCompanion(
        handedOverAt: Value(DateTime.now().millisecondsSinceEpoch - 99700),
      ),
    );
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 700)),
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('No receipt'), findsOneWidget);
    await close(tester);
  });

  testWidgets('what the sheet says in trouble stays below', (tester) async {
    final message = await seedWay(
      db,
      copies: [Copy.silent],
      status: MessageStatus.pending,
      read: false,
    );
    await (db.update(db.messages)).write(
      MessagesCompanion(
        retryCount: const Value(2),
        lastRetryAt: Value(DateTime(2027, 1, 1, 14, 30)),
      ),
    );
    final again = await db.select(db.messages).getSingle();
    await open(tester, again, waiting: 'Waiting for Mia', read: false);
    expect(message.id, again.id);
    expect(find.text('Waiting for Mia'), findsOneWidget);
    expect(find.text('Attempts: 3'), findsOneWidget);
    expect(find.textContaining('Last attempt: '), findsOneWidget);
    expect(find.textContaining('Next automatic attempt: '), findsOneWidget);
    await tap(tester, find.text('Send again now'));
    expect(retried, 1);
    await close(tester);
  });

  testWidgets('a message too large to send says so', (tester) async {
    await seedWay(
      db,
      copies: [Copy.unanswered],
      status: MessageStatus.failed,
      read: false,
    );
    await (db.update(
      db.messages,
    )).write(const MessagesCompanion(retryCount: Value(-1)));
    await open(tester, await db.select(db.messages).getSingle(), read: false);
    expect(find.text('Too large to send'), findsOneWidget);
    await close(tester);
  });

  for (final brightness in Brightness.values) {
    for (final width in [320.0, 390.0, 800.0]) {
      testWidgets('nothing overflows at $width, ${brightness.name}', (
        tester,
      ) async {
        final message = await seedWay(
          db,
          copies: three,
          text: 'See you at two, by the old fountain behind the station',
        );
        for (final scale in [1.0, 1.3, 2.0, 3.1]) {
          await open(
            tester,
            message,
            width: width,
            height: 568,
            scale: scale,
            brightness: brightness,
          );
          expect(tester.takeException(), isNull, reason: 'text $scale');
          await tap(tester, find.text('Mailbox 2'));
          expect(tester.takeException(), isNull, reason: 'text $scale');
          // No two mailboxes lie on each other.
          final cards = [
            for (var i = 1; i <= 3; i++)
              tester.getRect(find.text('Mailbox $i')),
          ];
          for (var i = 0; i < 2; i++) {
            expect(cards[i].overlaps(cards[i + 1]), isFalse);
          }
          await close(tester);
        }
      });
    }
  }

  testWidgets('with large text the ways are below each other', (tester) async {
    final message = await seedWay(db, copies: three);
    // The font of tests is much wider than the one of phones.
    await open(tester, message, width: 800);
    expect(
      tester.getCenter(find.text('Mailbox 1')).dy,
      tester.getCenter(find.text('Mailbox 2')).dy,
    );
    await close(tester);
    await open(tester, message, width: 320, scale: 3.1);
    expect(
      tester.getCenter(find.text('Mailbox 1')).dy,
      lessThan(tester.getCenter(find.text('Mailbox 2')).dy),
    );
    await close(tester);
  });

  testWidgets('read aloud along the way', (tester) async {
    final handle = tester.ensureSemantics();
    await open(tester, await seedWay(db, copies: [Copy.pickedUp]));
    final order = tester.semantics
        .simulatedAccessibilityTraversal()
        .map((node) => node.label)
        .toList();
    int at(String part) => order.indexWhere((label) => label.startsWith(part));
    final places = [
      at('About '),
      at('Your message'),
      at('Mailbox way, entry'),
      at('Mailbox way, station'),
      at('Mailbox, Stored'),
      at('Mia, Read'),
      at('Push, planned'),
    ];
    expect(places, everyElement(isNonNegative));
    expect(places, [...places]..sort());
    handle.dispose();
    await close(tester);
  });

  testWidgets('no motion where motion is reduced', (tester) async {
    await open(
      tester,
      await seedWay(db, copies: three),
      still: true,
      settle: false,
    );
    // The sheet slides in; after that nothing moves.
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byIcon(Icons.mail_outline), findsNWidgets(3));
    expect(tester.binding.hasScheduledFrame, isFalse);
    await close(tester);
  });
}
