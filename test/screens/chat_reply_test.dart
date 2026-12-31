import 'package:drift/drift.dart' show Value;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:redpanda/router.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/repositories/chat_state_repository.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/repositories/message_repository.dart';
import 'package:redpanda/screens/chat/chat_composer.dart';
import 'package:redpanda/screens/chat/chat_header.dart';
import 'package:redpanda/screens/chat/chat_screen.dart';
import 'package:redpanda/screens/chat/reply.dart';
import 'package:redpanda/services/outbox_service.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/group_seed.dart';
import '../helpers/test_database.dart';

class _RecordingOutbox extends OutboxService {
  _RecordingOutbox(super.messages, super.client, super.groups);

  final enqueued = <MessageBody>[];

  @override
  Future<int> enqueue({
    required String conversationId,
    required MessageBody body,
  }) async {
    enqueued.add(body);
    return enqueued.length;
  }
}

/// Fails to mark as read until told otherwise.
class _Reads extends ChatStateRepository {
  _Reads(super.db);

  var failing = true;
  final marked = <int?>[];

  @override
  Future<void> markRead(String conversationId, {int? upTo}) async {
    if (failing) throw StateError('not yet');
    marked.add(upTo);
  }
}

void main() {
  late AppDatabase db;
  late FakeRedPandaClient client;
  late _RecordingOutbox outbox;
  late _Reads reads;
  var rows = 0;

  setUp(() async {
    db = createTestDatabase();
    reads = _Reads(db);
    client = FakeRedPandaClient();
    rows = 0;
    await db
        .into(db.channels)
        .insert(
          ChannelsCompanion.insert(
            conversationId: 'mia',
            label: 'Mia',
            encryptionKey: '00' * 32,
            authPublicKey: '00' * 32,
          ),
        );
  });

  tearDown(() async {
    await client.disconnect();
    await db.close();
  });

  String netId(int n) => n.toRadixString(16).padLeft(32, '0');

  /// A message a minute after the one before; its network id is [netId] of its
  /// row number.
  Future<int> add(
    String content, {
    bool mine = false,
    String? replyTo,
    String chat = 'mia',
    int type = MessageType.text,
    String? sender,
  }) {
    final n = ++rows;
    return db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            conversationId: chat,
            content: content,
            timestamp: DateTime(2026, 6, 1, 8).add(Duration(minutes: n)),
            status: mine ? MessageStatus.delivered : MessageStatus.received,
            type: type,
            direction: Value(
              mine ? MessageDirection.outgoing : MessageDirection.incoming,
            ),
            messageId: Value(netId(n)),
            replyTo: Value(replyTo),
            senderMemberId: Value(sender),
          ),
        );
  }

  Future<void> show(
    WidgetTester tester, {
    String chat = 'mia',
    double scale = 1,
    // With the app's router the chat marks as read what it shows.
    bool routed = false,
  }) async {
    final router = GoRouter(
      initialLocation: '/chat/$chat',
      routes: [
        GoRoute(
          path: '/chat/:id',
          builder: (context, state) => ChatScreen(conversationId: chat),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dbProvider.overrideWithValue(db),
          redPandaClientProvider.overrideWithValue(client),
          if (routed) ...[
            routerProvider.overrideWithValue(router),
            chatStateRepositoryProvider.overrideWithValue(reads),
          ],
          outboxServiceProvider.overrideWith(
            (ref) => outbox = _RecordingOutbox(
              ref.watch(messageRepositoryProvider),
              client,
              ref.watch(groupRepositoryProvider),
            ),
          ),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 1));
  }

  Future<void> menu(WidgetTester tester, String text) async {
    await tester.longPress(find.text(text));
    await tester.pumpAndSettle();
  }

  Future<void> choose(WidgetTester tester, String entry) async {
    await tester.tap(find.text(entry));
    await tester.pumpAndSettle();
  }

  Future<void> send(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
  }

  final preview = find.byType(ReplyPreview);

  testWidgets('"Reply" of the menu goes with the next message only', (
    tester,
  ) async {
    await add('question\nsecond line');
    await show(tester);

    await menu(tester, 'question\nsecond line');
    await choose(tester, 'Reply');
    expect(find.text('Reply to Mia'), findsOneWidget);
    expect(find.text('question second line'), findsOneWidget);

    await send(tester, 'answer');
    expect(preview, findsNothing);
    await send(tester, 'more');

    expect(outbox.enqueued.map((b) => b.replyTo), [netId(1), null]);
    await unmount(tester);
  });

  testWidgets('the cross drops what is answered; an own message is "You"', (
    tester,
  ) async {
    await add('mine', mine: true);
    await show(tester);
    await menu(tester, 'mine');
    await choose(tester, 'Reply');
    expect(find.text('Reply to You'), findsOneWidget);

    await tester.tap(find.byTooltip('Cancel reply'));
    await tester.pumpAndSettle();
    await send(tester, 'text');

    expect(preview, findsNothing);
    expect(outbox.enqueued.single.replyTo, isNull);
    await unmount(tester);
  });

  testWidgets('the menu copies the text and leads to the details', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await add('take me');
    await show(tester);

    await menu(tester, 'take me');
    await choose(tester, 'Copy');
    expect(copied, 'take me');
    await menu(tester, 'take me');
    await choose(tester, 'Info');

    expect(find.text('Sent'), findsOneWidget);
    await unmount(tester);
  });

  group('swipe', () {
    Future<void> swipe(WidgetTester tester, double by, {double? from}) async {
      final text = tester.getCenter(find.text('pull me').first);
      final gesture = await tester.startGesture(
        Offset(from ?? text.dx, text.dy),
      );
      // In steps: the first one only tells which way it goes.
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(Offset(by / 10, 0));
        await tester.pump();
      }
      await gesture.up();
      await tester.pumpAndSettle();
    }

    for (final mine in [false, true]) {
      // `from` is the distance to the edge the pull starts at.
      for (final (name, by, from, answers) in [
        ('far to the right answers', 100.0, null, true),
        ('far to the left answers', -100.0, null, true),
        ('a short way to the right does not', 40.0, null, false),
        ('a short way to the left does not', -40.0, null, false),
        (
          'from the ${mine ? 'right' : 'left'} edge is left to the way back',
          mine ? -100.0 : 100.0,
          18.0,
          false,
        ),
      ]) {
        testWidgets('${mine ? 'own' : 'other'} bubble: $name', (tester) async {
          await add('pull me', mine: mine);
          await show(tester);
          final bubble = find.text('pull me').first;
          final before = tester.getTopLeft(bubble);
          if (from != null) {
            // The bubble reaches no edge by itself: the system's strip on its
            // side is made as wide as to lie under the finger (3 px to one).
            tester.view.systemGestureInsets = FakeViewPadding(
              left: mine ? 0 : 600,
              right: mine ? 600 : 0,
            );
            addTearDown(tester.view.reset);
            await tester.pumpAndSettle();
          }

          await swipe(tester, by, from: from == null ? null : before.dx + 5);

          expect(preview, answers ? findsOneWidget : findsNothing);
          expect(tester.getTopLeft(bubble).dx, before.dx);
          await unmount(tester);
        });
      }
    }

    testWidgets('the strip is as wide as the padding at a notch', (
      tester,
    ) async {
      await add('pull me');
      await show(tester);
      // 3 px to one: a strip of 200.
      tester.view.padding = const FakeViewPadding(left: 600);
      addTearDown(tester.view.reset);
      await tester.pumpAndSettle();
      final left = tester.getTopLeft(find.text('pull me')).dx;

      await swipe(tester, 100, from: left + 5);

      expect(preview, findsNothing);
      await unmount(tester);
    });

    testWidgets('a pull which turns back goes through the middle', (
      tester,
    ) async {
      await add('pull me');
      await show(tester);
      final text = find.text('pull me');
      final before = tester.getTopLeft(text).dx;
      final gesture = await tester.startGesture(tester.getCenter(text));
      await gesture.moveBy(const Offset(30, 0));
      await gesture.moveBy(const Offset(100, 0));
      await gesture.moveBy(const Offset(-56, 0));
      await tester.pump();
      expect(tester.getTopLeft(text).dx, before);

      await gesture.moveBy(const Offset(-100, 0));
      await tester.pump();
      expect(tester.getTopLeft(text).dx - before, -56);
      // The sign stands where the bubble made room.
      expect(
        tester.getCenter(find.byIcon(Icons.reply)).dx,
        greaterThan(tester.getCenter(text).dx),
      );
      await gesture.moveBy(const Offset(56, 0));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(preview, findsNothing);
      await unmount(tester);
    });

    testWidgets('the bubble follows 56 at most', (tester) async {
      await add('pull me');
      await show(tester);
      final before = tester.getTopLeft(find.text('pull me')).dx;
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('pull me')),
      );
      await gesture.moveBy(const Offset(30, 0));
      await gesture.moveBy(const Offset(200, 0));
      await tester.pump();

      expect(tester.getTopLeft(find.text('pull me')).dx - before, 56);
      await gesture.up();
      await tester.pumpAndSettle();
      await unmount(tester);
    });
  });

  testWidgets('out of the group there is nothing to answer with', (
    tester,
  ) async {
    await seedGroup(db, isOut: true);
    await add('pull me', chat: 'g', sender: 'bob');
    await show(tester, chat: 'g');

    await tester.drag(find.text('pull me'), const Offset(200, 0));
    await tester.pumpAndSettle();
    await menu(tester, 'pull me');

    expect(preview, findsNothing);
    expect(find.text('Reply'), findsNothing);
    expect(find.text('Copy'), findsOneWidget);
    expect(find.text('Info'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('a quote names who wrote it; what is not there, a group line '
      'included, is not available and as high', (tester) async {
    await seedGroup(db);
    await add('from bob', chat: 'g', sender: 'bob'); // 1
    await add('{"by":"bob"}', chat: 'g', type: MessageType.groupChange); // 2
    await add('one', chat: 'g', sender: 'carol', replyTo: netId(1));
    await add('two', chat: 'g', sender: 'carol', replyTo: netId(99));
    await add('three', chat: 'g', sender: 'carol', replyTo: netId(2));
    // Names itself.
    await add('four', chat: 'g', sender: 'carol', replyTo: netId(6));
    await show(tester, chat: 'g');

    final quotes = find.byType(QuoteBox);
    expect(quotes, findsNWidgets(4));
    expect(
      find.descendant(of: quotes, matching: find.text('Bob')),
      findsOneWidget,
    );
    expect(find.text('Message not available'), findsNWidgets(2));
    expect({
      for (var i = 0; i < 4; i++) tester.getSize(quotes.at(i)).height,
    }, hasLength(1));
    await tester.tap(find.descendant(of: quotes, matching: find.text('four')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await unmount(tester);
  });

  testWidgets('a quote which is not there is as high on one line', (
    tester,
  ) async {
    Widget box(Quote quote) =>
        QuoteBox(quote: quote, color: Colors.black, bar: Colors.black);
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [box((name: 'Mia', text: 'hi')), box(missingQuote)],
          ),
        ),
      ),
    );

    expect(
      tester.getSize(find.byType(QuoteBox).last).height,
      tester.getSize(find.byType(QuoteBox).first).height,
    );
  });

  testWidgets('read aloud: what is answered first, and an action goes there', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await add('question');
    await add('answer', mine: true, replyTo: netId(1));
    await show(tester);

    final node = tester.getSemantics(find.byType(QuoteBox));
    expect(node.label, startsWith('Reply to Mia: question\nanswer\n'));
    expect(
      node.getSemanticsData().customSemanticsActionIds!.map(
        (id) => CustomSemanticsAction.getAction(id)!.label,
      ),
      ['Go to quoted message'],
    );
    semantics.dispose();
    await unmount(tester);
  });

  group('a tap on a quote', () {
    final jump = find.byTooltip('Jump to the newest message');
    final list = find.byType(CustomScrollView);

    /// A bubble's text, which its quote elsewhere says too.
    Finder bubble(String text) => find.byWidgetPredicate(
      (w) => w is Text && w.data == text && w.style?.fontSize == 17,
    );

    /// Forty messages; the newest one answers message [target].
    Future<void> fill(int target) async {
      for (var i = 1; i < 40; i++) {
        await add('line $i${'\nmore' * (i % 3)}');
      }
      await add('asks', replyTo: netId(target));
    }

    String textOf(int i) => 'line $i${'\nmore' * (i % 3)}';

    Future<void> tapQuote(WidgetTester tester) async {
      await tester.tap(find.byType(QuoteBox));
      await tester.pumpAndSettle();
    }

    void expectInView(WidgetTester tester, Finder finder) {
      final view = tester.getRect(list);
      final rect = tester.getRect(finder);
      expect(rect.top, greaterThanOrEqualTo(view.top));
      expect(rect.bottom, lessThanOrEqualTo(view.bottom));
    }

    testWidgets('brings the oldest into view', (tester) async {
      await fill(1);
      await show(tester);

      await tapQuote(tester);

      expectInView(tester, bubble(textOf(1)));
      // Nothing blank above it.
      expect(
        tester.getTopLeft(bubble(textOf(1))).dy -
            tester.getBottomLeft(find.byType(ChatHeader)).dy,
        lessThan(100),
      );
      expect(jump, findsOneWidget);
      expect(find.textContaining('new message'), findsNothing);

      await add('arrives');
      await tester.pumpAndSettle();
      expectInView(tester, bubble(textOf(1)));
      expect(find.text('1'), findsOneWidget);
      await tester.tap(jump);
      await tester.pumpAndSettle();
      expect(bubble('arrives'), findsOneWidget);
      expect(jump, findsNothing);
      await unmount(tester);
    });

    testWidgets('brings one in the middle of the chat to the middle', (
      tester,
    ) async {
      await fill(20);
      await show(tester);

      await tapQuote(tester);

      expect(
        tester.getCenter(bubble(textOf(20))).dy,
        closeTo(tester.getCenter(list).dy, 60),
      );
      await unmount(tester);
    });

    testWidgets('with the second newest stays at the bottom', (tester) async {
      await fill(39);
      await show(tester, routed: true);
      final before = tester.getTopLeft(bubble('asks'));

      await tapQuote(tester);

      expect(tester.getTopLeft(bubble('asks')), before);
      expect(jump, findsNothing);
      await unmount(tester);
    });

    testWidgets('with a long answer below short messages gets there and '
        'marks nothing as read', (tester) async {
      tester.view
        ..physicalSize = const Size(390, 844)
        ..devicePixelRatio = 1
        ..padding = const FakeViewPadding(top: 24);
      addTearDown(tester.view.reset);
      for (var i = 1; i <= 20; i++) {
        await add('line $i');
      }
      for (var i = 0; i < 5; i++) {
        await add('b $i', mine: i.isEven);
      }
      await add('long${'\nmore' * 39}', replyTo: netId(20));
      await show(tester, routed: true);
      // Up to the top of the answer, where the quote is.
      final header = tester.getBottomLeft(find.byType(ChatHeader)).dy;
      final quote = find.byType(QuoteBox);
      for (var i = 0; i < 40; i++) {
        if (quote.evaluate().isNotEmpty &&
            tester.getTopLeft(quote).dy > header + 10) {
          break;
        }
        await tester.drag(list, const Offset(0, 60), warnIfMissed: false);
        await tester.pumpAndSettle();
      }

      // Marking as read failed up to here, so it is still to do.
      reads.failing = false;

      await tapQuote(tester);

      expectInView(tester, bubble('line 20'));
      expect(jump, findsOneWidget);
      expect(reads.marked, isEmpty);
      await tester.tap(jump);
      await tester.pumpAndSettle();
      expect(reads.marked, isNotEmpty);
      await unmount(tester);
    });

    testWidgets('from further up, to one already in view', (tester) async {
      for (var i = 1; i < 30; i++) {
        await add('line $i');
      }
      await add('asks', replyTo: netId(29));
      for (var i = 31; i <= 40; i++) {
        await add('line $i');
      }
      await show(tester);
      await tester.drag(list, const Offset(0, 300));
      await tester.pumpAndSettle();
      expectInView(tester, bubble('line 29'));

      await tapQuote(tester);

      expectInView(tester, bubble('line 29'));
      expect(find.textContaining('new message'), findsNothing);
      await unmount(tester);
    });
  });

  testWidgets(
    'with a large font and the keyboard open the field keeps a line',
    (tester) async {
      tester.view
        ..physicalSize = const Size(320, 568)
        ..devicePixelRatio = 1
        ..padding = const FakeViewPadding(top: 24);
      addTearDown(tester.view.reset);
      await add('a question which is far too long for one line of this phone');
      await show(tester, scale: 2);
      await menu(
        tester,
        'a question which is far too long for one line of this phone',
      );
      await choose(tester, 'Reply');
      tester.view.viewInsets = const FakeViewPadding(bottom: 260);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      // One line of 2 x 17 with its padding.
      expect(
        tester.getSize(find.byType(ChatComposer)).height,
        greaterThanOrEqualTo(66),
      );
      expect(preview, findsOneWidget);
      await unmount(tester);
    },
  );
}
