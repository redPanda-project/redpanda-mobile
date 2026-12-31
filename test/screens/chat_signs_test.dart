// What the screens tell the signs, and what they show of them.

import 'dart:async';
import 'dart:math' show max, min;

import 'package:drift/drift.dart' show Value;
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hex/hex.dart';
import 'package:material_ui/material_ui.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/message_direction.dart';
import 'package:redpanda/domain/message_lifecycle.dart';
import 'package:redpanda/repositories/sign_repository.dart';
import 'package:redpanda/router.dart';
import 'package:redpanda/screens/chat/chat_screen.dart';
import 'package:redpanda/screens/chat/message_bubble.dart';
import 'package:redpanda/screens/chat/message_list.dart';
import 'package:redpanda/screens/settings/settings_screen.dart';
import 'package:redpanda/services/sign_service.dart';
import 'package:redpanda/shared/app_theme.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda/shared/widgets/sign_visibility.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/test_database.dart';

const chat = 'chat-1';

/// Records what it is told and shows what the test says.
class _Signs implements SignService {
  final calls = <String>[];
  final seenIds = <String>{};
  final visible = <bool>[];
  final _presence = StreamController<ContactPresence>.broadcast();
  ContactPresence current = (online: false, lastOnline: null);
  bool broken = false;

  @override
  final ValueNotifier<SignSwitches?> switches = ValueNotifier((
    readReceipts: true,
    showOnline: true,
  ));

  void show({bool online = false, DateTime? lastOnline}) =>
      _presence.add(current = (online: online, lastOnline: lastOnline));

  @override
  Future<void> loadSwitches() async {}

  @override
  Future<void> chatShown(String id) async => calls.add('shown $id');

  @override
  Future<void> chatHidden(String id) async => calls.add('hidden $id');

  @override
  Future<void> appVisible(bool value) async => visible.add(value);

  @override
  Future<void> seen(String id, Iterable<String> ids) async =>
      seenIds.addAll(ids);

  @override
  Stream<ContactPresence> watch(String id) => Stream.multi((out) {
    out.add(current);
    final sub = _presence.stream.listen(out.add);
    out.onCancel = sub.cancel;
  });

  Future<void> _set(SignSwitches value) async {
    if (broken) throw StateError('settings');
    switches.value = value;
  }

  @override
  Future<void> setReadReceipts(bool on) =>
      _set((readReceipts: on, showOnline: switches.value!.showOnline));

  @override
  Future<void> setShowOnline(bool on) =>
      _set((readReceipts: switches.value!.readReceipts, showOnline: on));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Client extends FakeRedPandaClient {
  ConnectionStatus status = ConnectionStatus.connected;

  @override
  Stream<ConnectionStatus> get connectionStatus => Stream.value(status);
}

void main() {
  late AppDatabase db;
  late _Client client;
  late _Signs signs;
  late GoRouter router;
  var now = DateTime(2026, 12, 30, 15);

  setUp(() async {
    db = createTestDatabase();
    client = _Client();
    signs = _Signs();
    now = DateTime(2026, 12, 30, 15);
    router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const Scaffold()),
        GoRoute(
          path: '/chat/:id',
          builder: (_, state) =>
              ChatScreen(conversationId: state.pathParameters['id']!),
        ),
        GoRoute(path: '/other', builder: (_, _) => const Scaffold()),
        GoRoute(path: '/settings', builder: (_, _) => const SettingsScreen()),
      ],
    );
    await db
        .into(db.channels)
        .insert(
          ChannelsCompanion.insert(
            conversationId: chat,
            label: 'Ben',
            encryptionKey: HEX.encode(List.generate(32, (i) => i)),
            authPublicKey: HEX.encode(List.generate(32, (i) => i + 1)),
          ),
        );
  });

  tearDown(() async {
    await client.disconnect();
    await db.close();
  });

  var rows = 0;
  Future<String> add(
    String text, {
    bool mine = false,
    int readState = 0,
    int status = MessageStatus.delivered,
  }) async {
    final id = 'm${++rows}';
    await db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            conversationId: chat,
            content: text,
            timestamp: DateTime(
              2026,
              12,
              30,
              9,
              0,
              rows % 60,
              0,
            ).add(Duration(minutes: rows)),
            status: mine ? status : MessageStatus.received,
            type: 0,
            direction: Value(
              mine ? MessageDirection.outgoing : MessageDirection.incoming,
            ),
            messageId: Value(id),
            readState: Value(readState),
          ),
        );
    return id;
  }

  void lifecycle(WidgetTester tester, AppLifecycleState state) =>
      tester.binding.handleAppLifecycleStateChanged(state);

  Future<void> pump(
    WidgetTester tester, {
    String location = '/chat/$chat',
    bool use24Hours = true,
    double textScale = 1,
    Brightness brightness = Brightness.light,
  }) async {
    lifecycle(tester, AppLifecycleState.resumed);
    router.go(location);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dbProvider.overrideWithValue(db),
          redPandaClientProvider.overrideWithValue(client),
          routerProvider.overrideWithValue(router),
          signServiceProvider.overrideWithValue(signs),
          chatClockProvider.overrideWithValue(() => now),
        ],
        child: MaterialApp.router(
          theme: buildAppTheme(brightness),
          routerConfig: router,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              alwaysUse24HourFormat: use24Hours,
              textScaler: TextScaler.linear(textScale),
            ),
            child: SignVisibility(child: child!),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // A bubble counts at the second look.
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
  }

  Future<void> look(WidgetTester tester) async {
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 1));
  }

  testWidgets('the chat is reported when it opens, is covered, comes back and '
      'is left; a dialog or sheet above keeps it open', (tester) async {
    await add('hi', mine: true);
    await pump(tester);
    expect(signs.calls, ['shown $chat']);

    await tester.tap(find.text('hi'));
    await look(tester);
    expect(find.text('Written'), findsOneWidget);
    Navigator.of(tester.element(find.text('Written'))).pop();
    unawaited(
      showDialog<void>(
        context: tester.element(find.byType(ChatScreen)),
        builder: (_) => const AlertDialog(title: Text('Ours')),
      ),
    );
    await look(tester);
    expect(signs.calls, ['shown $chat']);
    Navigator.of(tester.element(find.text('Ours'))).pop();

    unawaited(router.push('/other'));
    await look(tester);
    expect(signs.calls.last, 'hidden $chat');
    router.pop();
    await look(tester);
    expect(signs.calls, ['shown $chat', 'hidden $chat', 'shown $chat']);

    router.go('/');
    await look(tester);
    expect(signs.calls.last, 'hidden $chat');
    expect(signs.calls, hasLength(4));
    await unmount(tester);
  });

  testWidgets('a group is not reported, and nothing of it is seen', (
    tester,
  ) async {
    await db
        .into(db.groupChannels)
        .insert(
          GroupChannelsCompanion.insert(
            groupId: chat,
            label: 'Hike',
            myMemberId: 'me',
            mySignSeed: '00' * 32,
            myX25519Priv: '00' * 32,
          ),
        );
    await add('hi');
    await pump(tester);

    expect(signs.calls, isEmpty);
    expect(signs.seenIds, isEmpty);
    await unmount(tester);
  });

  testWidgets('the app is visible while resumed; inactive changes nothing', (
    tester,
  ) async {
    await pump(tester, location: '/');
    expect(signs.visible, [true]);

    lifecycle(tester, AppLifecycleState.inactive);
    expect(signs.visible, [true]);
    lifecycle(tester, AppLifecycleState.hidden);
    expect(signs.visible, [true, false]);
    lifecycle(tester, AppLifecycleState.paused);
    lifecycle(tester, AppLifecycleState.hidden);
    lifecycle(tester, AppLifecycleState.inactive);
    expect(signs.visible.last, false);
    lifecycle(tester, AppLifecycleState.resumed);
    expect(signs.visible.last, true);
    await unmount(tester);
  });

  /// Those of the incoming bubbles of which half, or half a list, shows.
  Set<String> halfShown(WidgetTester tester) {
    final list = tester.getRect(find.byType(MessageList));
    // What is behind the bar is not seen.
    final view = Rect.fromLTRB(
      list.left,
      tester.getRect(find.byType(AppBar)).bottom,
      list.right,
      list.bottom,
    );
    return {
      for (final element in find.byType(MessageBubble).evaluate())
        if (!(element.widget as MessageBubble).isMine)
          if (() {
            final rect = tester.getRect(find.byWidget(element.widget));
            final shown =
                min(rect.bottom, view.bottom) - max(rect.top, view.top);
            return shown > 0 && shown * 2 >= min(rect.height, view.height);
          }())
            (element.widget as MessageBubble).message.messageId!,
    };
  }

  testWidgets(
    'seen is what shows by half or more, after layout and scrolling',
    (tester) async {
      for (var i = 0; i < 30; i++) {
        await add('message $i\nsecond line\nthird line');
      }
      final own = await add('mine', mine: true);
      await pump(tester);

      final first = halfShown(tester);
      expect(signs.seenIds, first);
      expect(first, isNotEmpty);
      expect(first.length, lessThan(30));
      expect(signs.seenIds, isNot(contains(own)));

      // Each step ends somewhere else within a bubble.
      final expected = {...first};
      for (var i = 0; i < 8; i++) {
        await tester.drag(find.byType(CustomScrollView), const Offset(0, 67));
        await look(tester);
        expected.addAll(halfShown(tester));
        expect(signs.seenIds, expected);
      }
      await unmount(tester);
    },
  );

  testWidgets(
    'what flies by is not seen; what stays is, within half a second',
    (tester) async {
      for (var i = 0; i < 60; i++) {
        await add('message $i\nsecond line\nthird line');
      }
      await pump(tester);
      final scroll = tester
          .widget<CustomScrollView>(find.byType(CustomScrollView))
          .controller!;
      final before = {...signs.seenIds};

      scroll.jumpTo(1200);
      await tester.pump();
      final passed = halfShown(tester).difference(before);
      await tester.pump(const Duration(milliseconds: 250));
      scroll.jumpTo(2800);
      await tester.pump();
      final stays = halfShown(tester);
      expect(passed, isNotEmpty);
      expect(passed.intersection(stays), isEmpty);
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 250));

      expect(signs.seenIds, {...before, ...stays});
      await unmount(tester);
    },
  );

  testWidgets('a bubble higher than the list counts once it fills half of it', (
    tester,
  ) async {
    final id = await add(List.filled(120, 'long').join('\n'));
    await pump(tester);

    expect(signs.seenIds, {id});
    await unmount(tester);
  });

  testWidgets(
    'a message arriving is seen only while the chat is on top and the '
    'app visible',
    (tester) async {
      await pump(tester);

      final open = await add('into the open chat');
      await look(tester);
      expect(signs.seenIds, {open});

      unawaited(router.push('/other'));
      await look(tester);
      final covered = await add('while covered');
      await look(tester);
      expect(signs.seenIds, {open});
      router.pop();
      await look(tester);
      expect(signs.seenIds, {open, covered});

      // Laid out, and the app left before the bubbles were looked at.
      final last = await add('just before leaving');
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(find.text('just before leaving'), findsOneWidget);
      lifecycle(tester, AppLifecycleState.inactive);
      await look(tester);
      expect(signs.seenIds, isNot(contains(last)));
      lifecycle(tester, AppLifecycleState.hidden);
      final hidden = await add('while away');
      await look(tester);
      expect(signs.seenIds, isNot(contains(hidden)));
      lifecycle(tester, AppLifecycleState.inactive);
      lifecycle(tester, AppLifecycleState.resumed);
      await look(tester);
      expect(signs.seenIds, contains(hidden));
      await unmount(tester);
    },
  );

  testWidgets('the header says online or when the contact was last there', (
    tester,
  ) async {
    await add('hi');
    await pump(tester);
    expect(find.textContaining('nline'), findsNothing);
    expect(find.text('Connected'), findsNothing);

    Future<void> shows(String text, {bool online = false, DateTime? at}) async {
      signs.show(online: online, lastOnline: at);
      await look(tester);
      expect(find.text(text), findsOneWidget);
    }

    await shows('Online', online: true, at: now);
    await shows('Last online 14:05', at: DateTime(2026, 12, 30, 14, 5));
    await shows(
      'Last online yesterday, 14:05',
      at: DateTime(2026, 12, 29, 14, 5),
    );
    await shows('Last online 12 Dec', at: DateTime(2026, 12, 12, 14, 5));
    await shows('Last online 31 Dec 2025', at: DateTime(2025, 12, 31, 14, 5));

    signs.switches.value = (readReceipts: true, showOnline: false);
    await look(tester);
    expect(find.textContaining('nline'), findsNothing);
    await unmount(tester);
  });

  testWidgets('the header follows the clock of the device and midnight', (
    tester,
  ) async {
    await add('hi');
    signs.current = (online: false, lastOnline: DateTime(2026, 12, 30, 14, 5));
    await pump(tester, use24Hours: false);
    expect(find.text('Last online 2:05 PM'), findsOneWidget);

    now = DateTime(2026, 12, 31, 0, 0, 1);
    await tester.pump(const Duration(hours: 9, seconds: 1));
    expect(find.text('Last online yesterday, 2:05 PM'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('a hint in the header goes first', (tester) async {
    await add('hi');
    signs.current = (online: true, lastOnline: now);
    client.status = ConnectionStatus.offline;
    await pump(tester);

    expect(find.text('Offline'), findsOneWidget);
    expect(find.text('Online'), findsNothing);
    await unmount(tester);
  });

  testWidgets('waiting for the contact goes first too', (tester) async {
    signs.current = (online: true, lastOnline: now);
    await pump(tester);

    expect(find.text('Waiting for your contact'), findsOneWidget);
    expect(find.text('Online'), findsNothing);
    await unmount(tester);
  });

  testWidgets('with a large font the line shows whole and is read aloud', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final handle = tester.ensureSemantics();
    await add('hi', mine: true, readState: ReadState.readByContact);
    await add('hello');
    signs.current = (online: false, lastOnline: DateTime(2026, 12, 29, 14, 5));
    await pump(tester, textScale: 2);

    expect(tester.takeException(), isNull);
    expect(
      find.bySemanticsLabel(RegExp('Last online yesterday, 14:05')),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel(RegExp('Read')), findsWidgets);
    expect(
      tester
          .renderObject<RenderParagraph>(
            find.text('Last online yesterday, 14:05'),
          )
          .didExceedMaxLines,
      isFalse,
    );
    handle.dispose();
    await unmount(tester);
  });

  for (final brightness in Brightness.values) {
    testWidgets('a read message has blue ticks which say "Read", $brightness', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await add(
        'read one',
        mine: true,
        readState: ReadState.readByContact,
        // Read before the confirmation: it includes delivered.
        status: MessageStatus.routed,
      );
      await pump(tester, brightness: brightness);
      final colors = brightness == Brightness.light
          ? AppColors.light
          : AppColors.dark;

      final icon = tester.widget<Icon>(find.byIcon(Icons.done_all));
      expect(icon.color, colors.read);
      expect(find.textContaining(RegExp(r'^Read \d')), findsOneWidget);
      // Tick and words stand on the ground, under the bubble.
      final a = colors.read.computeLuminance() + 0.05;
      final b = colors.bg.computeLuminance() + 0.05;
      expect(max(a, b) / min(a, b), greaterThanOrEqualTo(4.5));
      expect(find.bySemanticsLabel(RegExp(r'\d, Read$')), findsOneWidget);

      await tester.tap(find.text('read one'));
      await look(tester);
      expect(find.text('Read'), findsOneWidget);
      expect(find.text('Written'), findsOneWidget);
      // Not confirmed yet, and the mailbox was never heard of.
      expect(find.text('Delivered'), findsNothing);
      expect(find.text('In the mailbox'), findsNothing);
      expect(find.text('Send again now'), findsNothing);

      Navigator.of(tester.element(find.text('Read'))).pop();
      signs.switches.value = (readReceipts: false, showOnline: true);
      await look(tester);
      expect(find.byIcon(Icons.check), findsOneWidget);
      expect(find.text('In the mailbox'), findsOneWidget);
      handle.dispose();
      await unmount(tester);
    });
  }

  testWidgets('"Read" says when the contact read it, with the date on another '
      'day than the message', (tester) async {
    Future<void> readAt(String id, DateTime at) =>
        (db.update(db.messages)..where((m) => m.messageId.equals(id))).write(
          MessagesCompanion(readAt: Value(at)),
        );
    final handle = tester.ensureSemantics();
    // Written on 30 Dec at 9:01.
    final id = await add('one', mine: true, readState: ReadState.readByContact);
    await readAt(id, DateTime(2026, 12, 30, 23, 59));
    await pump(tester);
    expect(find.text('Read 23:59'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'Read 23:59$')), findsOneWidget);

    await readAt(id, DateTime(2026, 12, 31, 0, 1));
    await look(tester);
    expect(find.text('Read Dec 31, 00:01'), findsOneWidget);

    await tester.tap(find.text('one'));
    await look(tester);
    expect(find.text('Read'), findsOneWidget);
    expect(find.textContaining('00:01'), findsNWidgets(2));
    handle.dispose();
    await unmount(tester);
  });

  testWidgets('with read receipts off a read message shows as delivered', (
    tester,
  ) async {
    await add('one', mine: true, readState: ReadState.readByContact);
    signs.switches.value = (readReceipts: false, showOnline: true);
    await pump(tester);

    final icon = tester.widget<Icon>(find.byIcon(Icons.done_all));
    expect(icon.color, AppColors.light.soft);
    expect(find.text('Delivered'), findsOneWidget);

    await tester.tap(find.text('one'));
    await look(tester);
    expect(find.text('Written'), findsOneWidget);
    expect(find.text('Read'), findsNothing);
    await unmount(tester);
  });

  testWidgets('the settings have both switches, each with what it does both '
      'ways', (tester) async {
    await pump(tester, location: '/settings', textScale: 2);
    expect(tester.takeException(), isNull);
    final handle = tester.ensureSemantics();

    for (final title in ['Read receipts', "Show when I'm online"]) {
      final row = find.widgetWithText(SwitchListTile, title);
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(row).value, isTrue);
      expect(
        find.descendant(
          of: row,
          matching: find.textContaining('neither side sees it'),
        ),
        findsOneWidget,
      );
      expect(
        tester.getSemantics(row),
        isSemantics(hasToggledState: true, isToggled: true),
      );
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(row).value, isFalse);
    }
    expect(signs.switches.value, (readReceipts: false, showOnline: false));
    handle.dispose();
    await unmount(tester);
  });

  testWidgets('a switch which cannot be stored says so and stays', (
    tester,
  ) async {
    signs.broken = true;
    await pump(tester, location: '/settings');

    for (final title in ['Read receipts', "Show when I'm online"]) {
      final row = find.widgetWithText(SwitchListTile, title);
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.text('Could not save this.'), findsOneWidget);
      expect(tester.widget<SwitchListTile>(row).value, isTrue);
      ScaffoldMessenger.of(
        tester.element(find.byType(SettingsScreen)),
      ).removeCurrentSnackBar();
      await tester.pumpAndSettle();
    }
    await unmount(tester);
  });
}
