import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/router.dart';
import 'package:redpanda/services/message_sync_service.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda/shared/widgets/new_message_host.dart';
import 'package:redpanda/shared/widgets/new_message_strip.dart';

import '../../helpers/test_database.dart';

void main() {
  const groupId = 'group-1';
  const miaMember = 'member-mia';

  late AppDatabase db;
  late StreamController<NewMessage> incoming;
  late GoRouter router;

  setUp(() async {
    db = createTestDatabase();
    incoming = StreamController<NewMessage>.broadcast();
    await db
        .into(db.channels)
        .insert(
          ChannelsCompanion.insert(
            conversationId: 'chan-mia',
            label: 'Mia',
            encryptionKey: '00' * 32,
            authPublicKey: '00' * 32,
          ),
        );
    await db
        .into(db.groupChannels)
        .insert(
          GroupChannelsCompanion.insert(
            groupId: groupId,
            label: 'Weekend hike',
            myMemberId: 'member-me',
            mySignSeed: '00' * 32,
            myX25519Priv: '00' * 32,
          ),
        );
    await db
        .into(db.groupMembers)
        .insert(
          GroupMembersCompanion.insert(
            groupId: groupId,
            memberId: miaMember,
            displayName: 'Mia',
            x25519Pub: '00' * 32,
            role: 1,
          ),
        );
    router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const Text('overview page')),
        GoRoute(
          path: '/chat/:id',
          builder: (_, state) => Text('chat ${state.pathParameters['id']}'),
        ),
        GoRoute(
          path: '/channels/:id/status',
          builder: (_, state) => Text('status ${state.pathParameters['id']}'),
        ),
        GoRoute(path: '/settings', builder: (_, _) => const Text('settings')),
      ],
    );
  });

  tearDown(() async {
    await incoming.close();
    await db.close();
  });

  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dbProvider.overrideWithValue(db),
          routerProvider.overrideWithValue(router),
          newMessagesProvider.overrideWithValue(incoming.stream),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          builder: (context, child) => NewMessageHost(child: child!),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  }

  List<String> stack() => [
    for (final match in router.routerDelegate.currentConfiguration.matches)
      match.matchedLocation,
  ];

  /// Lets the host collect, look the names up and slide the strip in.
  Future<void> arrive(WidgetTester tester, List<NewMessage> messages) async {
    messages.forEach(incoming.add);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 300));
  }

  const hello = NewMessage(conversationId: 'chan-mia', content: 'See you soon');

  testWidgets('shows nothing when no message arrives', (tester) async {
    await pumpApp(tester);
    await tester.pump(const Duration(seconds: 5));

    expect(find.byType(NewMessageStrip), findsNothing);
    await unmount(tester);
  });

  testWidgets('a message for a chat that is not open shows the chat name and '
      'the start of the text', (tester) async {
    await pumpApp(tester);
    await arrive(tester, [hello]);

    expect(find.byType(NewMessageStrip), findsOneWidget);
    expect(find.text('Mia'), findsOneWidget);
    expect(find.text('See you soon'), findsOneWidget);
    expect(
      find.bySemanticsLabel('New message, Mia, See you soon'),
      findsOneWidget,
    );
    await unmount(tester);
  });

  testWidgets('a group message shows the group and the sender', (tester) async {
    await pumpApp(tester);
    await arrive(tester, [
      const NewMessage(
        conversationId: groupId,
        content: 'Bring a towel',
        senderMemberId: miaMember,
      ),
    ]);

    expect(find.text('Weekend hike'), findsOneWidget);
    expect(find.text('Mia: Bring a towel'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('shows on other pages as well', (tester) async {
    await pumpApp(tester);
    unawaited(router.push('/settings'));
    await tester.pumpAndSettle();

    await arrive(tester, [hello]);

    expect(find.text('settings'), findsOneWidget);
    expect(find.byType(NewMessageStrip), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('shows nothing in the chat that is open', (tester) async {
    await pumpApp(tester);
    unawaited(router.push('/chat/chan-mia'));
    await tester.pumpAndSettle();

    await arrive(tester, [hello]);

    expect(find.byType(NewMessageStrip), findsNothing);
    await unmount(tester);
  });

  testWidgets('shows in another chat than the open one', (tester) async {
    await pumpApp(tester);
    unawaited(router.push('/chat/$groupId'));
    await tester.pumpAndSettle();

    await arrive(tester, [hello]);

    expect(find.byType(NewMessageStrip), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('a chat with another page on top does not count as open', (
    tester,
  ) async {
    await pumpApp(tester);
    unawaited(router.push('/chat/chan-mia'));
    await tester.pumpAndSettle();
    unawaited(router.push('/channels/chan-mia/status'));
    await tester.pumpAndSettle();

    await arrive(tester, [hello]);
    expect(find.byType(NewMessageStrip), findsOneWidget);

    await tester.tap(find.byType(NewMessageStrip));
    await tester.pumpAndSettle();

    expect(stack(), ['/', '/chat/chan-mia']);
    expect(find.text('chat chan-mia'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('tapping opens the chat from the overview', (tester) async {
    await pumpApp(tester);
    await arrive(tester, [hello]);

    await tester.tap(find.byType(NewMessageStrip));
    await tester.pumpAndSettle();

    expect(stack(), ['/', '/chat/chan-mia']);
    expect(find.byType(NewMessageStrip), findsNothing);
    await unmount(tester);
  });

  testWidgets('tapping from another chat leaves one chat page', (tester) async {
    await pumpApp(tester);
    unawaited(router.push('/chat/$groupId'));
    await tester.pumpAndSettle();
    await arrive(tester, [hello]);

    await tester.tap(find.byType(NewMessageStrip));
    await tester.pumpAndSettle();

    expect(stack(), ['/', '/chat/chan-mia']);
    await unmount(tester);
  });

  testWidgets('several messages at once make one strip', (tester) async {
    await pumpApp(tester);
    await arrive(tester, [
      hello,
      const NewMessage(conversationId: 'chan-mia', content: 'Are you there?'),
      const NewMessage(conversationId: 'chan-mia', content: 'Hello?'),
    ]);

    expect(find.byType(NewMessageStrip), findsOneWidget);
    expect(find.text('3 new messages'), findsOneWidget);
    expect(find.text('Mia'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('a burst from several chats opens the overview on tap', (
    tester,
  ) async {
    await pumpApp(tester);
    unawaited(router.push('/settings'));
    await tester.pumpAndSettle();
    await arrive(tester, [
      hello,
      const NewMessage(
        conversationId: groupId,
        content: 'Hi',
        senderMemberId: miaMember,
      ),
    ]);
    expect(find.text('2 new messages'), findsOneWidget);

    await tester.tap(find.byType(NewMessageStrip));
    await tester.pumpAndSettle();

    expect(stack(), ['/']);
    await unmount(tester);
  });

  testWidgets('goes away by itself after a few seconds', (tester) async {
    await pumpApp(tester);
    await arrive(tester, [hello]);
    expect(find.byType(NewMessageStrip), findsOneWidget);

    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(NewMessageStrip), findsNothing);
    await unmount(tester);
  });

  testWidgets('swiping it away closes it', (tester) async {
    await pumpApp(tester);
    await arrive(tester, [hello]);

    await tester.fling(
      find.byType(NewMessageStrip),
      const Offset(0, -200),
      1000,
    );
    await tester.pumpAndSettle();

    expect(find.byType(NewMessageStrip), findsNothing);
    expect(stack(), ['/']);
    await unmount(tester);
  });

  testWidgets('keeps clear of the notch', (tester) async {
    await pumpApp(tester);
    tester.view.padding = const FakeViewPadding(top: 47);
    tester.view.viewPadding = const FakeViewPadding(top: 47);
    await tester.pump();
    await arrive(tester, [hello]);

    expect(
      tester.getTopLeft(find.byType(NewMessageStrip)).dy,
      greaterThanOrEqualTo(0),
    );
    expect(
      tester.getTopLeft(find.byType(InkWell)).dy,
      greaterThanOrEqualTo(47),
    );
    await unmount(tester);
  });
}
