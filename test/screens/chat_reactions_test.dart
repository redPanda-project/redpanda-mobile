import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/domain/message_direction.dart';
import 'package:redpanda/domain/message_lifecycle.dart';
import 'package:redpanda/domain/reaction_choices.dart';
import 'package:redpanda/repositories/reaction_repository.dart';
import 'package:redpanda/repositories/sign_repository.dart';
import 'package:redpanda/screens/chat/chat_screen.dart';
import 'package:redpanda/screens/chat/reaction_pill.dart';
import 'package:redpanda/services/sign_service.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/group_seed.dart';
import '../helpers/test_database.dart';

class _ReadShown extends SignSwitchesNotifier {
  @override
  SignSwitches? build() => (readReceipts: true, showOnline: false);
}

void main() {
  late AppDatabase db;
  late FakeRedPandaClient client;
  var rows = 0;

  setUp(() async {
    db = createTestDatabase();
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

  Future<void> add(String content, {bool mine = false, String chat = 'mia'}) {
    final n = ++rows;
    return db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            conversationId: chat,
            content: content,
            timestamp: DateTime(2026, 6, 1, 8).add(Duration(minutes: n)),
            status: mine ? MessageStatus.delivered : MessageStatus.received,
            type: MessageType.text,
            direction: Value(
              mine ? MessageDirection.outgoing : MessageDirection.incoming,
            ),
            messageId: Value(netId(n)),
          ),
        );
  }

  Future<void> react(
    int target,
    ReactionKind kind, {
    String member = '',
    String chat = 'mia',
  }) => db
      .into(db.reactions)
      .insertOnConflictUpdate(
        ReactionRow(
          conversationId: chat,
          targetId: netId(target),
          memberId: member,
          kind: kind.index,
          sentAtMs: 1,
          reactionId: netId(1000 + kind.index),
          arrivedAt: DateTime(2026, 6, 1, 9),
        ),
      );

  Future<void> show(
    WidgetTester tester, {
    String chat = 'mia',
    double scale = 1,
    bool still = false,
    Stream<Map<String, MessageReactions>>? reactions,
    bool signs = false,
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
          if (reactions != null)
            reactionsProvider.overrideWith((ref, id) => reactions),
          if (signs) signSwitchesProvider.overrideWith(_ReadShown.new),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(scale),
              disableAnimations: still,
            ),
            child: child!,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  void narrow(WidgetTester tester) {
    tester.view
      ..physicalSize = const Size(320, 640)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  Finder inMenu(ReactionKind kind) => find.descendant(
    of: find.byType(BottomSheet),
    matching: find.text(reactionChoices[kind]!.sign),
  );
  Finder inPill(String text) =>
      find.descendant(of: find.byType(ReactionPill), matching: find.text(text));
  Future<int?> own() async => (await db.select(db.reactions).get())
      .where((r) => r.memberId == 'me')
      .firstOrNull
      ?.kind;
  Future<void> menu(WidgetTester tester, String text) async {
    await tester.longPress(find.text(text));
    await tester.pumpAndSettle();
  }

  testWidgets('the menu reacts, marks the own one and takes it back', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    narrow(tester);
    await add('hello');
    await show(tester, scale: 2);

    await menu(tester, 'hello');
    for (final choice in reactionChoices.values) {
      final size = tester.getSize(
        find
            .ancestor(
              of: find.text(choice.sign),
              matching: find.byType(InkResponse),
            )
            .first,
      );
      expect(size.width, greaterThanOrEqualTo(44), reason: choice.name);
      expect(size.height, greaterThanOrEqualTo(44), reason: choice.name);
    }
    expect(
      tester.getSemantics(find.bySemanticsLabel('Heart')),
      isSemantics(isButton: true, isSelected: false),
    );
    expect(tester.takeException(), isNull);
    await tester.tap(inMenu(ReactionKind.heart));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(await own(), ReactionKind.heart.index);
    expect(inPill('❤️'), findsOneWidget);

    await menu(tester, 'hello');
    expect(
      tester.getSemantics(find.bySemanticsLabel('Heart')),
      isSemantics(isSelected: true),
    );
    await tester.tap(inMenu(ReactionKind.heart));
    await tester.pumpAndSettle();
    expect(await own(), ReactionKind.none.index);
    expect(inPill('❤️'), findsNothing);
    await unmount(tester);
    semantics.dispose();
  });

  testWidgets('nothing to react with when out of the group', (tester) async {
    await seedGroup(db, isOut: true);
    await add('old news', chat: 'g');
    await show(tester, chat: 'g');

    await menu(tester, 'old news');
    expect(find.text('Info'), findsOneWidget);
    expect(inMenu(ReactionKind.heart), findsNothing);
    await unmount(tester);
  });

  testWidgets('the pill: fixed order, a number from two on, read aloud', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await add('hello');
    await react(1, ReactionKind.heart);
    await react(1, ReactionKind.thumbsUp, member: 'a');
    await react(1, ReactionKind.thumbsUp, member: 'b');
    await show(tester);

    final thumbs = tester.getTopLeft(inPill('👍 2'));
    final heart = tester.getTopLeft(inPill('❤️'));
    expect(thumbs.dx, lessThan(heart.dx));
    expect(
      find.bySemanticsLabel(RegExp(r'Reactions: 2 thumbs up, heart$')),
      findsOneWidget,
    );
    // It does what the bubble does.
    await tester.tap(inPill('👍 2'));
    await tester.pumpAndSettle();
    expect(find.text('Sent'), findsOneWidget);
    await unmount(tester);
    semantics.dispose();
  });

  testWidgets('the pill covers neither text nor time, narrow and large', (
    tester,
  ) async {
    narrow(tester);
    await add('A few words which fill more than one line', mine: true);
    for (final kind in reactionChoices.keys) {
      await react(1, kind, member: '${kind.index}');
      await react(1, kind, member: 'x${kind.index}');
    }
    await show(tester, scale: 2);

    final pill = tester.getRect(
      find.descendant(
        of: find.byType(ReactionPill),
        matching: find.byType(Container),
      ),
    );
    final text = tester.getRect(
      find.text('A few words which fill more than one line'),
    );
    final state = tester.getRect(find.text('Delivered'));
    expect(pill.top, greaterThanOrEqualTo(text.bottom));
    expect(pill.bottom, lessThanOrEqualTo(state.top));
    expect(pill.left, greaterThanOrEqualTo(0));
    expect(pill.right, lessThanOrEqualTo(320));
    expect(tester.takeException(), isNull);
    await unmount(tester);
  });

  double opacity(WidgetTester tester) => tester
      .widget<FadeTransition>(
        find.descendant(
          of: find.byType(ReactionPill),
          matching: find.byType(FadeTransition),
        ),
      )
      .opacity
      .value;

  /// Frames without time passing, until the pill is there.
  Future<void> untilPill(WidgetTester tester, String sign) async {
    for (var i = 0; i < 20 && inPill(sign).evaluate().isEmpty; i++) {
      await tester.pump();
    }
    expect(inPill(sign), findsOneWidget);
  }

  for (final still in [false, true]) {
    testWidgets('a reaction which comes in fades in; reduced motion: $still', (
      tester,
    ) async {
      await add('hello');
      await show(tester, still: still);

      await react(1, ReactionKind.heart);
      await untilPill(tester, '❤️');
      expect(opacity(tester), still ? 1 : lessThan(1));
      await tester.pumpAndSettle();
      expect(opacity(tester), 1);
      await unmount(tester);
    });
  }

  testWidgets('a reaction comes in under a held finger: the menu opens', (
    tester,
  ) async {
    await add('hello');
    await show(tester);

    final finger = await tester.startGesture(
      tester.getCenter(find.text('hello')),
    );
    await tester.pump(kLongPressTimeout ~/ 2);
    await react(1, ReactionKind.heart);
    await untilPill(tester, '❤️');
    expect(find.byType(BottomSheet), findsNothing);
    await tester.pump(kLongPressTimeout);
    await finger.up();
    await tester.pumpAndSettle();

    expect(inMenu(ReactionKind.heart), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('what is there when the chat opens does not fade', (
    tester,
  ) async {
    await add('hello');
    // The reactions are loaded after the messages.
    final loaded = StreamController<Map<String, MessageReactions>>();
    addTearDown(loaded.close);
    await show(tester, reactions: loaded.stream);
    expect(find.text('hello'), findsOneWidget);

    loaded.add({
      netId(1): const MessageReactions({ReactionKind.heart: 1}, null),
    });
    await untilPill(tester, '❤️');
    expect(opacity(tester), 1);
    await unmount(tester);
  });

  testWidgets('the reading place stands still when a reaction comes in', (
    tester,
  ) async {
    for (var i = 1; i <= 40; i++) {
      await add('message $i');
    }
    await show(tester);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 150));
    await tester.pumpAndSettle();
    final shown = [
      for (var i = 1; i <= 40; i++)
        if (find.text('message $i').hitTestable().evaluate().isNotEmpty) i,
    ];
    final lowest = shown.last;
    double top(int n) => tester.getTopLeft(find.text('message $n')).dy;

    // Below the view: nothing in it moves, and nothing counts as new.
    final before = [for (final n in shown) top(n)];
    await react(40, ReactionKind.heart);
    await tester.pumpAndSettle();
    expect([for (final n in shown) top(n)], before);
    expect(find.bySemanticsLabel(RegExp('new message')), findsNothing);

    // In the middle of the view: what is below it stays.
    final middle = shown[shown.length ~/ 2];
    final low = top(lowest - 1);
    await react(middle, ReactionKind.sad);
    await tester.pumpAndSettle();
    expect(inPill('😢'), findsOneWidget);
    expect(top(lowest - 1), low);
    await unmount(tester);
  });

  // What is cut off at the lower edge grows out of sight.
  for (final (name, lines) in [('cut off', 3), ('higher than the view', 80)]) {
    testWidgets('the reading place stands still: a bubble $name', (
      tester,
    ) async {
      for (var i = 1; i <= 20; i++) {
        await add('message $i');
      }
      final long = List.filled(lines, 'line').join('\n');
      await add(long);
      for (var i = 22; i <= 30; i++) {
        await add('message $i');
      }
      await show(tester);
      final view = tester.getRect(find.byType(CustomScrollView));
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      // Older ones come into view until the long one is cut by the lower
      // edge, a high one by about its half.
      for (var i = 0; i < 200; i++) {
        if (find.text(long).evaluate().isNotEmpty) {
          final rect = tester.getRect(find.text(long));
          final cut = rect.bottom - view.bottom;
          if (cut > (lines > 3 ? rect.height / 3 : 15)) break;
        }
        position.jumpTo(position.pixels + 20);
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(tester.getRect(find.text(long)).bottom, greaterThan(view.bottom));
      expect(tester.getRect(find.text(long)).top, lessThan(view.bottom));
      double top() => tester.getTopLeft(find.text(long)).dy;
      final before = top();

      await react(21, ReactionKind.heart);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(ReactionPill, skipOffstage: false),
          matching: find.text('❤️', skipOffstage: false),
          skipOffstage: false,
        ),
        findsOneWidget,
      );
      expect(top(), before);

      await react(21, ReactionKind.none);
      await tester.pumpAndSettle();
      expect(top(), before);
      await unmount(tester);
    });
  }

  testWidgets('little above a cut bubble: the oldest stays at the top', (
    tester,
  ) async {
    await add('oldest');
    await add(List.filled(80, 'line').join('\n'));
    for (var i = 3; i <= 11; i++) {
      await add('message $i');
    }
    await show(tester);
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    for (var i = 0; i < 30; i++) {
      position.jumpTo(position.pixels + 20);
      await tester.pump();
    }
    await tester.pumpAndSettle();

    await react(2, ReactionKind.heart);
    await tester.pumpAndSettle();
    for (var i = 0; i < 8; i++) {
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 600));
      await tester.pumpAndSettle();
    }

    // Under the bar, with its day above it.
    expect(tester.getTopLeft(find.text('oldest')).dy, lessThan(150));
    await unmount(tester);
  });

  testWidgets('a view with no room, the oldest message cut: no error', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(640, 360)
      ..devicePixelRatio = 1
      // The status bar; the bar below it leaves the list nothing.
      ..padding = const FakeViewPadding(top: 24)
      ..viewInsets = const FakeViewPadding(bottom: 200);
    addTearDown(tester.view.reset);
    final long = List.filled(40, 'line').join('\n');
    await add(long);
    for (var i = 2; i <= 4; i++) {
      await add('message $i');
    }
    await show(tester, scale: 2);
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    for (var i = 0; i < 30; i++) {
      position.jumpTo(position.pixels + 20);
      await tester.pump();
    }
    await tester.pumpAndSettle();
    final view = tester.getRect(find.byType(CustomScrollView));
    expect(tester.getRect(find.text(long)).bottom, greaterThan(view.bottom));

    await react(1, ReactionKind.heart);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    await unmount(tester);
  });

  testWidgets('a read own message is read aloud with its time and reaction', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await add('seen', mine: true);
    await (db.update(db.messages)).write(
      MessagesCompanion(
        readState: const Value(ReadState.readByContact),
        readAt: Value(DateTime(2026, 6, 1, 8, 30)),
      ),
    );
    await react(1, ReactionKind.heart);
    await show(tester, signs: true);

    expect(
      find.bySemanticsLabel(RegExp(r'Read .*8:30.*, Reactions: heart$')),
      findsOneWidget,
    );
    await unmount(tester);
    semantics.dispose();
  });
}
