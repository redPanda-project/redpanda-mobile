import 'dart:async';
import 'dart:math' show Random, max;

import 'package:drift/drift.dart' show Value;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hex/hex.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/repositories/message_repository.dart';
import 'package:redpanda/screens/chat/chat_screen.dart';
import 'package:redpanda/screens/chat/message_bubble.dart';
import 'package:redpanda/screens/chat/picture_box.dart';
import 'package:redpanda/services/message_sync_service.dart';
import 'package:redpanda/services/outbox_service.dart';
import 'package:redpanda/repositories/chat_state_repository.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda/screens/chat/chat_composer.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/test_database.dart';

/// Records what the chat screen hands to the outbox and swallows the send,
/// so the test can tell "the screen enqueued" from "the screen sent" (T112).
class _RecordingOutbox extends OutboxService {
  _RecordingOutbox(super.messages, super.client, super.groups);

  final List<({String conversationId, MessageBody body})> enqueued = [];

  @override
  Future<int> enqueue({
    required String conversationId,
    required MessageBody body,
  }) async {
    enqueued.add((conversationId: conversationId, body: body));
    return enqueued.length;
  }
}

/// Hands out the stored draft when the test says so.
class _LateDrafts extends ChatStateRepository {
  _LateDrafts(super.db);

  final stored = Completer<String?>();

  @override
  Future<String?> draftOf(String conversationId) => stored.future;
}

void main() {
  late AppDatabase db;
  late FakeRedPandaClient client;

  const conversationUuid = 'channel-1';
  const myUuid = 'me-uuid';

  setUp(() async {
    db = createTestDatabase();
    client = FakeRedPandaClient();

    await db
        .into(db.users)
        .insert(UsersCompanion.insert(uuid: myUuid, username: 'Me'));
    await db
        .into(db.channels)
        .insert(
          ChannelsCompanion.insert(
            conversationId: conversationUuid,
            label: 'Test Channel',
            encryptionKey: HEX.encode(List.generate(32, (i) => i)),
            authPublicKey: HEX.encode(List.generate(32, (i) => i + 1)),
          ),
        );
  });

  tearDown(() async {
    await client.disconnect();
    await db.close();
  });

  Future<void> insertMessage(String content, int status) async {
    await db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            conversationId: conversationUuid,
            content: content,
            timestamp: DateTime.now(),
            status: status,
            type: 0,
          ),
        );
  }

  /// [chatOpen] false replaces the screen while the app, with its providers,
  /// keeps running.
  Widget app({bool chatOpen = true}) {
    return ProviderScope(
      overrides: [
        dbProvider.overrideWithValue(db),
        redPandaClientProvider.overrideWithValue(client),
      ],
      child: MaterialApp(
        home: chatOpen
            ? const ChatScreen(conversationId: conversationUuid)
            : const Scaffold(),
      ),
    );
  }

  // Disposes the widget tree and flushes drift's stream-close timer
  // (StreamQueryStore.markAsClosed schedules a zero-duration timer on
  // dispose, which would otherwise trip the pending-timer check).
  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    // Advance the fake clock so the zero-duration close timer fires.
    await tester.pump(const Duration(milliseconds: 1));
  }

  /// The time beside [label] in the sheet of a message.
  Finder timeOf(String label, Pattern time) => find.descendant(
    of: find.ancestor(of: find.text(label), matching: find.byType(Wrap)),
    matching: find.textContaining(time),
  );

  group('details of an own message', () {
    Future<void> open(
      WidgetTester tester,
      int status, {
      DateTime? routedAt,
      DateTime? deliveredAt,
      int retryCount = 0,
    }) async {
      await db
          .into(db.messages)
          .insert(
            MessagesCompanion.insert(
              conversationId: conversationUuid,
              content: 'hello',
              timestamp: DateTime(2020, 3, 4, 10, 5),
              status: status,
              type: 0,
              direction: const Value(MessageDirection.outgoing),
              routedAt: Value(routedAt),
              deliveredAt: Value(deliveredAt),
              retryCount: Value(retryCount),
            ),
          );
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      await tester.tap(find.text('hello'));
      await tester.pumpAndSettle();
    }

    /// The labels of the sheet, from the top.
    List<String> lines(WidgetTester tester) => [
      for (final wrap in find.byType(Wrap).evaluate())
        (find
                    .descendant(
                      of: find.byWidget(wrap.widget),
                      matching: find.byType(Text),
                    )
                    .evaluate()
                    .first
                    .widget
                as Text)
            .data!,
    ];

    testWidgets('each state has its time, read aloud together', (tester) async {
      final handle = tester.ensureSemantics();
      await open(
        tester,
        MessageStatus.delivered,
        routedAt: DateTime(2020, 3, 4, 10, 6),
        deliveredAt: DateTime(2020, 3, 5, 11, 7),
        retryCount: 2,
      );
      expect(lines(tester), ['Written', 'In the mailbox', 'Delivered']);
      expect(timeOf('Written', RegExp('10:05')), findsOneWidget);
      expect(timeOf('In the mailbox', RegExp('10:06')), findsOneWidget);
      expect(timeOf('Delivered', RegExp('11:07')), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp(r'^Delivered\n.*11:07')),
        findsOneWidget,
      );
      // It is no longer on its way.
      expect(find.textContaining('Attempts'), findsNothing);
      handle.dispose();
      await unmount(tester);
    });

    testWidgets('a state skipped on the way is left out', (tester) async {
      await open(
        tester,
        MessageStatus.delivered,
        deliveredAt: DateTime(2020, 3, 4, 10, 7),
      );
      expect(lines(tester), ['Written', 'Delivered']);
      await unmount(tester);
    });

    testWidgets('a state whose time is not known stands without one', (
      tester,
    ) async {
      await open(tester, MessageStatus.delivered);
      expect(lines(tester), ['Written', 'Delivered']);
      expect(timeOf('Delivered', RegExp(r'\d')), findsNothing);
      await unmount(tester);
    });

    testWidgets('in the mailbox it is still on its way', (tester) async {
      await open(tester, MessageStatus.routed, retryCount: 2);
      expect(lines(tester), ['Written', 'In the mailbox']);
      expect(find.text('Attempts: 3'), findsOneWidget);
      await unmount(tester);
    });
  });

  group('details of a message', () {
    Future<void> open(
      WidgetTester tester, {
      required int direction,
      DateTime? arrivedAt,
    }) async {
      await db
          .into(db.messages)
          .insert(
            MessagesCompanion.insert(
              conversationId: conversationUuid,
              content: 'hello',
              timestamp: DateTime(2020, 3, 4, 10, 5),
              status: MessageStatus.received,
              type: 0,
              direction: Value(direction),
              arrivedAt: Value(arrivedAt),
            ),
          );
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      await tester.tap(find.text('hello'));
      await tester.pumpAndSettle();
    }

    testWidgets('an incoming one says when it was sent and arrived', (
      tester,
    ) async {
      await open(
        tester,
        direction: MessageDirection.incoming,
        arrivedAt: DateTime(2020, 3, 6, 18, 30),
      );
      expect(timeOf('Sent', RegExp('10:05')), findsOneWidget);
      expect(timeOf('Arrived', RegExp('6:30')), findsOneWidget);
      expect(find.text('Send again now'), findsNothing);
      await unmount(tester);
    });

    testWidgets('without an arrival time nothing is said about it', (
      tester,
    ) async {
      await open(tester, direction: MessageDirection.incoming);
      expect(find.text('Sent'), findsOneWidget);
      expect(find.text('Arrived'), findsNothing);
      await unmount(tester);
    });
  });

  for (final inset in [0.0, 34.0]) {
    testWidgets('the newest message keeps clear of the composer with a bottom '
        'inset of $inset', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.padding = FakeViewPadding(bottom: inset);
      tester.view.viewPadding = FakeViewPadding(bottom: inset);
      addTearDown(tester.view.reset);
      await insertMessage('newest', MessageStatus.delivered);

      await tester.pumpWidget(app());
      await tester.pump();

      final bubble = find.ancestor(
        of: find.text('newest'),
        matching: find.byType(GestureDetector),
      );
      final composer = find.byType(ChatComposer);
      expect(
        tester.getTopLeft(composer).dy - tester.getBottomLeft(bubble.first).dy,
        inInclusiveRange(4, 24),
      );
      expect(
        tester.view.physicalSize.height - tester.getBottomLeft(composer).dy,
        max(inset, 8),
      );

      // The keyboard takes the place of the home indicator.
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      tester.view.padding = FakeViewPadding.zero;
      await tester.pump();
      expect(
        tester.view.physicalSize.height - tester.getBottomLeft(composer).dy,
        308,
      );

      await unmount(tester);
    });
  }

  group('drafts', () {
    Future<void> reopen(WidgetTester tester) async {
      await tester.pumpWidget(app(chatOpen: false));
      await tester.pump();
      await tester.pumpWidget(app());
      await tester.pump();
    }

    testWidgets('the typed text is back when the chat is opened again', (
      tester,
    ) async {
      await tester.pumpWidget(app());
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'half a sentence');

      await reopen(tester);

      expect(find.text('half a sentence'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('sending clears the draft', (tester) async {
      await tester.pumpWidget(app());
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'sent text');
      await tester.tap(find.byTooltip('Send'));
      await tester.pump();

      await reopen(tester);

      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
      await unmount(tester);
    });

    Future<String?> stored(WidgetTester tester) =>
        ChatStateRepository(db).draftOf(conversationUuid);

    testWidgets('the draft is stored after a pause and survives a restart', (
      tester,
    ) async {
      await tester.pumpWidget(app());
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'half a sentence');
      expect(await stored(tester), isNull);
      await tester.pump(const Duration(milliseconds: 600));
      expect(await stored(tester), 'half a sentence');

      await unmount(tester);
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(find.text('half a sentence'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a sent text leaves no stored draft behind', (tester) async {
      await tester.pumpWidget(app());
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'gone');
      await tester.pump(const Duration(milliseconds: 600));
      expect(await stored(tester), 'gone');

      await tester.enterText(find.byType(TextField), 'gone now');
      await tester.tap(find.byTooltip('Send'));
      await tester.pump(const Duration(milliseconds: 600));
      await unmount(tester);

      expect(await stored(tester), isNull);
    });
  });

  group('ChatScreen message status icons (MS06 lifecycle)', () {
    testWidgets('a new pending message says so, without a clock', (
      tester,
    ) async {
      await insertMessage('pending msg', MessageStatus.pending);

      await tester.pumpWidget(app());
      await tester.pump();

      expect(find.text('pending msg'), findsOneWidget);
      expect(find.text('Sending…'), findsOneWidget);
      expect(find.byIcon(Icons.access_time), findsNothing);

      await unmount(tester);
    });

    testWidgets('a waiting picture message says so as a text does', (
      tester,
    ) async {
      await db
          .into(db.messages)
          .insert(
            MessagesCompanion.insert(
              conversationId: conversationUuid,
              content: '',
              timestamp: DateTime.now(),
              status: MessageStatus.pending,
              type: MessageType.picture,
            ),
          );

      await tester.pumpWidget(app());
      await tester.pump();

      expect(find.byType(PictureBox), findsOneWidget);
      expect(find.text('Sending…'), findsOneWidget);

      await unmount(tester);
    });

    for (final (status, icon, label) in [
      (MessageStatus.sent, Icons.arrow_upward, 'Sent'),
      (MessageStatus.routed, Icons.check, 'In the mailbox'),
      (MessageStatus.delivered, Icons.done_all, 'Delivered'),
    ]) {
      testWidgets('the mark "$label" and what it says aloud', (tester) async {
        final semantics = tester.ensureSemantics();
        await insertMessage('a message', status);

        await tester.pumpWidget(app());
        await tester.pump();

        expect(find.byIcon(icon), findsOneWidget);
        expect(find.bySemanticsLabel(RegExp(label)), findsOneWidget);

        await unmount(tester);
        semantics.dispose();
      });
    }

    testWidgets('a failed message shows an error icon and says so', (
      tester,
    ) async {
      await insertMessage('failed msg', MessageStatus.failed);

      await tester.pumpWidget(app());
      await tester.pump();

      expect(find.byIcon(Icons.error_outline), findsOneWidget);
      expect(find.text('Not sent'), findsOneWidget);

      await unmount(tester);
    });

    testWidgets('each waiting message has its own line, a retry in flight '
        'keeps it', (tester) async {
      await MessageRepository(db).insertIncomingIfNew(
        messageId: 'bb' * 8,
        conversationId: conversationUuid,
        body: const MessageBody(text: 'hello'),
        timestamp: DateTime.now().subtract(const Duration(hours: 1)),
      );
      for (final status in [MessageStatus.sent, MessageStatus.pending]) {
        await db
            .into(db.messages)
            .insert(
              MessagesCompanion.insert(
                conversationId: conversationUuid,
                content: 'waiting $status',
                timestamp: DateTime.now(),
                status: status,
                type: 0,
                retryCount: const Value(4),
                lastRetryAt: Value(DateTime.now()),
              ),
            );
      }

      await tester.pumpWidget(app());
      await tester.pump();

      expect(
        find.text('Will be sent when Test Channel is back'),
        findsNWidgets(2),
      );
      expect(find.byIcon(Icons.arrow_upward), findsNothing);

      await unmount(tester);
    });

    testWidgets('received messages from the counterpart show no status icon', (
      tester,
    ) async {
      // Through the real incoming path, so the direction the repository
      // stamps is the one the screen reads.
      await MessageRepository(db).insertIncomingIfNew(
        messageId: 'aa' * 8,
        conversationId: conversationUuid,
        body: const MessageBody(text: 'their msg'),
        timestamp: DateTime.now(),
      );

      await tester.pumpWidget(app());
      await tester.pump();

      expect(find.text('their msg'), findsOneWidget);
      expect(find.byIcon(Icons.access_time), findsNothing);
      expect(find.byIcon(Icons.check), findsNothing);
      expect(find.byIcon(Icons.close), findsNothing);
      expect(_alignmentOf(tester, 'their msg'), equals(Alignment.centerLeft));

      await unmount(tester);
    });

    // T114: direction is a stored fact now, not `senderId != conversationId`
    // (T143 dropped `senderId` altogether). Both rows below carry nothing but
    // the stored direction, so the side can only come from there.
    testWidgets('the stored direction decides the side, not the sender id', (
      tester,
    ) async {
      await db
          .into(db.messages)
          .insert(
            MessagesCompanion.insert(
              conversationId: conversationUuid,
              content: 'from a member',
              timestamp: DateTime.now(),
              status: MessageStatus.received,
              type: 0,
              direction: const Value(MessageDirection.incoming),
            ),
          );
      // …and the mirror image.
      await db
          .into(db.messages)
          .insert(
            MessagesCompanion.insert(
              conversationId: conversationUuid,
              content: 'still mine',
              timestamp: DateTime.now(),
              status: MessageStatus.sent,
              type: 0,
              direction: const Value(MessageDirection.outgoing),
            ),
          );

      await tester.pumpWidget(app());
      await tester.pump();

      expect(
        _alignmentOf(tester, 'from a member'),
        equals(Alignment.centerLeft),
      );
      expect(_alignmentOf(tester, 'still mine'), equals(Alignment.centerRight));

      await unmount(tester);
    });
  });

  for (final (status, icon, state) in [
    (MessageStatus.delivered, Icons.done_all, 'Delivered'),
    (MessageStatus.failed, Icons.error_outline, 'Not sent'),
  ]) {
    testWidgets('mark and state share a line under the bubble ($state)', (
      tester,
    ) async {
      await insertMessage('ok', status);
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      final mark = tester.getCenter(find.byIcon(icon));
      expect(
        mark.dy,
        moreOrLessEquals(tester.getCenter(find.text(state)).dy, epsilon: 1),
      );
      expect(mark.dy, greaterThan(tester.getBottomLeft(find.text('ok')).dy));
      await unmount(tester);
    });
  }

  testWidgets('a long draft leaves the header and a snack bar free', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = const FakeViewPadding(bottom: 260);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'a\nb\nc\nd\ne');
    await tester.pumpAndSettle();

    expect(
      tester.getTopLeft(find.byType(ChatComposer)).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(find.byType(AppBar)).dy),
    );
    ScaffoldMessenger.of(
      tester.element(find.byType(TextField)),
    ).showSnackBar(const SnackBar(content: Text('Too large')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Too large').hitTestable(), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('typed text wins over a stored draft that arrives late', (
    tester,
  ) async {
    final chats = _LateDrafts(db);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dbProvider.overrideWithValue(db),
          redPandaClientProvider.overrideWithValue(client),
          chatStateRepositoryProvider.overrideWithValue(chats),
        ],
        child: const MaterialApp(
          home: ChatScreen(conversationId: conversationUuid),
        ),
      ),
    );
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'typed');
    chats.stored.complete('old draft');
    await tester.pump();
    expect(find.text('typed'), findsOneWidget);
    expect(find.text('old draft'), findsNothing);
    await unmount(tester);
  });

  testWidgets('pausing the app stores the draft at once', (tester) async {
    await tester.pumpWidget(app());
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'before pause');
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    expect(
      await ChatStateRepository(db).draftOf(conversationUuid),
      'before pause',
    );
    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await unmount(tester);
  });

  testWidgets('the menu of a contact', (tester) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();

    for (final entry in [
      'QR code',
      'Change name',
      'Status',
      'Connection doctor',
    ]) {
      expect(find.text(entry), findsOneWidget);
    }
    expect(find.text('Group info'), findsNothing);

    await unmount(tester);
  });

  testWidgets('a narrow phone with very large text', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await insertMessage('a longer message ' * 5, MessageStatus.delivered);
    await insertMessage('waits', MessageStatus.pending);

    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('waits'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await unmount(tester);
  });

  group('reading further up', () {
    Future<void> add(
      String content, {
      required Duration ago,
      int direction = MessageDirection.incoming,
    }) => db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            conversationId: conversationUuid,
            content: content,
            // A fixed time of day: relative to now the rows would fall on
            // other days shortly after midnight.
            timestamp: DateTime(2020, 5, 6, 12).subtract(ago),
            status: MessageStatus.received,
            type: 0,
            direction: Value(direction),
          ),
        );

    /// Bubbles of different height.
    Future<void> fill() async {
      for (var i = 0; i < 40; i++) {
        await add('line $i${'\nmore' * (i % 3)}', ago: Duration(hours: 40 - i));
      }
    }

    final jump = find.byTooltip('Jump to the newest message');

    /// The distance from the newest message, set and laid out.
    Future<void> scrollTo(WidgetTester tester, double distance) async {
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      position.jumpTo(position.minScrollExtent + distance);
      await tester.pumpAndSettle();
    }

    testWidgets('a new picture message is counted by the button', (
      tester,
    ) async {
      await fill();
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 400));
      await tester.pumpAndSettle();

      await db
          .into(db.messages)
          .insert(
            MessagesCompanion.insert(
              conversationId: conversationUuid,
              content: '',
              timestamp: DateTime.now(),
              status: MessageStatus.received,
              type: MessageType.picture,
              direction: const Value(MessageDirection.incoming),
            ),
          );
      await tester.pumpAndSettle();

      expect(find.text('1'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('new messages do not move it and are counted; the button '
        'goes down', (tester) async {
      await fill();
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(jump, findsNothing);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 400));
      await tester.pumpAndSettle();
      expect(jump, findsOneWidget);
      final read = find.textContaining('line 3').hitTestable().first;
      final before = tester.getTopLeft(read);
      final text = tester.widget<Text>(read).data!;

      await add('one\ntwo\nthree', ago: Duration.zero);
      await add('four', ago: Duration.zero);
      // Arrives late and belongs far up.
      await add('late', ago: const Duration(hours: 100));
      await tester.pumpAndSettle();

      expect(tester.getTopLeft(find.text(text)), before);
      expect(find.text('2'), findsOneWidget);

      await tester.tap(jump);
      await tester.pumpAndSettle();
      expect(find.text('four'), findsOneWidget);
      expect(jump, findsNothing);
      await unmount(tester);
    });

    testWidgets('a late message among those in view leaves the lowest one in '
        'place', (tester) async {
      await fill();
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      await scrollTo(tester, 400);
      final read = find.textContaining('line 3').hitTestable().last;
      final text = tester.widget<Text>(read).data!;
      final line = int.parse(text.split('\n').first.substring('line '.length));
      final before = tester.getTopLeft(find.text(text));

      // Between the lowest lines in view and the one above.
      await add('late', ago: Duration(hours: 40 - line, minutes: 30));
      await tester.pumpAndSettle();

      expect(tester.getTopLeft(find.text(text)), before);
      expect(jump, findsOneWidget);
      await unmount(tester);
    });

    testWidgets('at the bottom a late message leaves the newest in place', (
      tester,
    ) async {
      await fill();
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      final newest = find.textContaining('line 39');
      final before = tester.getTopLeft(newest);

      await add('late', ago: const Duration(minutes: 90));
      await tester.pumpAndSettle();

      expect(tester.getTopLeft(newest), before);
      expect(find.text('late').hitTestable(), findsOneWidget);
      expect(jump, findsNothing);
      await unmount(tester);
    });

    testWidgets('at the bottom a new message just appears', (tester) async {
      await fill();
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      await add('fresh', ago: Duration.zero);
      await tester.pumpAndSettle();
      expect(find.text('fresh').hitTestable(), findsOneWidget);
      expect(jump, findsNothing);
      await unmount(tester);
    });

    for (final count in [1, 3]) {
      testWidgets('$count replies stamped before the newest own message move '
          'nothing and are counted', (tester) async {
        await fill();
        await add(
          'mine',
          ago: Duration.zero,
          direction: MessageDirection.outgoing,
        );
        await tester.pumpWidget(app());
        await tester.pumpAndSettle();
        await scrollTo(tester, 400);
        final read = find.textContaining('line 3').hitTestable().first;
        final text = find.text(tester.widget<Text>(read).data!);
        final before = tester.getTopLeft(text);

        for (var i = 0; i < count; i++) {
          await add('reply $i', ago: const Duration(seconds: 3));
          await tester.pumpAndSettle();
        }

        expect(tester.getTopLeft(text), before);
        expect(find.text('$count'), findsOneWidget);

        // Back down in steps: where both lists become one nothing jumps.
        final position = tester
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position;
        await scrollTo(tester, 150);
        final last = find.text('reply 0');
        for (var i = 0; i < 30 && jump.evaluate().isNotEmpty; i++) {
          final top = tester.getTopLeft(last);
          position.jumpTo(position.pixels - 10);
          await tester.pumpAndSettle();
          expect(tester.getTopLeft(last), top - const Offset(0, 10));
        }
        expect(jump, findsNothing);
        await unmount(tester);
      });
    }

    testWidgets('a viewport that grows until all fits ends the split', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = const FakeViewPadding(bottom: 500);
      addTearDown(tester.view.reset);
      for (var i = 0; i < 8; i++) {
        await add('row $i', ago: Duration(hours: 8 - i));
      }
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      await scrollTo(tester, 200);
      expect(jump, findsOneWidget);

      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pumpAndSettle();
      expect(jump, findsNothing);
      await add('fresh', ago: Duration.zero);
      await tester.pumpAndSettle();
      expect(find.text('fresh').hitTestable(), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a reply stamped before a tall newest message partly in view '
        'leaves it where it is', (tester) async {
      await fill();
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      await scrollTo(tester, 600);
      await add('tall${'\nmore' * 12}', ago: Duration.zero);
      await tester.pumpAndSettle();
      await scrollTo(tester, 100);
      // Again: how far down the newest is, is only known once it is laid out.
      await scrollTo(tester, 100);
      final tall = find.textContaining('tall');
      final before = tester.getTopLeft(tall);

      await add('reply', ago: const Duration(seconds: 3));
      await tester.pumpAndSettle();

      expect(tester.getTopLeft(tall), before);
      await unmount(tester);
    });

    testWidgets('rows arriving anywhere never move the lowest message in '
        'view', (tester) async {
      final random = Random(7);
      await fill();
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      final bubbles = find.byType(MessageBubble);

      /// The bubble of [id], or the lowest one in view.
      (int, Rect)? inView([int? id]) {
        final view = tester.getRect(find.byType(CustomScrollView));
        (int, Rect)? found;
        for (final element in bubbles.evaluate()) {
          final message = (element.widget as MessageBubble).message;
          final box = element.renderObject! as RenderBox;
          final rect = box.localToGlobal(Offset.zero) & box.size;
          if (id != null) {
            if (message.id == id) return (id, rect);
          } else if (rect.overlaps(view) &&
              (found == null || rect.bottom > found.$2.bottom)) {
            found = (message.id, rect);
          }
        }
        return found;
      }

      var checked = 0;
      for (var step = 0; step < 100; step++) {
        final range = position.maxScrollExtent - position.minScrollExtent;
        // Mostly short moves, now and then a long one.
        final distance = random.nextInt(5) == 0
            ? random.nextDouble() * range
            : (position.pixels -
                      position.minScrollExtent +
                      random.nextInt(600) -
                      300)
                  .clamp(0.0, range);
        await scrollTo(tester, distance);
        final read = jump.evaluate().isEmpty ? null : inView();
        final minutes = random.nextInt(4) == 0
            ? random.nextInt(2400)
            : random.nextInt(90);
        await add(
          'r$step${'\nmore' * random.nextInt(6)}',
          ago: Duration(minutes: minutes, seconds: random.nextInt(60)),
        );
        await tester.pumpAndSettle();
        if (read == null) continue;
        checked++;
        // Heights are fractions of a pixel: sums of them differ by rounding.
        expect(
          inView(read.$1)?.$2,
          rectMoreOrLessEquals(read.$2, epsilon: 0.001),
          reason: 'step $step',
        );
      }
      expect(checked, greaterThan(60));
      await unmount(tester);
    });

    testWidgets('a line which goes with the next message does not move what '
        'is read', (tester) async {
      Future<void> mine(String text, Duration ago) async {
        await add(text, ago: ago, direction: MessageDirection.outgoing);
        await (db.update(
          db.messages,
        )..where((t) => t.content.equals(text))).write(
          const MessagesCompanion(status: Value(MessageStatus.delivered)),
        );
      }

      await fill();
      await mine('the last one', const Duration(minutes: 2));
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      await scrollTo(tester, 42);
      expect(jump, findsOneWidget);
      final before = tester.getTopLeft(find.text('the last one'));

      await mine('one more', const Duration(minutes: 1));
      await tester.pumpAndSettle();

      expect(tester.getTopLeft(find.text('the last one')), before);
      // Its line stays while it is what is read.
      expect(find.text('Delivered', skipOffstage: false), findsNWidgets(2));
      await unmount(tester);
    });

    testWidgets('one line under a run, five minutes end it', (tester) async {
      final handle = tester.ensureSemantics();
      for (final (text, ago) in [('a', 20), ('b', 12), ('c', 11)]) {
        await add(
          text,
          ago: Duration(minutes: ago),
          direction: MessageDirection.outgoing,
        );
      }
      await (db.update(
        db.messages,
      )).write(const MessagesCompanion(status: Value(MessageStatus.delivered)));
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();

      expect(find.text('Delivered'), findsNWidgets(2));
      // Read aloud, each keeps its time and state.
      for (final (text, time) in [
        ('a', '11:40 AM'),
        ('b', '11:48 AM'),
        ('c', '11:49 AM'),
      ]) {
        expect(
          find.bySemanticsLabel(RegExp('^$text\n$time, Delivered\$')),
          findsOneWidget,
        );
      }
      await unmount(tester);
      handle.dispose();
    });

    /// Own messages, oldest first, ten seconds apart.
    Future<void> own(List<String> texts, int status) async {
      for (final (i, text) in texts.indexed) {
        await add(
          text,
          ago: Duration(seconds: 10 * (texts.length - i)),
          direction: MessageDirection.outgoing,
        );
      }
      await (db.update(db.messages)..where((t) => t.content.isIn(texts))).write(
        MessagesCompanion(status: Value(status)),
      );
    }

    Future<void> delivered(List<String> texts) =>
        (db.update(db.messages)..where((t) => t.content.isIn(texts))).write(
          const MessagesCompanion(status: Value(MessageStatus.delivered)),
        );

    testWidgets('a state which changes while reading up is not claimed for the '
        'message above', (tester) async {
      await fill();
      await own(['first', 'second'], MessageStatus.sent);
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      await scrollTo(tester, 60);
      expect(jump, findsOneWidget);
      expect(find.text('Sent'), findsOneWidget);
      final before = tester.getTopLeft(find.text('second'));

      await delivered(['second']);
      await tester.pumpAndSettle();

      expect(find.text('Delivered'), findsOneWidget);
      // The one above has its own line now.
      expect(find.text('Sent'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Sent')).dy,
        lessThan(tester.getTopLeft(find.text('second')).dy),
      );
      expect(tester.getTopLeft(find.text('second')), before);
      await unmount(tester);
    });

    testWidgets('a state which changed out of view is shown when scrolling up '
        'again', (tester) async {
      final texts = [for (var i = 0; i < 30; i++) 'own $i'];
      await own(texts, MessageStatus.sent);
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      Future<void> toTop() async {
        for (var i = 0; i < 6; i++) {
          await tester.drag(
            find.byType(CustomScrollView),
            const Offset(0, 300),
          );
          await tester.pumpAndSettle();
        }
      }

      await toTop();
      expect(find.text('own 0').hitTestable(), findsOneWidget);
      await scrollTo(tester, 0);
      expect(find.text('own 0'), findsNothing);
      await delivered(texts.sublist(0, 10));
      await tester.pumpAndSettle();

      await toTop();
      expect(find.text('own 0').hitTestable(), findsOneWidget);
      expect(find.text('Delivered'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a pause of a quarter of an hour puts the time above', (
      tester,
    ) async {
      await add('a', ago: const Duration(minutes: 60));
      await add('b', ago: const Duration(minutes: 46));
      await add('c', ago: const Duration(minutes: 31));
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();

      expect(find.textContaining('11:00 AM'), findsOneWidget);
      // 14 minutes later, then 15.
      expect(find.text('11:14 AM'), findsNothing);
      expect(find.text('11:29 AM'), findsOneWidget);
      expect(
        tester.getCenter(find.text('11:29 AM')).dy,
        inExclusiveRange(
          tester.getCenter(find.text('b')).dy,
          tester.getCenter(find.text('c')).dy,
        ),
      );
      await unmount(tester);
    });

    testWidgets('a message after a pause does not move what is read', (
      tester,
    ) async {
      await fill();
      await own(['the last one'], MessageStatus.delivered);
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      await scrollTo(tester, 42);
      final before = tester.getTopLeft(find.text('the last one'));

      await add('much later', ago: const Duration(minutes: -20));
      await tester.pumpAndSettle();

      expect(tester.getTopLeft(find.text('the last one')), before);
      expect(find.text('12:20 PM', skipOffstage: false), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('in a group every message is read with its sender, whose name '
        'stands above the first of a run', (tester) async {
      final handle = tester.ensureSemantics();
      await db
          .into(db.groupChannels)
          .insert(
            GroupChannelsCompanion.insert(
              groupId: conversationUuid,
              label: 'Runde',
              myMemberId: 'me',
              mySignSeed: '',
              myX25519Priv: '',
              keyEpoch: const Value(1),
            ),
          );
      await db
          .into(db.groupMembers)
          .insert(
            GroupMembersCompanion.insert(
              groupId: conversationUuid,
              memberId: 'ben',
              displayName: 'Ben',
              x25519Pub: '00' * 32,
              role: 1,
            ),
          );
      for (final (text, ago) in [('one', 40), ('two', 39), ('three', 1)]) {
        await add(text, ago: Duration(minutes: ago));
      }
      await (db.update(
        db.messages,
      )).write(const MessagesCompanion(senderMemberId: Value('ben')));
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();

      // Again above the first after the pause, which has its time.
      expect(find.text('Ben'), findsNWidgets(2));
      expect(find.text('11:59 AM'), findsOneWidget);
      for (final text in ['one', 'two', 'three']) {
        expect(
          find.bySemanticsLabel(RegExp('^Ben\\n$text\\n')),
          findsOneWidget,
        );
      }
      await unmount(tester);
      handle.dispose();
    });

    testWidgets('sending goes down', (tester) async {
      await fill();
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 400));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'mine now');
      await tester.tap(find.byTooltip('Send'));
      await tester.pumpAndSettle();
      expect(find.text('mine now').hitTestable(), findsOneWidget);
      expect(jump, findsNothing);
      await unmount(tester);
    });
  });

  testWidgets('the header tells the admin of a group with a stuck key change', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await db
        .into(db.groupChannels)
        .insert(
          GroupChannelsCompanion.insert(
            groupId: conversationUuid,
            label: 'Runde',
            isAdmin: const Value(true),
            myMemberId: 'me',
            mySignSeed: '',
            myX25519Priv: '',
            keyEpoch: const Value(1),
            pendingRotations: Value('{"bob":"${'00' * 4000}"}'),
          ),
        );

    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    expect(find.text('Last change not sent, see group info'), findsOneWidget);

    await unmount(tester);
  });

  testWidgets('the header keeps a long group name on one line', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const name = 'Wandergruppe und Lesekreis am Dienstag im Nordviertel';
    await db
        .into(db.groupChannels)
        .insert(
          GroupChannelsCompanion.insert(
            groupId: conversationUuid,
            label: name,
            myMemberId: 'me',
            mySignSeed: '',
            myX25519Priv: '',
            keyEpoch: const Value(1),
          ),
        );

    await tester.pumpWidget(app());
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final title = tester.widget<Text>(find.text(name));
    expect(title.maxLines, 1);
    expect(title.overflow, TextOverflow.ellipsis);

    await unmount(tester);
  });

  group('ChatScreen mailbox overflow warning (MS02)', () {
    testWidgets('shows a snackbar when this channel overflows', (tester) async {
      await tester.pumpWidget(app());
      await tester.pump();

      // Route an overflow event through the sync service to the UI provider.
      final container = ProviderScope.containerOf(
        tester.element(find.byType(ChatScreen)),
      );
      container.read(messageSyncServiceProvider).start();
      client.stateController.add(
        OhMailboxUpdate(
          ohId: List.generate(20, (i) => i),
          channelId: conversationUuid,
          lastCursor: 1,
          expiresAtMs: DateTime.now().millisecondsSinceEpoch,
          mailboxOverflow: true,
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(
        find.text('Some older messages may have been lost (mailbox full).'),
        findsOneWidget,
      );

      await unmount(tester);
    });

    testWidgets('ignores overflow events for other channels', (tester) async {
      await tester.pumpWidget(app());
      await tester.pump();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(ChatScreen)),
      );
      container.read(messageSyncServiceProvider).start();
      client.stateController.add(
        OhMailboxUpdate(
          ohId: List.generate(20, (i) => i),
          channelId: 'some-other-channel',
          lastCursor: 1,
          expiresAtMs: DateTime.now().millisecondsSinceEpoch,
          mailboxOverflow: true,
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(find.byType(SnackBar), findsNothing);

      await unmount(tester);
    });
  });

  group('ChatScreen sending (MS02)', () {
    testWidgets('sending inserts a pending message and marks it sent', (
      tester,
    ) async {
      await tester.pumpWidget(app());
      await tester.pump();

      await tester.enterText(find.byType(TextField), 'Hello!');
      await tester.tap(find.byTooltip('Send'));
      await tester.pump();
      await tester.pump();

      expect(client.sentMessages, hasLength(1));
      expect(client.sentMessages.single.content, equals('Hello!'));

      final row = await db.select(db.messages).getSingle();
      expect(row.status, equals(MessageStatus.sent));

      await unmount(tester);
    });

    testWidgets('failed send stays pending with a retry attempt recorded', (
      tester,
    ) async {
      client.sendError = StateError('no active peer');

      await tester.pumpWidget(app());
      await tester.pump();

      await tester.enterText(find.byType(TextField), 'Will retry');
      await tester.tap(find.byTooltip('Send'));
      await tester.pump();
      await tester.pump();

      final row = await db.select(db.messages).getSingle();
      expect(row.status, equals(MessageStatus.pending));
      expect(row.retryCount, equals(1));
      expect(row.lastRetryAt, isNotNull);

      await unmount(tester);
    });
  });

  /// The R-ACK reporting a full recipient mailbox, as the client emits it.
  Future<void> receiveMailboxFull(
    WidgetTester tester, {
    String channelId = conversationUuid,
    String? messageIdHex,
  }) async {
    // The id of the only message there is, stored with it.
    messageIdHex ??= (await db.select(db.messages).getSingle()).messageId!;
    client.stateController.add(
      RoutingAckUpdate.ack(
        channelId: channelId,
        messageIdHex: messageIdHex,
        status: RoutingAck.statusMailboxFull,
        latencyMs: 1200,
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  const mailboxFullHint = "Recipient's mailbox is full — will retry later.";

  group('ChatScreen deposit rejections (MS02b)', () {
    testWidgets('a MAILBOX_FULL R-ACK keeps pending and warns the user once', (
      tester,
    ) async {
      await tester.pumpWidget(app());
      await tester.pump();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(ChatScreen)),
      );
      container.read(messageSyncServiceProvider).start();

      await tester.enterText(find.byType(TextField), 'Mailbox full');
      await tester.tap(find.byTooltip('Send'));
      await tester.pump();
      await tester.pump();
      expect(find.byType(SnackBar), findsNothing);

      await receiveMailboxFull(tester);

      final row = await db.select(db.messages).getSingle();
      expect(row.status, equals(MessageStatus.pending));
      expect(find.text(mailboxFullHint), findsOneWidget);

      // Neither a repeated R-ACK nor the one of a later retry warns again.
      tester
          .state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger))
          .removeCurrentSnackBar();
      await tester.pump();
      await receiveMailboxFull(tester);
      await container.read(outboxServiceProvider).runPass(ignoreBackoff: true);
      await receiveMailboxFull(tester);

      expect(client.sentMessages, hasLength(2));
      expect((await db.select(db.messages).getSingle()).retryCount, equals(2));
      expect(find.byType(SnackBar), findsNothing);

      await unmount(tester);
    });

    testWidgets('a MAILBOX_FULL R-ACK that arrives while the chat is closed '
        'is not shown when it is opened again', (tester) async {
      await tester.pumpWidget(app());
      await tester.pump();
      ProviderScope.containerOf(
        tester.element(find.byType(ChatScreen)),
      ).read(messageSyncServiceProvider).start();

      await tester.enterText(find.byType(TextField), 'Mailbox full later');
      await tester.tap(find.byTooltip('Send'));
      await tester.pump();
      await tester.pump();

      await tester.pumpWidget(app(chatOpen: false));
      await tester.pumpAndSettle();
      expect(find.byType(ChatScreen), findsNothing);
      await receiveMailboxFull(tester);
      // The report was made: the R-ACK re-queued the message.
      expect(
        (await db.select(db.messages).getSingle()).status,
        equals(MessageStatus.pending),
      );

      await tester.pumpWidget(app());
      await tester.pumpAndSettle();

      expect(find.byType(ChatScreen), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);

      await unmount(tester);
    });

    testWidgets('a MAILBOX_FULL R-ACK after "send again" warns again', (
      tester,
    ) async {
      await tester.pumpWidget(app());
      await tester.pump();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(ChatScreen)),
      );
      container.read(messageSyncServiceProvider).start();

      await tester.enterText(find.byType(TextField), 'Try once more');
      await tester.tap(find.byTooltip('Send'));
      await tester.pump();
      await tester.pump();
      await receiveMailboxFull(tester);
      expect(find.text(mailboxFullHint), findsOneWidget);
      tester
          .state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger))
          .removeCurrentSnackBar();
      await tester.pump();

      final outbox = container.read(outboxServiceProvider);
      final row = await db.select(db.messages).getSingle();
      expect(await outbox.retryNow(row.id), isTrue);
      await outbox.settled;
      expect(client.sentMessages, hasLength(2));
      // The re-send carries the same network id.
      await receiveMailboxFull(tester);

      expect(find.text(mailboxFullHint), findsOneWidget);

      await unmount(tester);
    });

    testWidgets('a MAILBOX_FULL R-ACK for ANOTHER conversation shows no '
        'snackbar here', (tester) async {
      await tester.pumpWidget(app());
      await tester.pump();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(ChatScreen)),
      );
      container.read(messageSyncServiceProvider).start();
      await container
          .read(outboxServiceProvider)
          .enqueue(
            conversationId: 'other-channel',
            body: const MessageBody(text: 'not mine'),
          );
      await container.read(outboxServiceProvider).settled;

      await receiveMailboxFull(tester, channelId: 'other-channel');

      // The R-ACK did arrive, and was not for this screen.
      expect(
        (await db.select(db.messages).getSingle()).status,
        equals(MessageStatus.pending),
      );
      expect(find.byType(SnackBar), findsNothing);

      await unmount(tester);
    });

    testWidgets('BAD_REQUEST marks the message failed and warns the user', (
      tester,
    ) async {
      client.sendError = DepositException(DepositStatus.badRequest);

      await tester.pumpWidget(app());
      await tester.pump();

      await tester.enterText(find.byType(TextField), 'Too large');
      await tester.tap(find.byTooltip('Send'));
      await tester.pump();
      await tester.pump();

      final row = await db.select(db.messages).getSingle();
      expect(row.status, equals(MessageStatus.failed));
      expect(find.text('Message too large to deliver.'), findsOneWidget);

      await unmount(tester);
    });
  });

  group('T112: the composer only enqueues', () {
    testWidgets('send hands the message to the outbox, it does not send', (
      tester,
    ) async {
      final outbox = _RecordingOutbox(
        MessageRepository(db),
        client,
        GroupRepository(db),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            dbProvider.overrideWithValue(db),
            redPandaClientProvider.overrideWithValue(client),
            outboxServiceProvider.overrideWithValue(outbox),
          ],
          child: const MaterialApp(
            home: ChatScreen(conversationId: conversationUuid),
          ),
        ),
      );
      await tester.pump();

      await tester.enterText(find.byType(TextField), 'enqueue me');
      await tester.tap(find.byTooltip('Send'));
      await tester.pump();
      await tester.pump();

      expect(outbox.enqueued, hasLength(1));
      expect(outbox.enqueued.single.conversationId, equals(conversationUuid));
      expect(outbox.enqueued.single.body.text, equals('enqueue me'));
      expect(
        client.sentMessages,
        isEmpty,
        reason:
            'the send attempt (and its retry/backoff policy) belongs to the '
            'outbox — the screen used to run a second implementation of it',
      );

      await unmount(tester);
    });

    testWidgets('a failure in ANOTHER conversation shows no snackbar here', (
      tester,
    ) async {
      // The attempt stream carries every conversation's attempts; the screen
      // must filter to its own.
      await db
          .into(db.channels)
          .insert(
            ChannelsCompanion.insert(
              conversationId: 'other-channel',
              label: 'Other',
              encryptionKey: HEX.encode(List.generate(32, (i) => i)),
              authPublicKey: HEX.encode(List.generate(32, (i) => i + 1)),
            ),
          );
      client.sendError = DepositException(DepositStatus.badRequest);

      await tester.pumpWidget(app());
      await tester.pump();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(ChatScreen)),
      );
      await container
          .read(outboxServiceProvider)
          .enqueue(
            conversationId: 'other-channel',
            body: const MessageBody(text: 'not mine'),
          );
      await container.read(outboxServiceProvider).settled;
      await tester.pump();
      await tester.pump();

      expect(find.byType(SnackBar), findsNothing);

      await unmount(tester);
    });

    testWidgets('a failed RETRY of an older message shows no snackbar', (
      tester,
    ) async {
      // Only the attempt the user just triggered is reported; the queue's
      // later attempts stay silent, exactly as when the composer did its own
      // send and the retry queue was mute.
      client.sendError = DepositException(DepositStatus.badRequest);
      await db
          .into(db.messages)
          .insert(
            MessagesCompanion.insert(
              conversationId: conversationUuid,
              content: 'older pending',
              timestamp: DateTime.now(),
              status: MessageStatus.pending,
              type: 0,
              retryCount: const Value(1),
            ),
          );

      await tester.pumpWidget(app());
      await tester.pump();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(ChatScreen)),
      );
      await container.read(outboxServiceProvider).runPass(ignoreBackoff: true);
      await tester.pump();
      await tester.pump();

      expect(find.byType(SnackBar), findsNothing);

      await unmount(tester);
    });
  });

  group('T111: the chat screen does no network orchestration', () {
    testWidgets('build() registers no channel state and no OH top-up', (
      tester,
    ) async {
      await insertMessage('hello', MessageStatus.delivered);

      await tester.pumpWidget(app());
      await tester.pump();
      // A rebuild used to mean another partial re-registration.
      await tester.pump();

      expect(
        client.channelRegistrations,
        isEmpty,
        reason:
            'channel state has ONE restore entry point '
            '(MessageSyncService.registerChannel) — not build()',
      );
      expect(
        client.ohRedundancyCalls,
        isEmpty,
        reason: 'the worker owns its own mailbox redundancy (T42/T111)',
      );

      await unmount(tester);
    });

    testWidgets('sending a message still works without a registration', (
      tester,
    ) async {
      await tester.pumpWidget(app());
      await tester.pump();

      await tester.enterText(find.byType(TextField), 'no registration needed');
      await tester.tap(find.byTooltip('Send'));
      await tester.pump();
      await tester.pump();

      expect(client.sentMessages.single.content, 'no registration needed');
      expect(client.channelRegistrations, isEmpty);

      await unmount(tester);
    });
  });
}

/// The side a message bubble is rendered on: the nearest [Align] above the
/// message text.
Alignment _alignmentOf(WidgetTester tester, String text) {
  final align = tester.widget<Align>(
    find.ancestor(of: find.text(text), matching: find.byType(Align)).first,
  );
  return align.alignment as Alignment;
}
