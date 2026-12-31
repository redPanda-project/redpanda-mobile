import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/domain/message_direction.dart';
import 'package:redpanda/domain/message_lifecycle.dart';
import 'package:redpanda/repositories/channel_repository.dart';
import 'package:redpanda/router.dart';
import 'package:redpanda/repositories/chat_state_repository.dart';
import 'package:redpanda/screens/chat/chat_screen.dart';
import 'package:redpanda/screens/home/chat_row.dart';
import 'package:redpanda/screens/home/chat_time.dart';
import 'package:redpanda/screens/home/home_screen.dart';
import 'package:redpanda/services/channel_health.dart';
import 'package:redpanda/services/field_diagnostics.dart';
import 'package:redpanda/shared/app_theme.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/test_database.dart';

void main() {
  late AppDatabase db;
  late FakeRedPandaClient client;
  late GoRouter router;

  setUp(() {
    db = createTestDatabase();
    client = FakeRedPandaClient();
    router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const HomeScreen()),
        GoRoute(
          path: '/chat/:id',
          builder: (_, state) =>
              ChatScreen(conversationId: state.pathParameters['id']!),
        ),
        for (final path in [
          '/channels/join',
          '/channels/create',
          '/groups/create',
          '/settings',
          '/network',
        ])
          GoRoute(path: path, builder: (_, _) => Text('page $path')),
        // Leaves the page below in view, so that one goes on rebuilding.
        GoRoute(
          path: '/over',
          pageBuilder: (_, _) => CustomTransitionPage<void>(
            opaque: false,
            child: const Text('page over'),
            transitionsBuilder: (_, _, _, child) => child,
          ),
        ),
      ],
    );
  });

  tearDown(() async {
    await client.disconnect();
    await db.close();
  });

  /// Adds a channel, last added at [minute], and returns its id (derived from
  /// its key, as in the app).
  Future<String> channel(
    WidgetTester tester,
    String label,
    int n, {
    int minute = 0,
  }) async {
    return (await tester.runAsync(() async {
      final channel = await Channel.fromSecret(
        label,
        List.filled(32, n),
        isCreator: true,
      );
      await DriftChannelRepository(db).addChannel(channel);
      await (db.update(
        db.channels,
      )..where((t) => t.conversationId.equals(channel.id))).write(
        ChannelsCompanion(lastSeen: Value(DateTime(2026, 1, 1, 8, minute))),
      );
      return channel.id;
    }))!;
  }

  Future<void> group(String id, String label, {bool isOut = false}) => db
      .into(db.groupChannels)
      .insert(
        GroupChannelsCompanion.insert(
          groupId: id,
          label: label,
          myMemberId: 'me',
          mySignSeed: '00' * 32,
          myX25519Priv: '00' * 32,
          keyEpoch: const Value(1),
          createdAt: Value(DateTime(2026, 1, 1, 9)),
          isOut: Value(isOut),
        ),
      );

  Future<void> message(
    String conversation,
    String content, {
    int minute = 0,
    DateTime? at,
    bool mine = false,
    int? status,
    int type = MessageType.text,
  }) => db
      .into(db.messages)
      .insert(
        MessagesCompanion.insert(
          conversationId: conversation,
          content: content,
          timestamp: at ?? DateTime(2026, 1, 1, 12, minute),
          status:
              status ?? (mine ? MessageStatus.routed : MessageStatus.received),
          type: type,
          direction: Value(
            mine ? MessageDirection.outgoing : MessageDirection.incoming,
          ),
        ),
      );

  /// Lets the database streams deliver.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> pump(
    WidgetTester tester, {
    double textScale = 1,
    bool diagnostics = false,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dbProvider.overrideWithValue(db),
          redPandaClientProvider.overrideWithValue(client),
          routerProvider.overrideWithValue(router),
          if (diagnostics)
            fieldDiagnosticsProvider.overrideWithBuild(
              (ref, self) => const FieldDiagnosticsState(
                available: true,
                enabled: true,
                deviceName: '',
                buffered: 0,
                uploaded: 0,
                uploadFailures: 0,
                uploadsActive: true,
              ),
            ),
          channelHealthProvider.overrideWith(
            (ref, id) => const ChannelHealth(ChannelHealthLevel.healthy, []),
          ),
        ],
        child: MaterialApp.router(
          theme: buildAppTheme(Brightness.light),
          routerConfig: router,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  }

  for (final (option, path) in [
    ('Scan a code', '/channels/join'),
    ('Show my code', '/channels/create'),
    ('New group', '/groups/create'),
  ]) {
    testWidgets('the plus offers "$option"', (tester) async {
      // Without any chat the two ways stand in the page itself.
      await channel(tester, 'Mia', 1);
      await pump(tester);

      await tester.tap(find.byTooltip('New chat or group'));
      await tester.pumpAndSettle();
      expect(find.text('Start something new'), findsOneWidget);
      await tester.tap(find.text(option));
      await tester.pumpAndSettle();

      expect(find.text('page $path'), findsOneWidget);
      await unmount(tester);
    });
  }

  testWidgets('unread messages are counted until the chat was open', (
    tester,
  ) async {
    final mia = await channel(tester, 'Mia', 1);
    await message(mia, 'one', minute: 1);
    await message(mia, 'two', minute: 2);
    await message(mia, 'mine', mine: true);
    await message(mia, '{"by":"ben"}', type: MessageType.groupChange);

    await pump(tester);
    expect(find.text('2'), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp(r'Mia[\s\S]*2 new messages')),
      findsOneWidget,
    );

    await tester.tap(find.text('Mia'));
    await settle(tester);
    router.pop();
    await settle(tester);

    expect(find.text('2'), findsNothing);
    await unmount(tester);
  });

  testWidgets('a message that arrives while the list is scrolled up is unread '
      'until the list is at the end', (tester) async {
    final mia = await channel(tester, 'Mia', 1);
    for (var i = 0; i < 40; i++) {
      await message(mia, 'message $i', minute: i);
    }
    await pump(tester);
    await tester.tap(find.text('Mia'));
    await settle(tester);

    Future<int> readUpTo() async => (await tester.runAsync(
      () => db.select(db.chatStates).getSingle(),
    ))!.readUpTo;
    final before = await readUpTo();

    await tester.drag(find.byType(CustomScrollView), const Offset(0, 600));
    await settle(tester);
    await tester.runAsync(() => message(mia, 'late', minute: 50));
    await settle(tester);
    expect(await readUpTo(), before);

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -3000));
    await settle(tester);
    expect(await readUpTo(), before + 1);
    await unmount(tester);
  });

  testWidgets('the connection line and the rows are buttons to a screen '
      'reader', (tester) async {
    client.connectionStatusOverride = Stream.value(ConnectionStatus.offline);
    await channel(tester, 'Mia', 1);
    await pump(tester);

    expect(
      tester.getSemantics(find.bySemanticsLabel('Connection: Offline')),
      isSemantics(isButton: true, hasTapAction: true),
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel(RegExp('Mia'))),
      isSemantics(isButton: true, hasTapAction: true),
    );
    await unmount(tester);
  });

  testWidgets('the settings symbol leads on, and nothing says "Online"', (
    tester,
  ) async {
    await channel(tester, 'Mia', 1);
    await pump(tester);
    expect(find.text('Online'), findsNothing);
    expect(find.bySemanticsLabel(RegExp('Connection')), findsNothing);
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('page /settings'), findsOneWidget);
    await unmount(tester);
  });

  for (final (status, words) in [
    (ConnectionStatus.connecting, 'Connecting…'),
    (ConnectionStatus.offline, 'Offline'),
  ]) {
    testWidgets('"$words" stands below the title and leads to the network', (
      tester,
    ) async {
      client.connectionStatusOverride = Stream.value(status);
      await channel(tester, 'Mia', 1);
      await pump(tester);
      expect(
        tester.getTopLeft(find.text(words)).dy,
        greaterThan(tester.getBottomLeft(find.text('Chats')).dy - 1),
      );
      // No loose gap, and still enough to tap.
      final button = tester.getSize(
        find.bySemanticsLabel('Connection: $words'),
      );
      expect(button.height, greaterThanOrEqualTo(48));
      expect(
        tester.getTopLeft(find.byType(ChatRow)).dy -
            tester.getBottomLeft(find.text(words)).dy,
        lessThanOrEqualTo(10),
      );
      await tester.tap(find.text(words));
      await tester.pumpAndSettle();
      expect(find.text('page /network'), findsOneWidget);
      await unmount(tester);
    });
  }

  testWidgets('"Update required" stands below the title, beside the state '
      'of the connection, and leads nowhere', (tester) async {
    client.connectionStatusOverride = Stream.value(ConnectionStatus.offline);
    await channel(tester, 'Mia', 1);
    await pump(tester);
    expect(find.text('Update required'), findsNothing);
    client.stateController.add(
      const CryptoPolicyStatus(epoch: 2, updateRequired: true),
    );
    await settle(tester);
    expect(find.text('Offline'), findsOneWidget);
    await tester.tap(find.text('Update required'));
    await tester.pumpAndSettle();
    expect(find.text('page /network'), findsNothing);
    await tester.tap(find.text('Offline'));
    await tester.pumpAndSettle();
    expect(find.text('page /network'), findsOneWidget);
    await unmount(tester);
  });

  for (final offline in [false, true]) {
    testWidgets('the large title gives way to one in the bar and comes back'
        '${offline ? ', with the state below it' : ''}', (tester) async {
      tester.view
        ..physicalSize = const Size(390, 500)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      if (offline) {
        client.connectionStatusOverride = Stream.value(
          ConnectionStatus.offline,
        );
      }
      for (var i = 0; i < 12; i++) {
        await channel(tester, 'Chat $i', i + 1);
      }
      await pump(tester);
      Finder inBar(String text) =>
          find.descendant(of: find.byType(AppBar), matching: find.text(text));
      expect(find.text('Chats'), findsOneWidget);
      expect(inBar('Chats'), findsNothing);
      expect(inBar('Offline'), findsNothing);

      final list = find.byType(CustomScrollView);
      // Just past the large title, which the state line stands below.
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      position.jumpTo(
        tester.getBottomLeft(find.text('Chats')).dy -
            tester.getBottomLeft(find.byType(AppBar)).dy,
      );
      await settle(tester);
      expect(inBar('Chats'), findsOneWidget);

      await tester.drag(list, const Offset(0, -600));
      await settle(tester);
      expect(inBar('Chats'), findsOneWidget);
      expect(inBar('Offline'), offline ? findsOneWidget : findsNothing);
      // The bar stays, with what it offers.
      expect(find.byTooltip('New chat or group'), findsOneWidget);

      await tester.drag(list, const Offset(0, 900));
      await settle(tester);
      expect(inBar('Chats'), findsNothing);
      expect(find.text('Chats'), findsOneWidget);
      await unmount(tester);
    });
  }

  testWidgets('the title in the bar is not cut at 320 px, text scale 2 and '
      'with diagnostics on', (tester) async {
    tester.view
      ..physicalSize = const Size(320, 500)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    client.connectionStatusOverride = Stream.value(ConnectionStatus.offline);
    for (var i = 0; i < 6; i++) {
      await channel(tester, 'Chat $i', i + 1);
    }
    await pump(tester, textScale: 2, diagnostics: true);
    expect(tester.takeException(), isNull);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -600));
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(
      find.byKey(const Key('field-diagnostics-indicator')),
      findsOneWidget,
    );
    final title = find.descendant(
      of: find.byType(AppBar),
      matching: find.text('Chats'),
    );
    expect(
      tester.renderObject<RenderParagraph>(title).didExceedMaxLines,
      isFalse,
    );
    final shown = tester.getRect(title);
    final indicator = tester.getRect(
      find.byKey(const Key('field-diagnostics-indicator')),
    );
    expect(shown.width, greaterThan(0));
    expect(shown.right, lessThanOrEqualTo(indicator.left));
    // All of it in the width it is given, on one line.
    final paragraph = tester.renderObject<RenderParagraph>(title);
    expect(
      paragraph.size.width,
      greaterThanOrEqualTo(
        paragraph.getMaxIntrinsicWidth(double.infinity) - 0.5,
      ),
    );
    await unmount(tester);
  });

  testWidgets('the plus stands at the top right and offers all three', (
    tester,
  ) async {
    await channel(tester, 'Mia', 1);
    await pump(tester);
    final plus = find.byTooltip('New chat or group');
    final size = tester.getSize(plus);
    expect(size.width, greaterThanOrEqualTo(48));
    expect(size.height, greaterThanOrEqualTo(48));
    expect(tester.getCenter(plus).dy, lessThan(100));
    expect(
      tester.getCenter(plus).dx,
      greaterThan(tester.getCenter(find.byTooltip('Settings')).dx),
    );
    expect(find.byType(FloatingActionButton), findsNothing);

    await tester.tap(plus);
    await tester.pumpAndSettle();
    for (final entry in ['Scan a code', 'Show my code', 'New group']) {
      expect(find.text(entry), findsOneWidget);
    }
    await unmount(tester);
  });

  testWidgets('a message is not read while another page covers its chat or '
      'the app is in the background', (tester) async {
    final mia = await channel(tester, 'Mia', 1);
    await pump(tester);
    await tester.tap(find.text('Mia'));
    await settle(tester);

    Future<int> unread() async {
      final row = await tester.runAsync(
        () => db.select(db.chatStates).getSingleOrNull(),
      );
      final ids = await tester.runAsync(() => db.select(db.messages).get());
      return ids!.where((m) => m.id > (row?.readUpTo ?? 0)).length;
    }

    router.push('/over');
    await settle(tester);
    await tester.runAsync(() => message(mia, 'covered'));
    await settle(tester);
    expect(await unread(), 1);
    router.pop();
    await settle(tester);
    expect(await unread(), 0);

    void lifecycle(List<AppLifecycleState> states) =>
        states.forEach(tester.binding.handleAppLifecycleStateChanged);
    lifecycle([
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]);
    await tester.runAsync(() => message(mia, 'away'));
    await settle(tester);
    expect(await unread(), 1);
    lifecycle([
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]);
    await settle(tester);
    expect(await unread(), 0);
    await unmount(tester);
  });

  testWidgets('what arrives while reading further up is read with the button '
      'back down', (tester) async {
    final mia = await channel(tester, 'Mia', 1);
    for (var i = 0; i < 40; i++) {
      await message(mia, 'message $i', minute: i);
    }
    await pump(tester);
    await tester.tap(find.text('Mia'));
    await settle(tester);

    Future<int> readUpTo() async => (await tester.runAsync(
      () => db.select(db.chatStates).getSingle(),
    ))!.readUpTo;
    final before = await readUpTo();

    await tester.drag(find.byType(CustomScrollView), const Offset(0, 600));
    await settle(tester);
    await tester.runAsync(() => message(mia, 'late', minute: 50));
    await settle(tester);
    expect(await readUpTo(), before);

    await tester.tap(find.byTooltip('Jump to the newest message'));
    await settle(tester);
    expect(await readUpTo(), before + 1);
    await unmount(tester);
  });

  testWidgets('a draft stands in the row unless the chat has unread '
      'messages', (tester) async {
    final mia = await channel(tester, 'Mia', 1);
    final ben = await channel(tester, 'Ben', 2);
    await message(ben, 'new from Ben', minute: 1);
    await tester.runAsync(() async {
      await ChatStateRepository(db).setDraft(mia, 'see you');
      await ChatStateRepository(db).setDraft(ben, 'later');
    });

    await pump(tester);

    expect(find.text('Draft: see you'), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp(r'Mia[\s\S]*Draft: see you')),
      findsOneWidget,
    );
    expect(find.text('new from Ben'), findsOneWidget);
    expect(find.textContaining('later'), findsNothing);
    await unmount(tester);
  });

  testWidgets('groups and contacts are one list, the newest first', (
    tester,
  ) async {
    final mia = await channel(tester, 'Mia', 1, minute: 1);
    final ben = await channel(tester, 'Ben', 2, minute: 2);
    await channel(tester, 'Nora', 3, minute: 3);
    await group('hike', 'Weekend hike');
    await message(ben, 'earlier', minute: 1);
    await message('hike', 'later', minute: 5);
    await message(mia, 'latest', minute: 9);

    await pump(tester);

    final top = [
      for (final name in ['Mia', 'Weekend hike', 'Ben', 'Nora'])
        tester.getTopLeft(find.text(name)).dy,
    ];
    expect(top, [...top]..sort());
    await unmount(tester);
  });

  testWidgets('"Waiting to be sent" only where something hangs', (
    tester,
  ) async {
    final mia = await channel(tester, 'Mia', 1);
    await group('old', 'Left group', isOut: true);
    await message(mia, 'new', mine: true, status: MessageStatus.pending);
    await message('old', 'stuck', mine: true, status: MessageStatus.pending);
    final states = StreamController<ConnectionStatus>.broadcast();
    addTearDown(states.close);
    client.connectionStatusOverride = states.stream;
    final hint = find.text('Waiting to be sent');

    await pump(tester);
    states.add(ConnectionStatus.connected);
    await settle(tester);
    expect(find.text('Offline'), findsNothing);
    expect(hint, findsNothing);

    states.add(ConnectionStatus.disconnected);
    await settle(tester);
    expect(find.text('Offline'), findsOneWidget);
    expect(hint, findsOneWidget);
    await unmount(tester);
  });

  testWidgets('"Not sent" until a later own message gets through', (
    tester,
  ) async {
    final mia = await channel(tester, 'Mia', 1);
    await group('old', 'Left group', isOut: true);
    await message(mia, 'earlier', minute: 1, mine: true);
    await message(
      mia,
      'lost',
      minute: 2,
      mine: true,
      status: MessageStatus.failed,
    );
    await message(mia, 'from Mia', minute: 3);
    await message('old', 'stuck', mine: true, status: MessageStatus.failed);
    final hint = find.text('Not sent');

    await pump(tester);
    expect(hint, findsOneWidget);
    expect(find.text('from Mia'), findsNothing);
    expect(
      find.bySemanticsLabel(RegExp(r'Mia[\s\S]*Not sent')),
      findsOneWidget,
    );

    await tester.runAsync(() => message(mia, 'again', minute: 4, mine: true));
    await settle(tester);
    expect(hint, findsNothing);
    expect(find.text('You: again'), findsOneWidget);
    await unmount(tester);
  });

  for (final scale in [1.3, 2.0]) {
    testWidgets('list and menu fit 320x568 at text scale $scale', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 568);
      addTearDown(tester.view.reset);
      final mia = await channel(
        tester,
        'Mia with a rather long name indeed',
        1,
      );
      await group('hike', 'Weekend hike');
      await message(mia, 'word ' * 30, at: DateTime(2025));
      // A date of another year is the longest time a row shows.
      await message('hike', 'mine', mine: true, status: MessageStatus.pending);
      final ben = await channel(tester, 'Ben', 2);
      await message(ben, 'lost', mine: true, status: MessageStatus.failed);

      client.connectionStatusOverride = Stream.value(ConnectionStatus.offline);
      await pump(tester, textScale: scale);
      expect(find.text('Waiting to be sent'), findsOneWidget);
      expect(find.text('Not sent'), findsOneWidget);
      expect(tester.takeException(), isNull);
      // The oldest chat may be below the fold.
      await tester.scrollUntilVisible(
        find.text('Jan 1, 2025'),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      expect(tester.takeException(), isNull);
      for (final time in tester.renderObjectList<RenderParagraph>(
        find.text('Jan 1, 2025'),
      )) {
        expect(time.didExceedMaxLines, isFalse);
      }
      expect(find.text('Jan 1, 2025'), findsWidgets);

      await tester.tap(find.byTooltip('New chat or group'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('New group'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New group'));
      await tester.pumpAndSettle();

      expect(find.text('page /groups/create'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await unmount(tester);
    });
  }

  test('the time of a chat', () {
    String label(DateTime time, DateTime now) => chatTimeLabel(
      time,
      now,
      clock: (_) => 'clock',
      monthDay: (_) => 'month day',
      date: (_) => 'date',
    );
    final now = DateTime(2026, 1, 2, 0, 1);

    expect(label(DateTime(2026, 1, 2), now), 'clock');
    expect(label(DateTime(2026, 1, 1, 23, 59), now), 'Yesterday');
    expect(label(DateTime(2025, 12, 31), now), 'Wed');
    expect(label(DateTime(2025, 12, 27), now), 'Sat');
    expect(label(DateTime(2025, 12, 26), now), 'date');
    expect(label(DateTime(2026, 4, 3), DateTime(2026, 5)), 'month day');
    expect(label(DateTime(2026, 1, 2, 23), now), 'clock');
    expect(label(DateTime(2026, 1, 3), now), 'month day');
  });
}
