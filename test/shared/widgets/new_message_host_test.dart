import 'package:flutter/semantics.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';
import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/router.dart';
import 'package:redpanda/services/message_sync_service.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda/shared/widgets/chat_avatar.dart';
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
          builder: (_, state) => Scaffold(
            body: Column(
              children: [
                Text('chat ${state.pathParameters['id']}'),
                TextField(key: ValueKey('draft ${state.pathParameters['id']}')),
              ],
            ),
          ),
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

  const hello = NewMessage(
    conversationId: 'chan-mia',
    body: MessageBody(text: 'See you soon'),
  );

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

  testWidgets('a picture message says Photo, with its caption', (tester) async {
    final picture = ShownPicture(
      key: Uint8List(32),
      size: 1,
      sha256: Uint8List(32),
      place: MailboxPieces(id: Uint8List(16), count: 1, pieceSize: 256),
    );
    for (final (caption, line) in [('', 'Photo'), ('lake', 'Photo: lake')]) {
      await pumpApp(tester);
      await arrive(tester, [
        NewMessage(
          conversationId: hello.conversationId,
          body: MessageBody(text: caption, picture: picture),
        ),
      ]);
      expect(find.text(line), findsOneWidget);
      await unmount(tester);
    }
  });

  testWidgets('a group message shows the group and the sender', (tester) async {
    await pumpApp(tester);
    await arrive(tester, [
      const NewMessage(
        conversationId: groupId,
        body: MessageBody(text: 'Bring a towel'),
        senderMemberId: miaMember,
      ),
    ]);

    expect(find.text('Weekend hike'), findsOneWidget);
    expect(find.text('Mia: Bring a towel'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('the creator of a group, listed as "Me", is not called so', (
    tester,
  ) async {
    await db
        .into(db.groupMembers)
        .insert(
          GroupMembersCompanion.insert(
            groupId: groupId,
            memberId: 'member-first',
            displayName: 'Me',
            x25519Pub: '00' * 32,
            role: 0,
          ),
        );
    await pumpApp(tester);
    await arrive(tester, [
      const NewMessage(
        conversationId: groupId,
        body: MessageBody(text: 'hello'),
        senderMemberId: 'member-first',
      ),
    ]);

    expect(find.text('Admin: hello'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('the picture is that of the one chat, none of several', (
    tester,
  ) async {
    await pumpApp(tester);
    await arrive(tester, [hello]);
    expect(find.byType(ChatAvatar), findsOneWidget);
    expect(find.text('M'), findsOneWidget);

    await arrive(tester, [
      const NewMessage(
        conversationId: groupId,
        body: MessageBody(text: 'Bring a towel'),
      ),
    ]);
    expect(find.byType(ChatAvatar), findsNothing);
    expect(find.byIcon(Icons.forum_outlined), findsOneWidget);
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

  testWidgets('tapping from another chat opens on top and keeps its draft', (
    tester,
  ) async {
    await pumpApp(tester);
    unawaited(router.push('/chat/$groupId'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('draft group-1')), 'abc');
    await arrive(tester, [hello]);

    await tester.tap(find.byType(NewMessageStrip));
    await tester.pumpAndSettle();

    expect(stack(), ['/', '/chat/$groupId', '/chat/chan-mia']);
    router.pop();
    await tester.pumpAndSettle();
    expect(find.text('abc'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('tapping returns to the chat below another page, draft intact', (
    tester,
  ) async {
    await pumpApp(tester);
    unawaited(router.push('/chat/chan-mia'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'half a sentence');
    unawaited(router.push('/channels/chan-mia/status'));
    await tester.pumpAndSettle();
    await arrive(tester, [hello]);

    await tester.tap(find.byType(NewMessageStrip));
    await tester.pumpAndSettle();

    expect(stack(), ['/', '/chat/chan-mia']);
    expect(find.text('half a sentence'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('tapping leaves a page which is not one of the router, as the '
      'full view of a picture', (tester) async {
    await pumpApp(tester);
    unawaited(router.push('/chat/chan-mia'));
    await tester.pumpAndSettle();
    unawaited(router.push('/chat/other'));
    await tester.pumpAndSettle();
    unawaited(
      Navigator.of(
        tester.element(find.text('chat other')),
        rootNavigator: true,
      ).push(MaterialPageRoute<void>(builder: (_) => const Text('picture'))),
    );
    await tester.pumpAndSettle();
    await arrive(tester, [hello]);

    await tester.tap(find.byType(NewMessageStrip));
    await tester.pumpAndSettle();

    expect(stack(), ['/', '/chat/chan-mia']);
    expect(find.text('chat chan-mia'), findsOneWidget);
    expect(find.text('picture'), findsNothing);
    await unmount(tester);
  });

  testWidgets('several messages at once make one strip', (tester) async {
    await pumpApp(tester);
    await arrive(tester, [
      hello,
      const NewMessage(
        conversationId: 'chan-mia',
        body: MessageBody(text: 'Are you there?'),
      ),
      const NewMessage(
        conversationId: 'chan-mia',
        body: MessageBody(text: 'Hello?'),
      ),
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
        body: MessageBody(text: 'Hi'),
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

  testWidgets('messages that arrive in the background show one strip on '
      'return', (tester) async {
    await pumpApp(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await arrive(tester, [hello, hello]);
    await tester.pump(const Duration(seconds: 10));
    expect(find.byType(NewMessageStrip), findsNothing);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('2 new messages'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('background messages for the chat on screen show nothing on '
      'return', (tester) async {
    await pumpApp(tester);
    unawaited(router.push('/chat/chan-mia'));
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await arrive(tester, [hello]);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(NewMessageStrip), findsNothing);
    await unmount(tester);
  });

  testWidgets('a later message is added to the strip that is up', (
    tester,
  ) async {
    await pumpApp(tester);
    await arrive(tester, [hello, hello, hello]);
    expect(find.text('3 new messages'), findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
    await arrive(tester, [hello]);

    expect(find.text('4 new messages'), findsOneWidget);
    // The time starts over: still there 3 s after the last one.
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('4 new messages'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(NewMessageStrip), findsNothing);
    await unmount(tester);
  });

  testWidgets('the strip goes when its chat comes into view', (tester) async {
    await pumpApp(tester);
    await arrive(tester, [hello]);
    expect(find.byType(NewMessageStrip), findsOneWidget);

    unawaited(router.push('/chat/chan-mia'));
    await tester.pumpAndSettle();

    expect(find.byType(NewMessageStrip), findsNothing);
    await unmount(tester);
  });

  testWidgets('messages of an unknown chat are dropped, also in a burst', (
    tester,
  ) async {
    await pumpApp(tester);
    await arrive(tester, [
      hello,
      const NewMessage(
        conversationId: 'gone',
        body: MessageBody(text: 'ghost'),
      ),
    ]);

    expect(find.text('See you soon'), findsOneWidget);
    expect(find.text('2 new messages'), findsNothing);
    await unmount(tester);
  });

  testWidgets('screen readers get a button that can be dismissed', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pumpApp(tester);
    await arrive(tester, [hello]);

    final data = tester
        .getSemantics(find.bySemanticsLabel('New message, Mia, See you soon'))
        .getSemanticsData();

    expect(data.hasAction(SemanticsAction.dismiss), isTrue);
    expect(data.hasAction(SemanticsAction.tap), isTrue);
    expect(data.flagsCollection.isButton, isTrue);
    semantics.dispose();
    await unmount(tester);
  });

  testWidgets('does not slide when the system asks for less motion', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await pumpApp(tester);
    await arrive(tester, [hello]);

    expect(
      find.ancestor(
        of: find.byType(Dismissible),
        matching: find.byType(SlideTransition),
      ),
      findsNothing,
    );
    await unmount(tester);
  });

  testWidgets('tapping closes a dialog on the page above the chat', (
    tester,
  ) async {
    await pumpApp(tester);
    unawaited(router.push('/chat/chan-mia'));
    await tester.pumpAndSettle();
    unawaited(router.push('/channels/chan-mia/status'));
    await tester.pumpAndSettle();
    unawaited(
      showDialog<void>(
        context: tester.element(find.text('status chan-mia')),
        builder: (_) => const AlertDialog(title: Text('Really?')),
      ),
    );
    await tester.pumpAndSettle();
    await arrive(tester, [hello]);

    await tester.tap(find.byType(NewMessageStrip));
    await tester.pumpAndSettle();

    expect(find.text('Really?'), findsNothing);
    expect(stack(), ['/', '/chat/chan-mia']);
    await unmount(tester);
  });

  void background(WidgetTester tester) {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
  }

  Future<void> foreground(WidgetTester tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('a pause inside the collect window keeps the messages for the '
      'return', (tester) async {
    await pumpApp(tester);
    incoming.add(hello);
    await tester.pump(const Duration(milliseconds: 100));
    background(tester);
    await tester.pump(const Duration(seconds: 2));
    expect(find.byType(NewMessageStrip), findsNothing);

    await foreground(tester);

    expect(find.text('See you soon'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('a strip that is up when the app is paused comes back on '
      'return', (tester) async {
    await pumpApp(tester);
    await arrive(tester, [hello, hello]);
    expect(find.text('2 new messages'), findsOneWidget);

    background(tester);
    // No frames are drawn while paused, so only the return can tell.
    await tester.pump(const Duration(seconds: 10));
    await foreground(tester);

    expect(find.text('2 new messages'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('steady traffic keeps the strip up for 10 s at most', (
    tester,
  ) async {
    await pumpApp(tester);
    await arrive(tester, [hello]);
    await tester.pump(const Duration(seconds: 3));
    await arrive(tester, [hello]);
    await tester.pump(const Duration(seconds: 3));
    await arrive(tester, [hello]);
    expect(find.text('3 new messages'), findsOneWidget);

    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(NewMessageStrip), findsNothing);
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
