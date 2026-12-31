import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/message_direction.dart';
import 'package:redpanda/domain/message_lifecycle.dart';
import 'package:redpanda/main.dart';
import 'package:redpanda/router.dart';
import 'package:redpanda/screens/chat/chat_screen.dart';
import 'package:redpanda/screens/chat/reply.dart';
import 'package:redpanda/screens/home/home_screen.dart';
import 'package:redpanda/screens/pairing/aurora_sky.dart';
import 'package:redpanda/services/group_service.dart';
import 'package:redpanda/shared/page_on_top.dart';
import 'package:redpanda/shared/providers.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/test_database.dart';

/// Back by a drag from the left edge, with the app's router and theme.
void main() {
  late AppDatabase db;
  late FakeRedPandaClient client;
  late ProviderContainer container;
  late GoRouter router;

  setUp(() {
    // Drawing the program in software takes seconds for each frame.
    AuroraSky.load = (_) async => throw StateError('not in this test');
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

  Future<void> start(WidgetTester tester) async {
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
            label: 'Mia',
            encryptionKey: '00' * 32,
            authPublicKey: '00' * 32,
            channelSecret: Value('00' * 32),
          ),
        );
    await db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            conversationId: 'mia',
            content: 'pull me',
            timestamp: DateTime(2026, 6, 1, 8),
            status: MessageStatus.received,
            type: 0,
            direction: const Value(MessageDirection.incoming),
            messageId: Value('ab' * 16),
          ),
        );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dbProvider.overrideWithValue(db),
          redPandaClientProvider.overrideWithValue(client),
        ],
        child: const MyApp(),
      ),
    );
    container = ProviderScope.containerOf(tester.element(find.byType(MyApp)));
    router = container.read(routerProvider);
    await settle(tester);
    router.go('/');
    await settle(tester);
    unawaited(router.push('/chat/mia'));
    await settle(tester);
  }

  Future<void> end(WidgetTester tester) async {
    await tester.runAsync(container.read(groupServiceProvider).stop);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
    await client.disconnect();
    await db.close();
  }

  /// A finger which goes [by] to the right from [from], at an easy pace.
  Future<void> pull(WidgetTester tester, Offset from, double by) async {
    await tester.timedDragFrom(from, Offset(by, 0), const Duration(seconds: 1));
    await settle(tester);
  }

  /// In the strip at the left edge, on the line of the message.
  Offset edge(WidgetTester tester, [double x = 10]) =>
      Offset(x, tester.getCenter(find.text('pull me')).dy);

  testWidgets('from the chat to the overview, which comes along; the draft '
      'stays and the keyboard goes', (tester) async {
    await start(tester);
    await tester.enterText(find.byType(TextField), 'half a sentence');
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue);

    final finger = await tester.startGesture(edge(tester));
    for (var i = 0; i < 10; i++) {
      await finger.moveBy(
        const Offset(60, 0),
        timeStamp: Duration(milliseconds: 100 * i),
      );
      await tester.pump();
    }
    // Part of the overview is still to the left of the screen.
    expect(tester.getTopLeft(find.byType(HomeScreen)).dx, lessThan(0));
    await finger.up(timeStamp: const Duration(seconds: 1));
    await settle(tester);

    expect(pageStack(router), ['/']);
    expect(tester.testTextInput.isVisible, isFalse);
    final state = await db.select(db.chatStates).getSingle();
    expect(state.draft, 'half a sentence');
    await end(tester);
  });

  testWidgets('a short pull from the edge stays and quotes nothing', (
    tester,
  ) async {
    await start(tester);

    // On the bubble, which begins left of this.
    await pull(tester, edge(tester, 18), 100);

    expect(pageStack(router), ['/', '/chat/mia']);
    expect(find.byType(ReplyPreview), findsNothing);
    await end(tester);
  });

  testWidgets('at a notch the wider strip goes back and quotes nothing', (
    tester,
  ) async {
    await start(tester);
    // 3 px to one: a strip of 60.
    tester.view.padding = const FakeViewPadding(left: 180);
    addTearDown(tester.view.reset);
    await settle(tester);

    await pull(tester, edge(tester, 45), 100);
    expect(pageStack(router), ['/', '/chat/mia']);
    expect(find.byType(ReplyPreview), findsNothing);

    await pull(tester, edge(tester, 45), 600);
    expect(pageStack(router), ['/']);
    await end(tester);
  });

  testWidgets('a touch the system takes over leaves one way back', (
    tester,
  ) async {
    await start(tester);

    // What Android does with its own gesture: cancel, then "back".
    final finger = await tester.startGesture(edge(tester));
    await finger.moveBy(const Offset(30, 0));
    await finger.moveBy(const Offset(30, 0));
    await tester.pump();
    // The page took it: it moved.
    expect(tester.getTopLeft(find.byType(ChatScreen)).dx, greaterThan(0));
    await finger.cancel();
    await settle(tester);
    expect(pageStack(router), ['/', '/chat/mia']);

    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(pageStack(router), ['/']);
    await end(tester);
  });

  for (final page in ['words', 'status', 'doctor']) {
    testWidgets('from "$page" to the chat', (tester) async {
      await start(tester);
      unawaited(router.push('/channels/mia/$page'));
      await settle(tester);

      await pull(tester, const Offset(10, 300), 600);

      expect(pageStack(router), ['/', '/chat/mia']);
      await end(tester);
    });
  }
}
