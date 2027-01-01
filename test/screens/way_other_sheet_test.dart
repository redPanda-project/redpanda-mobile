import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/domain/message_lifecycle.dart';
import 'package:redpanda/domain/way_view.dart';
import 'package:redpanda/repositories/picture_repository.dart';
import 'package:redpanda/screens/chat/delivery_sheet.dart';
import 'package:redpanda/screens/chat/picture_box.dart' show shownState;
import 'package:redpanda/screens/pairing/words_screen.dart';
import 'package:redpanda/services/pairing_service.dart';
import 'package:redpanda/shared/app_theme.dart';
import 'package:redpanda/shared/providers.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/test_database.dart';
import '../helpers/way_world.dart';

/// The sheet of the other messages: photos, groups and received ones.
void main() {
  late AppDatabase db;

  setUp(() => db = createTestDatabase());
  tearDown(() => db.close());

  Future<void> open(
    WidgetTester tester,
    Message message, {
    bool photoLost = false,
    double width = 390,
    double scale = 1,
  }) async {
    tester.view
      ..physicalSize = Size(width, 1600)
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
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
                compared: true,
              ),
            ),
          ),
        ],
        child: MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showDeliveryDetails(
                  context,
                  message,
                  isOut: false,
                  photoLost: photoLost,
                  waiting: (_) => null,
                  onRetry: () {},
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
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

  Future<Message> photo(
    int state, {
    int pieces = 12,
    List<Copy> copies = const [Copy.stored, Copy.pickedUp],
  }) => seedWay(
    db,
    copies: copies,
    type: MessageType.picture,
    photoState: state,
    pieces: pieces,
    text: '',
    read: false,
  );

  /// No server of the ways is named anywhere.
  void expectNoServers() {
    for (var n = 1; n <= 16; n++) {
      expect(find.textContaining(nodeName(nodeHex(n))), findsNothing);
    }
  }

  testWidgets('a photo shows its mailboxes and pieces, no servers', (
    tester,
  ) async {
    await open(tester, await photo(SendState.complete));

    expect(find.text('Mailbox 1'), findsOneWidget);
    expect(find.text('Mailbox 2'), findsOneWidget);
    expect(find.text('Photo'), findsOneWidget);
    expect(
      find.text('The photo itself travels separately, in 12 pieces.'),
      findsOneWidget,
    );
    expect(find.text('Delivered.'), findsOneWidget);
    expectNoServers();

    await tap(tester, find.text('Mailbox 2'));
    expect(find.byKey(const Key('way-callout')), findsOneWidget);
    expect(find.textContaining('node '), findsNothing);
    expect(find.text('Seen from this phone'), findsNothing);
    expectNoServers();
    await close(tester);
  });

  testWidgets('a photo which is not complete does not read delivered', (
    tester,
  ) async {
    final message = await photo(SendState.sending, pieces: 1);
    // As the chat hands it over.
    await open(
      tester,
      shownState(message, await db.select(db.pictures).getSingle()),
    );

    expect(find.text('Photo not complete.'), findsOneWidget);
    expect(find.text('In the mailbox.'), findsNothing);
    expect(find.text('Delivered.'), findsNothing);
    expect(find.text('Photo not complete'), findsOneWidget);
    expect(
      find.text('The photo itself travels separately, in 1 piece.'),
      findsOneWidget,
    );

    await tap(tester, find.text('Photo not complete'));
    expect(
      find.text("Mia's phone confirmed the message, not the whole photo."),
      findsOneWidget,
    );
    await close(tester);
  });

  testWidgets('a photo which was not delivered says so', (tester) async {
    final message = await photo(SendState.failed);
    await open(
      tester,
      message.copyWith(status: MessageStatus.failed),
      photoLost: true,
    );

    expect(find.text('Photo not delivered.'), findsOneWidget);
    expect(find.text('Delivered'), findsNothing);
    expect(find.text('Read'), findsNothing);
    expect(find.text('Not yet'), findsNothing);
    await tap(tester, find.text('Photo not delivered'));
    expect(find.textContaining('confirmed the message'), findsOneWidget);
    await close(tester);
  });

  for (final (name, status) in [
    ('failed', MessageStatus.failed),
    ('routed', MessageStatus.routed),
    ('sent', MessageStatus.sent),
  ]) {
    testWidgets('a lost photo whose message is $name claims no confirmation', (
      tester,
    ) async {
      final message = await seedWay(
        db,
        copies: const [Copy.silent],
        type: MessageType.picture,
        photoState: SendState.failed,
        status: status,
        read: false,
      );
      await open(tester, message);

      expect(
        find.text('In mailbox'),
        status == MessageStatus.routed ? findsOneWidget : findsNothing,
      );
      await tap(tester, find.text('Photo not delivered'));
      expect(find.text('No receipt from Mia yet.'), findsOneWidget);
      expect(find.textContaining('confirmed the message'), findsNothing);
      await close(tester);
    });
  }

  testWidgets('a photo whose message is in the mailbox says only that', (
    tester,
  ) async {
    final message = await seedWay(
      db,
      copies: const [Copy.stored],
      type: MessageType.picture,
      photoState: SendState.sending,
      status: MessageStatus.routed,
      read: false,
    );
    await open(tester, message);

    expect(find.text('Its message is in the mailbox.'), findsOneWidget);
    expect(find.textContaining('The servers are not shown.'), findsOneWidget);
    await close(tester);
  });

  testWidgets('a group message lists its members and what is known', (
    tester,
  ) async {
    final message = await seedGroupMessage(db);
    await open(tester, message);

    expect(find.text('Recipients'), findsOneWidget);
    for (final name in ['Mia', 'Ben', 'Nora']) {
      expect(find.text(name), findsOneWidget);
    }
    expect(find.text('Tom'), findsNothing);
    expect(find.text('Delivered'), findsOneWidget);
    expect(find.text('In their mailbox'), findsOneWidget);
    expect(find.text('Not confirmed'), findsOneWidget);

    await tap(tester, find.text('Ben'));
    expect(find.byKey(const Key('way-callout')), findsOneWidget);
    expect(find.text('Confirmed'), findsOneWidget);
    expect(
      find.textContaining('is not kept for group messages'),
      findsOneWidget,
    );

    // A confirmation which comes while it is open.
    await (db.update(db.messageReceipts)
          ..where((t) => t.memberId.equals('ben')))
        .write(const MessageReceiptsCompanion(delivered: Value(true)));
    await tester.pumpAndSettle();
    expect(find.text('Delivered'), findsNWidgets(3));

    // What stands above the members follows too.
    await (db.update(db.messages)..where((t) => t.id.equals(message.id))).write(
      const MessagesCompanion(status: Value(MessageStatus.delivered)),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Handed to the network'), findsNothing);
    expect(find.text('Delivered'), findsNWidgets(4));

    await tap(tester, find.byKey(const Key('way-callout')));
    expect(find.byKey(const Key('way-callout')), findsNothing);
    await close(tester);
  });

  testWidgets('a pick-up whose time had to be bounded has none', (
    tester,
  ) async {
    final message = await seedWay(
      db,
      copies: const [Copy.pickedUp, Copy.stored],
      read: false,
    );
    // Bounded to before the mailbox says it stored the copy.
    await (db.update(db.messageWays)..where((t) => t.way.equals(0))).write(
      MessageWaysCompanion(
        pickedUpAt: Value(wayWritten.millisecondsSinceEpoch + 1000),
        pickedUpBounded: const Value(true),
      ),
    );
    await open(tester, message);

    expect(find.text('2 s to here'), findsOneWidget);
    expect(find.textContaining('waited'), findsNothing);
    expect(find.text('Picked up'), findsOneWidget);
    expect(find.textContaining(RegExp(r'Picked up.+\d')), findsNothing);
    // The stored time of both mailboxes.
    expect(find.textContaining(RegExp(r'^Stored.+2:05')), findsNWidgets(2));

    await tap(tester, find.text('Mailbox 1'));
    expect(find.text('Picked up by Mia'), findsNothing);
    expect(find.text('Stored'), findsOneWidget);
    expect(find.text('State'), findsOneWidget);
    await close(tester);
  });

  testWidgets('no mailbox row where no mailbox confirmed it', (tester) async {
    final message = await seedGroupMessage(db);
    await (db.update(db.messageReceipts)
          ..where((t) => t.memberId.equals('mia')))
        .write(const MessageReceiptsCompanion(routed: Value(false)));
    await open(tester, message);
    final handle = tester.ensureSemantics();
    Matcher row({required bool expanded}) => isSemantics(
      isButton: true,
      hasExpandedState: true,
      isExpanded: expanded,
    );
    expect(tester.getSemantics(find.text('Mia')), row(expanded: false));

    await tap(tester, find.text('Mia'));

    expect(find.byKey(const Key('way-callout')), findsOneWidget);
    // Only Ben's line says it.
    expect(find.text('In their mailbox'), findsOneWidget);
    expect(tester.getSemantics(find.text('Mia').first), row(expanded: true));
    handle.dispose();
    await close(tester);
  });

  testWidgets('a received message says that its way is not known', (
    tester,
  ) async {
    await open(tester, await seedReceived(db));

    expect(find.text('Sent'), findsOneWidget);
    expect(
      find.text('Which way it took to reach this phone is not known here.'),
      findsOneWidget,
    );
    expect(find.text('Recipients'), findsNothing);
    expect(find.text('Mailbox'), findsNothing);
    await close(tester);
  });

  for (final width in [320.0, 390.0]) {
    testWidgets('nothing overflows with large text at $width', (tester) async {
      await open(tester, await seedGroupMessage(db), width: width, scale: 2);
      await tap(tester, find.text('Nora'));
      expect(tester.takeException(), isNull);
      await close(tester);
    });
  }
}
