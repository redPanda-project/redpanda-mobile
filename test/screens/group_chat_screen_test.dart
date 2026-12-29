import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/screens/chat/chat_screen.dart';
import 'package:redpanda/screens/home/home_screen.dart';
import 'package:redpanda/services/group_service.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/group_seed.dart';
import '../helpers/test_database.dart';

class _FakeGroupService implements GroupService {
  final List<String> asked = [];

  @override
  Future<GroupChangeResult> setAdmin(
    String groupId,
    String memberId,
    bool admin,
  ) async {
    asked.add('admin $memberId $admin');
    return GroupChangeResult.done;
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

  testWidgets('"Choose" ends the suggestion and makes the chosen member '
      'admin', (tester) async {
    await seedGroup(db);
    await pump(tester, chat);
    await tester.tap(find.text('Choose'));
    await settle(tester);
    expect(find.text(_suggestion), findsNothing);
    await tester.tap(find.widgetWithText(SimpleDialogOption, 'Carol'));
    await settle(tester);
    expect(service.asked, ['admin carol true']);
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
    await pumpHome(tester);
    expect(find.text('You were removed'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('the home list says "You left"', (tester) async {
    await seedGroup(db, isOut: true);
    await seedLine(db, '1', '{"by":"me","left":true}');
    await pumpHome(tester);
    expect(find.text('You left'), findsOneWidget);
    await unmount(tester);
  });
}
