import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/message_lifecycle.dart';
import 'package:redpanda/domain/message_way.dart';
import 'package:redpanda/domain/waiting_text.dart';
import 'package:redpanda/domain/way_view.dart';
import 'package:redpanda/screens/chat/delivery_sheet.dart';
import 'package:redpanda/screens/chat/way/way_lines.dart';
import 'package:redpanda/screens/pairing/words_screen.dart';
import 'package:redpanda/services/pairing_service.dart';
import 'package:redpanda/services/sign_service.dart';
import 'package:redpanda/shared/app_theme.dart';
import 'package:redpanda/shared/providers.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/test_database.dart';
import '../helpers/way_world.dart';

class _Receipts extends SignSwitchesNotifier {
  @override
  SignSwitches? build() => (readReceipts: true, showOnline: false);
}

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
    bool retry = true,
    bool receipts = false,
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
                retry: retry,
                waiting: (row) =>
                    waiting ??
                    waitingText(
                      row,
                      now: DateTime.now(),
                      connected: true,
                      contact: 'Mia',
                    ),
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
          if (receipts) signSwitchesProvider.overrideWith(_Receipts.new),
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
        handedOverAt: Value(
          DateTime.now().millisecondsSinceEpoch -
              AttemptWay.overdueAfter.inMilliseconds +
              300,
        ),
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

  testWidgets('a state which is reached never reads "Not yet"', (tester) async {
    await seedWay(
      db,
      copies: [Copy.stored],
      status: MessageStatus.routed,
      read: false,
    );
    await (db.update(
      db.messages,
    )).write(const MessagesCompanion(routedAt: Value(null)));
    Future<void> look({required bool read}) async {
      await open(tester, await db.select(db.messages).getSingle(), read: read);
    }

    // In the mailbox at a time which is not known.
    await look(read: false);
    expect(find.text('In mailbox'), findsOneWidget);
    expect(find.text('Not yet'), findsOneWidget); // Delivered
    await close(tester);

    // Read before the confirmation is here: "delivered" is part of it.
    await look(read: true);
    expect(find.text('Read'), findsWidgets);
    expect(find.text('Delivered'), findsNothing);
    expect(find.text('Not yet'), findsNothing);
    await close(tester);

    await (db.update(
      db.messages,
    )).write(const MessagesCompanion(status: Value(MessageStatus.delivered)));
    await look(read: true);
    expect(find.text('Delivered'), findsOneWidget);
    expect(find.text('Not yet'), findsNothing);
    await close(tester);
  });

  testWidgets('a receipt line crosses no other mailbox', (tester) async {
    for (final copies in [
      [Copy.silent, Copy.stored],
      [Copy.silent, Copy.full, Copy.stored],
    ]) {
      await db.delete(db.messageWays).go();
      await db.delete(db.messages).go();
      await db.delete(db.channels).go();
      await open(
        tester,
        await seedWay(db, copies: copies, read: false),
        width: 800,
        read: false,
      );
      final area = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is WayLinesPainter,
      );
      final canvas = TestRecordingCanvas();
      (tester.widget<CustomPaint>(area).painter! as WayLinesPainter).paint(
        canvas,
        tester.getSize(area),
      );
      // The dots of the receipts.
      final dots = [
        for (final call in canvas.invocations)
          // Only they are of the full soft colour and thicker than the rest.
          if (call.invocation.memberName == #drawPath &&
              (call.invocation.positionalArguments[1] as Paint).strokeWidth >
                  1.7 &&
              (call.invocation.positionalArguments[1] as Paint).color
                      .toARGB32() ==
                  AppColors.light.soft.toARGB32())
            (call.invocation.positionalArguments[0] as Path).getBounds().center,
      ];
      expect(dots, isNotEmpty);
      final origin = tester.getTopLeft(area);
      for (var i = 1; i < copies.length; i++) {
        final other = tester
            .getRect(
              find
                  .ancestor(
                    of: find.text('Mailbox $i'),
                    matching: find.byType(Container),
                  )
                  .first,
            )
            .shift(-origin);
        expect(dots.where(other.contains), isEmpty, reason: 'Mailbox $i');
      }
      await close(tester);
    }
  });

  testWidgets('the words under the picture follow the message', (tester) async {
    final message = await seedWay(
      db,
      copies: [Copy.unanswered],
      status: MessageStatus.sent,
      read: false,
      written: DateTime.now().subtract(const Duration(minutes: 5)),
    );
    // Opened where the chat offers no retry.
    await open(tester, message, read: false, retry: false);
    await (db.update(db.messages)).write(
      MessagesCompanion(
        status: const Value(MessageStatus.pending),
        retryCount: const Value(1),
        lastRetryAt: Value(DateTime.now()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Not sent yet, trying again'), findsOneWidget);
    expect(find.text('Could not be delivered'), findsNothing);
    expect(find.text('Send again now'), findsOneWidget);
    await close(tester);
  });

  testWidgets('without a read receipt it does not say "not yet"', (
    tester,
  ) async {
    await open(
      tester,
      await seedWay(db, copies: [Copy.stored], read: false),
      read: false,
      receipts: true,
    );
    expect(find.text('No read receipt'), findsOneWidget);
    await close(tester);
  });

  testWidgets('the targets are large enough and the callout closes', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await open(
      tester,
      await seedWay(db, copies: [Copy.stored]),
      compared: false,
    );
    final words = find.ancestor(
      of: find.text('Not compared yet'),
      matching: find.byType(ConstrainedBox),
    );
    expect(tester.getSize(words.first).height, greaterThanOrEqualTo(48));
    await tap(tester, find.text('Push'));
    expect(
      tester.getSemantics(find.byKey(const Key('way-callout'))),
      matchesSemantics(
        label: 'Push\n${pushCallout.text}',
        isButton: true,
        isLiveRegion: true,
        hasTapAction: true,
        onTapHint: 'close',
      ),
    );
    handle.dispose();
    await close(tester);
  });

  testWidgets('no line claims a hand-over which is not known', (tester) async {
    final message = await seedWay(db, copies: [Copy.stored], read: false);
    await (db.update(
      db.messageWays,
    )).write(const MessageWaysCompanion(entryId: Value(null)));
    await open(tester, message, read: false, width: 800);
    final area = find.byWidgetPredicate(
      (w) => w is CustomPaint && w.painter is WayLinesPainter,
    );
    final painter =
        tester.widget<CustomPaint>(area).painter! as WayLinesPainter;
    // One from each station to the next, one to the mailbox, one to Mia.
    expect(
      painter.lines.where(
        (l) => l.shape == LineShape.up || l.shape == LineShape.fan,
      ),
      hasLength(4),
    );
    await close(tester);
  });

  testWidgets('a copy which asked for no receipt is not an outage', (
    tester,
  ) async {
    await open(
      tester,
      await seedWay(
        db,
        copies: [Copy.stored, Copy.notAsked, Copy.notAsked],
        status: MessageStatus.routed,
        read: false,
      ),
      read: false,
      width: 800,
    );
    expect(find.text('Sent'), findsNWidgets(2));
    expect(find.text('No receipt'), findsNothing);
    expect(find.textContaining('No receipt from'), findsNothing);
    expect(find.text('In the mailbox.'), findsOneWidget);
    await tap(tester, find.text('Mailbox 2'));
    expect(
      find.textContaining(
        'This copy asked for no receipt, so nothing is known about it.',
      ),
      findsOneWidget,
    );
    await close(tester);
  });

  testWidgets('a pick-up of a copy which asked for no receipt', (tester) async {
    await open(
      tester,
      await seedWay(db, copies: [Copy.stored, Copy.notAskedPickedUp]),
      width: 800,
    );
    expect(find.textContaining('Picked up '), findsOneWidget);
    expect(find.textContaining('Stored '), findsOneWidget); // the first copy
    expect(find.textContaining('to here'), findsNothing);
    expect(find.text('Delivered.'), findsNothing);
    expect(find.text('Read.'), findsOneWidget);
    await tap(tester, find.text('Mailbox 2'));
    final bubble = find.descendant(
      of: find.byKey(const Key('way-callout')),
      matching: find.textContaining('receipt'),
    );
    expect(bubble, findsNothing);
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
