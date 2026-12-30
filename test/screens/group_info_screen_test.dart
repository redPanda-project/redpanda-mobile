import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/screens/group/group_info_screen.dart';
import 'package:redpanda/services/group_service.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/group_seed.dart';
import '../helpers/test_database.dart';

/// Notes what is asked for and answers every change with [result].
class _FakeGroupService implements GroupService {
  GroupChangeResult result = GroupChangeResult.done;
  Object? error;
  bool successorNeeded = false;
  bool noAdmin = false;
  bool tellsFirst = false;

  /// What [deleteGroup] answers.
  bool deletes = true;

  /// Holds [mustNameAdminFirst] back.
  Completer<void>? preparing;
  int prepared = 0;
  final List<String> asked = [];

  Future<GroupChangeResult> _answer(String what) async {
    asked.add(what);
    if (error case final e?) throw e;
    return result;
  }

  @override
  Future<bool> mustNameAdminFirst(String groupId) async {
    prepared++;
    await preparing?.future;
    return successorNeeded;
  }

  @override
  Future<bool> leavesNoAdmin(String groupId) async => noAdmin;

  @override
  Future<bool> tellsOthersFirst(String groupId) async => tellsFirst;

  @override
  Future<bool> deleteGroup(String groupId) async {
    await _answer('delete');
    return deletes;
  }

  /// [result] is the answer without consent to tell nobody.
  @override
  Future<GroupChangeResult> leaveGroup(
    String groupId, {
    bool untold = false,
  }) async {
    if (!untold) return _answer('leave');
    asked.add('leave untold');
    return GroupChangeResult.done;
  }

  @override
  Future<GroupChangeResult> removeMember(String groupId, String memberId) =>
      _answer('remove $memberId');

  @override
  Future<GroupChangeResult> setAdmin(
    String groupId,
    String memberId,
    bool admin,
  ) => _answer('admin $memberId $admin');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late AppDatabase db;
  late _FakeGroupService service;

  setUp(() {
    db = createTestDatabase();
    service = _FakeGroupService();
  });
  tearDown(() => db.close());

  Future<void> pumpScreen(WidgetTester tester, {bool? leaving}) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          if (leaving != null)
            groupLeavingProvider('g').overrideWith((ref) => leaving),
          dbProvider.overrideWithValue(db),
          groupServiceProvider.overrideWithValue(service),
        ],
        child: const MaterialApp(home: GroupInfoScreen(groupId: 'g')),
      ),
    );
    await settle(tester);
  }

  /// Behind a router, for the way home after leaving.
  Future<void> pumpRouted(WidgetTester tester, {required bool leaving}) async {
    final router = GoRouter(
      initialLocation: '/g',
      routes: [
        GoRoute(path: '/', builder: (_, _) => const Text('home')),
        GoRoute(
          path: '/g',
          builder: (_, _) => const GroupInfoScreen(groupId: 'g'),
        ),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dbProvider.overrideWithValue(db),
          groupServiceProvider.overrideWithValue(service),
          groupLeavingProvider('g').overrideWith((ref) => leaving),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await settle(tester);
  }

  Finder menuOf(String name) => find.descendant(
    of: find.widgetWithText(ListTile, name),
    matching: find.byType(PopupMenuButton<VoidCallback>),
  );

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await settle(tester);
  }

  Future<void> removeBob(WidgetTester tester) async {
    await tap(tester, menuOf('Bob'));
    await tap(tester, find.text('Remove from group'));
    await tap(tester, find.text('Remove'));
  }

  testWidgets('the number of members, and waiting before the first change', (
    tester,
  ) async {
    await seedGroup(db);
    await pumpScreen(tester);
    expect(find.text('3 members'), findsOneWidget);
    expect(find.textContaining('epoch'), findsNothing);
    await unmount(tester);
  });

  testWidgets('a group without its first change is waiting', (tester) async {
    await seedGroup(db, keyEpoch: 0, members: {'me': ('Me', plain)});
    await pumpScreen(tester);
    expect(find.text('Waiting to join…'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('an admin makes a member an admin without being asked again', (
    tester,
  ) async {
    await seedGroup(db);
    await pumpScreen(tester);
    await tap(tester, menuOf('Bob'));
    await tap(tester, find.text('Make admin'));
    expect(service.asked, ['admin bob true']);
    expect(find.byType(AlertDialog), findsNothing);
    await unmount(tester);
  });

  testWidgets('another admin, also the first, can lose the role or be '
      'removed, the removal after a question', (tester) async {
    await seedGroup(
      db,
      members: {'me': ('Me', otherAdmin), 'first': ('Ann', admin)},
    );
    await pumpScreen(tester);
    await tap(tester, menuOf('Ann'));
    await tap(tester, find.text('Remove as admin'));
    expect(service.asked, ['admin first false']);

    await tap(tester, menuOf('Ann'));
    await tap(tester, find.text('Remove from group'));
    expect(
      find.text('They can no longer read new messages or write to the group.'),
      findsOneWidget,
    );
    await tap(tester, find.text('Cancel'));
    expect(service.asked, hasLength(1));
    await unmount(tester);
  });

  testWidgets('the own entry offers only giving up the role, and only with '
      'another admin', (tester) async {
    await seedGroup(
      db,
      members: {'me': ('Me', admin), 'bob': ('Bob', otherAdmin)},
    );
    await pumpScreen(tester);
    await tap(tester, menuOf('Me (you)'));
    expect(find.text('Remove from group'), findsNothing);
    await tap(tester, find.text('Remove as admin'));
    expect(service.asked, ['admin me false']);
    await unmount(tester);
  });

  testWidgets('the last admin has no menu of its own', (tester) async {
    await seedGroup(db);
    await pumpScreen(tester);
    expect(menuOf('Me (you)'), findsNothing);
    await unmount(tester);
  });

  testWidgets('a member has no menus', (tester) async {
    await seedGroup(db, members: {'me': ('Me', plain), 'a': ('Ann', admin)});
    await pumpScreen(tester);
    expect(find.byType(PopupMenuButton<VoidCallback>), findsNothing);
    await unmount(tester);
  });

  testWidgets('a failure is told without the exception', (tester) async {
    service.error = StateError('internal');
    await seedGroup(db);
    await pumpScreen(tester);
    await removeBob(tester);
    expect(
      find.text('Could not remove Bob. Please try again.'),
      findsOneWidget,
    );
    expect(find.textContaining('internal'), findsNothing);
    await unmount(tester);
  });

  const notice =
      'This group is too large for the last change. New messages no longer '
      'reach the other members. Removing a member may help; otherwise create '
      'a new group with up to 9 members.';

  testWidgets('a removal in a group that is too large says so and keeps the '
      'member', (tester) async {
    service.result = GroupChangeResult.tooLarge;
    await seedGroup(db);
    await pumpScreen(tester);
    expect(find.text(notice), findsNothing);
    await removeBob(tester);

    expect(
      find.text(
        'Could not remove Bob: this group is too large (3 members). '
        'Nothing was changed; the group keeps working, and Bob stays a '
        'member and can still read new messages. To continue without them, '
        'create a new group with up to 9 members.',
      ),
      findsOneWidget,
    );
    expect(find.text('Bob'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('a group with an oversize pending box shows a notice to its '
      'admin', (tester) async {
    service.result = GroupChangeResult.tooLarge;
    await seedGroup(db, pending: '{"bob":"${'00' * 4000}"}');
    await pumpScreen(tester);
    expect(find.text(notice), findsOneWidget);
    await removeBob(tester);
    expect(
      find.textContaining('Nothing was changed, and Bob stays a member.'),
      findsOneWidget,
    );
    await unmount(tester);
  });

  testWidgets('leaving says what is deleted, and cancelling keeps the group', (
    tester,
  ) async {
    await seedGroup(db, members: {'me': ('Me', plain), 'a': ('Ann', admin)});
    await pumpScreen(tester);
    await tap(tester, find.text('Leave group'));
    expect(
      find.text(
        'The group and its messages are deleted from this device. This '
        'cannot be undone. Other members keep their copies.',
      ),
      findsOneWidget,
    );
    await tap(tester, find.text('Cancel'));
    expect(service.asked, isEmpty);
    expect(find.byType(AlertDialog), findsNothing);
    await unmount(tester);
  });

  testWidgets('the last admin is told to name another before anything '
      'happens', (tester) async {
    service.successorNeeded = true;
    await seedGroup(db);
    await pumpScreen(tester);
    await tap(tester, find.text('Leave group'));
    expect(find.text('Make someone else admin first'), findsOneWidget);
    await tap(tester, find.text('OK'));
    expect(service.asked, isEmpty);
    await unmount(tester);
  });

  testWidgets('the only admin who cannot name a successor is asked as anybody, '
      'and leaves only once confirmed', (tester) async {
    await seedGroup(db);
    await pumpRouted(tester, leaving: false);
    await tap(tester, find.text('Leave group'));
    expect(find.text('Make someone else admin first'), findsNothing);
    expect(find.textContaining('deleted from this device'), findsOneWidget);
    expect(service.asked, isEmpty);
    await tap(tester, find.text('Leave'));
    expect(service.asked, ['leave']);
    await unmount(tester);
  });

  const unmanaged = 'Nobody will be able to manage it afterwards.';

  for (final noAdmin in [true, false]) {
    testWidgets('leaving says that nobody will manage the group: $noAdmin', (
      tester,
    ) async {
      await seedGroup(db);
      service.noAdmin = noAdmin;
      await pumpScreen(tester);
      await tap(tester, find.text('Leave group'));
      expect(
        find.textContaining(unmanaged),
        noAdmin ? findsOneWidget : findsNothing,
      );
      await unmount(tester);
    });
  }

  testWidgets('a second tap while the dialog is prepared does nothing', (
    tester,
  ) async {
    await seedGroup(db);
    service.preparing = Completer<void>();
    await pumpScreen(tester);
    await tap(tester, find.text('Leave group'));
    await tap(tester, find.text('Leave group'));
    service.preparing!.complete();
    await settle(tester);
    expect(service.prepared, 1);
    expect(find.text('Leave group?'), findsOneWidget);

    // Once closed, it can be asked for again.
    await tap(tester, find.text('Cancel'));
    await tap(tester, find.text('Leave group'));
    expect(service.prepared, 2);
    await unmount(tester);
  });

  testWidgets('a waiting leave is said instead of the button', (tester) async {
    await seedGroup(db, hasQueued: true);
    await pumpScreen(tester, leaving: true);
    expect(find.text('Leaving…'), findsOneWidget);
    expect(find.text('Leave group'), findsNothing);
    expect(find.textContaining('Not done yet'), findsNothing);
    await unmount(tester);
  });

  const unconfirmed = 'The others may not know yet that you left.';

  /// "Delete group", confirmed, behind a router for the way home.
  Future<void> delete(WidgetTester tester, {required bool leaving}) async {
    await seedGroup(db, isOut: true);
    await pumpRouted(tester, leaving: leaving);
    await tap(tester, find.text('Delete group'));
    expect(
      find.textContaining(unconfirmed),
      leaving ? findsOneWidget : findsNothing,
    );
    await tap(tester, find.text('Delete'));
    expect(service.asked, ['delete']);
    expect(find.text('home'), findsOneWidget);
    await unmount(tester);
  }

  testWidgets(
    'deleting during a leave says that the others may not know, and deletes',
    (tester) => delete(tester, leaving: true),
  );

  testWidgets(
    'deleting after a removal deletes',
    (tester) => delete(tester, leaving: false),
  );

  testWidgets('a delete which keeps the group stays and says why', (
    tester,
  ) async {
    service.deletes = false;
    await seedGroup(db, isOut: true);
    await pumpRouted(tester, leaving: false);
    await tap(tester, find.text('Delete group'));
    await tap(tester, find.text('Delete'));
    expect(find.text('You are back in this group'), findsOneWidget);
    expect(find.text('home'), findsNothing);
    await unmount(tester);
  });

  const toldFirst =
      'You leave the group. It is deleted from this device once the others know.';

  testWidgets('a leave the others are told of first says when it deletes', (
    tester,
  ) async {
    service.tellsFirst = true;
    await seedGroup(db);
    await pumpScreen(tester);
    await tap(tester, find.text('Leave group'));
    expect(find.text(toldFirst), findsOneWidget);
    expect(find.textContaining('cannot be undone'), findsNothing);
    await unmount(tester);
  });

  for (final consent in [true, false]) {
    testWidgets('leaving without telling the others needs consent: $consent', (
      tester,
    ) async {
      service.tellsFirst = true;
      service.result = GroupChangeResult.tooLarge;
      await seedGroup(db);
      await pumpRouted(tester, leaving: false);
      await tap(tester, find.text('Leave group'));
      await tap(tester, find.text('Leave'));
      expect(find.textContaining('too large to tell them'), findsOneWidget);
      await tap(tester, find.text(consent ? 'Leave anyway' : 'Cancel'));
      expect(service.asked, ['leave', if (consent) 'leave untold']);
      expect(find.text('home'), consent ? findsOneWidget : findsNothing);
      await unmount(tester);
    });
  }

  testWidgets('one of two admins is asked as before', (tester) async {
    await seedGroup(
      db,
      members: {'me': ('Me', admin), 'bob': ('Bob', otherAdmin)},
    );
    await pumpScreen(tester);
    await tap(tester, find.text('Leave group'));
    expect(find.text('Leave group?'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('a removed member sees it and can delete the group', (
    tester,
  ) async {
    await seedGroup(db, isOut: true);
    await pumpScreen(tester);
    expect(find.text('You were removed from this group'), findsOneWidget);
    expect(find.text('Me (you)'), findsNothing);
    expect(find.byType(PopupMenuButton<VoidCallback>), findsNothing);
    expect(find.byIcon(Icons.edit), findsNothing);
    expect(find.text('Leave group'), findsNothing);
    await tap(tester, find.text('Delete group'));
    expect(find.text('Delete group?'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('a waiting change is said in one line', (tester) async {
    await seedGroup(db, hasQueued: true);
    await pumpScreen(tester);
    expect(find.text('Not done yet. It finishes by itself.'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('the update hint is at the flagged member only', (tester) async {
    await seedGroup(db, behind: '["bob"]');
    await pumpScreen(tester);
    Finder hintOf(String name) => find.descendant(
      of: find.widgetWithText(ListTile, name),
      matching: find.textContaining('May need to update the app'),
    );
    expect(hintOf('Bob'), findsOneWidget);
    expect(find.textContaining('May need to update the app'), findsOneWidget);
    await unmount(tester);
  });
}
