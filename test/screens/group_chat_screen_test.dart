import 'package:drift/drift.dart' show Value;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/repositories/message_repository.dart';
import 'package:redpanda/screens/chat/chat_composer.dart';
import 'package:redpanda/screens/chat/chat_screen.dart';
import 'package:redpanda/screens/group/group_actions.dart';
import 'package:redpanda/screens/home/home_screen.dart';
import 'package:redpanda/services/group_service.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/group_seed.dart';
import '../helpers/test_database.dart';

class _FakeGroupService implements GroupService {
  final List<String> asked = [];
  GroupChangeResult result = GroupChangeResult.done;
  Object? error;

  @override
  Future<GroupChangeResult> setAdmin(
    String groupId,
    String memberId,
    bool admin,
  ) async {
    asked.add('admin $memberId $admin');
    if (error case final e?) throw e;
    return result;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _suggestion =
    'Add a second admin? If you lose this phone, nobody else can manage the '
    'group.';

void main() {
  late AppDatabase db;
  late FakeRedPandaClient client;
  late _FakeGroupService service;

  setUp(() {
    db = createTestDatabase();
    client = FakeRedPandaClient();
    service = _FakeGroupService();
  });
  tearDown(() async {
    await client.disconnect();
    await db.close();
  });

  Future<void> pump(WidgetTester tester, Widget screen) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dbProvider.overrideWithValue(db),
          redPandaClientProvider.overrideWithValue(client),
          groupServiceProvider.overrideWithValue(service),
        ],
        child: MaterialApp(home: screen),
      ),
    );
    await settle(tester);
  }

  /// The list of the home screen; its tiles report a debug-only note about
  /// their ink, not tested here.
  Future<void> pumpHome(WidgetTester tester) async {
    final report = FlutterError.onError;
    FlutterError.onError = (details) {
      if (!'${details.exception}'.contains('ink splashes')) {
        report?.call(details);
      }
    };
    await pump(tester, const HomeScreen());
    FlutterError.onError = report;
  }

  const chat = ChatScreen(conversationId: 'g');

  testWidgets('change lines are plain text, one row per fact', (tester) async {
    await seedGroup(db, suggested: true);
    await seedLine(
      db,
      '1',
      '{"by":"bob","added":[["carol","Carol"]],"removed":[],'
          '"admin":[["me","Me"]],"unadmin":[]}',
    );
    await pump(tester, chat);
    final line = find.text('Bob added Carol\nBob made you an admin');
    expect(line, findsOneWidget);
    await tester.longPress(line);
    await settle(tester);
    expect(find.byType(BottomSheet), findsNothing);
    await unmount(tester);
  });

  test('giving up the own role reads as such', () {
    const content = '{"by":"me","unadmin":[["me","Me"]]}';
    const names = GroupNames(myMemberId: 'me', members: {'me': 'Me'});
    expect(groupLineText(content, names), 'You are no longer an admin');
  });

  testWidgets('the suggestion ends with "Not now"', (tester) async {
    await seedGroup(db);
    await pump(tester, chat);
    expect(find.text(_suggestion), findsOneWidget);
    await tester.tap(find.text('Not now'));
    await settle(tester);
    expect(find.text(_suggestion), findsNothing);
    final row = await db.select(db.groupChannels).getSingle();
    expect(row.secondAdminSuggested, isTrue);
    await unmount(tester);
  });

  Future<bool> noted() async =>
      (await db.select(db.groupChannels).getSingle()).secondAdminSuggested;

  Future<void> choose(WidgetTester tester) async {
    await seedGroup(db);
    await pump(tester, chat);
    await tester.tap(find.text('Choose'));
    await settle(tester);
    await tester.tap(find.widgetWithText(SimpleDialogOption, 'Carol'));
    await settle(tester);
  }

  testWidgets('"Choose" makes the chosen member admin and ends the '
      'suggestion', (tester) async {
    await choose(tester);
    expect(service.asked, ['admin carol true']);
    expect(find.text(_suggestion), findsNothing);
    expect(await noted(), isTrue);
    await unmount(tester);
  });

  testWidgets('a cancelled choice ends the suggestion', (tester) async {
    await seedGroup(db);
    await pump(tester, chat);
    await tester.tap(find.text('Choose'));
    await settle(tester);
    await tester.tapAt(const Offset(5, 5));
    await settle(tester);
    expect(service.asked, isEmpty);
    expect(await noted(), isTrue);
    await unmount(tester);
  });

  testWidgets('a change too large is told and does not end the suggestion', (
    tester,
  ) async {
    service.result = GroupChangeResult.tooLarge;
    await choose(tester);
    expect(find.textContaining('too large for this change'), findsOneWidget);
    expect(await noted(), isFalse);
    expect(find.text(_suggestion), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('a failed choice is told without the exception and does not '
      'end the suggestion', (tester) async {
    service.error = StateError('internal');
    await choose(tester);
    expect(
      find.text('Could not add the admin. Please try again.'),
      findsOneWidget,
    );
    expect(find.textContaining('internal'), findsNothing);
    expect(await noted(), isFalse);
    await unmount(tester);
  });

  testWidgets('no suggestion for a plain member', (tester) async {
    await seedGroup(
      db,
      members: {
        'me': ('Me', plain),
        'bob': ('Bob', admin),
        'carol': ('Carol', plain),
      },
    );
    await pump(tester, chat);
    expect(find.text(_suggestion), findsNothing);
    await unmount(tester);
  });

  testWidgets('no suggestion with a second admin', (tester) async {
    await seedGroup(
      db,
      members: {
        'me': ('Me', admin),
        'bob': ('Bob', otherAdmin),
        'carol': ('Carol', plain),
      },
    );
    await pump(tester, chat);
    expect(find.text(_suggestion), findsNothing);
    await unmount(tester);
  });

  testWidgets('no suggestion once noted, also after a restart', (tester) async {
    await seedGroup(db);
    await pump(tester, chat);
    await tester.tap(find.text('Not now'));
    await settle(tester);
    await unmount(tester);
    // A new scope, as a new start of the app, over the same database.
    await pump(tester, chat);
    expect(find.text(_suggestion), findsNothing);
    await unmount(tester);
  });

  testWidgets('a group one is in has a composer and says "Say hi!"', (
    tester,
  ) async {
    await seedGroup(db, suggested: true);
    await pump(tester, chat);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('Say hi!'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('no "Say hi!" without a composer', (tester) async {
    await seedGroup(db, isOut: true);
    await pump(tester, chat);
    expect(find.text('Say hi!'), findsNothing);
    await unmount(tester);
  });

  testWidgets('tapping a change line opens nothing', (tester) async {
    await seedGroup(db, suggested: true);
    await seedLine(db, '1', '{"by":"me","removed":[["bob","Bob"]]}');
    await pump(tester, chat);
    await tester.tap(find.text('You removed Bob'));
    await settle(tester);
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.byType(Dialog), findsNothing);
    await unmount(tester);
  });

  testWidgets('no suggestion for two members', (tester) async {
    await seedGroup(db, members: {'me': ('Me', admin), 'bob': ('Bob', plain)});
    await pump(tester, chat);
    expect(find.text(_suggestion), findsNothing);
    await unmount(tester);
  });

  testWidgets('removed: the messages stay, nothing can be written', (
    tester,
  ) async {
    await seedGroup(db, isOut: true);
    await seedLine(db, '1', '{"by":"bob","removed":[["me","Me"]]}');
    await pump(tester, chat);
    expect(find.text('Bob removed you'), findsOneWidget);
    expect(find.text('You were removed from this group'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('3 members'), findsNothing);
    await unmount(tester);
  });

  testWidgets('out of the group: a message given up earlier does not look '
      'waiting', (tester) async {
    await seedGroup(db, isOut: true);
    await db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            conversationId: 'g',
            content: 'given up',
            timestamp: DateTime.now(),
            status: MessageStatus.failed,
            type: 0,
            direction: const Value(MessageDirection.outgoing),
            retryCount: const Value(12),
          ),
        );
    await pump(tester, chat);
    expect(find.textContaining('Will be sent'), findsNothing);
    expect(find.byIcon(Icons.error_outline), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('out of the group: a pending message is marked as not sent', (
    tester,
  ) async {
    await seedGroup(db, isOut: true);
    await db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            conversationId: 'g',
            content: 'ok',
            timestamp: DateTime.now(),
            status: MessageStatus.pending,
            type: 0,
            direction: const Value(MessageDirection.outgoing),
          ),
        );
    await pump(tester, chat);
    expect(find.text('Not sent'), findsOneWidget);
    expect(find.byIcon(Icons.error_outline), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('the suggestion gives way to what arrives below the reading '
      'place, which stays', (tester) async {
    await seedGroup(db);
    Future<void> incoming(String content, DateTime at) => db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            conversationId: 'g',
            content: content,
            timestamp: at,
            status: MessageStatus.received,
            type: 0,
            direction: const Value(MessageDirection.incoming),
          ),
        );
    for (var i = 0; i < 30; i++) {
      await incoming('row $i', DateTime(2026, 1, 1, 12, i));
    }
    await pump(tester, chat);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 90));
    await settle(tester);
    final before = tester.getTopLeft(find.text('row 27'));

    await incoming('fresh', DateTime(2026, 1, 2));
    await settle(tester);

    expect(tester.getTopLeft(find.text('row 27')), before);
    expect(find.byType(SecondAdminCard, skipOffstage: false), findsNothing);
    await unmount(tester);
  });

  testWidgets('left: said as such, in the chat', (tester) async {
    await seedGroup(db, isOut: true);
    await seedLine(db, '1', '{"by":"me","left":true}');
    await pump(tester, chat);
    expect(find.text('You left this group'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await unmount(tester);
  });

  testWidgets('the home list says "You were removed"', (tester) async {
    await seedGroup(db, isOut: true);
    await seedLine(db, '1', '{"by":"bob","removed":[["me","Me"]]}');
    await pumpHome(tester);
    expect(find.text('You were removed'), findsOneWidget);
    expect(find.textContaining('removed you'), findsNothing);
    await unmount(tester);
  });

  testWidgets('the home list says "You left"', (tester) async {
    await seedGroup(db, isOut: true);
    await seedLine(db, '1', '{"by":"me","left":true}');
    await pumpHome(tester);
    expect(find.text('You left'), findsOneWidget);
    await unmount(tester);
  });

  /// A narrow phone with a home indicator.
  void phone(WidgetTester tester, {double textScale = 1}) {
    tester.view
      ..physicalSize = const Size(320, 640)
      ..devicePixelRatio = 1
      ..padding = const FakeViewPadding(bottom: 34);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
  }

  testWidgets('removed, large text: the notice covers no line', (tester) async {
    phone(tester, textScale: 2);
    await seedGroup(db, isOut: true);
    await seedLine(db, '1', '{"by":"bob","removed":[["me","Me"]]}');
    await pump(tester, chat);
    final notice = find.byType(OutNotice);
    expect(
      tester.getRect(find.text('Bob removed you')).bottom,
      lessThanOrEqualTo(tester.getRect(notice).top),
    );
    await unmount(tester);
  });

  testWidgets('the suggestion stays above the composer', (tester) async {
    phone(tester);
    await seedGroup(db);
    await pump(tester, chat);
    final composer = find.byType(ChatComposer);
    expect(
      tester.getRect(find.byType(Card)).bottom,
      lessThanOrEqualTo(tester.getRect(composer).top),
    );
    await unmount(tester);
  });
}
