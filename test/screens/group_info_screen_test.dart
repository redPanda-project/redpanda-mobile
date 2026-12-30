import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/screens/group/group_info_screen.dart';
import 'package:redpanda/services/group_service.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

/// Refuses every removal as too large and notes the groups that are left.
class _RefusingGroupService implements GroupService {
  final List<String> left = [];

  /// The answer to a leave without consent to tell nobody.
  GroupChangeResult leave = GroupChangeResult.done;

  @override
  Future<GroupChangeResult> leaveGroup(
    String groupId, {
    bool untold = false,
  }) async {
    left.add(untold ? '$groupId untold' : groupId);
    return untold ? GroupChangeResult.done : leave;
  }

  @override
  Future<GroupChangeResult> removeMember(
    String groupId,
    String memberId,
  ) async => GroupChangeResult.tooLarge;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  Future<void> pumpScreen(
    WidgetTester tester, {
    String? pending,
    GroupService? service,
  }) async {
    GroupMemberRow member(String id, String name, int role) => GroupMemberRow(
      groupId: 'g',
      memberId: id,
      displayName: name,
      x25519Pub: '',
      role: role,
    );
    final members = [
      member('me', 'Me', GroupMemberInfo.roleAdmin),
      member('bob', 'Bob', GroupMemberInfo.roleMember),
      for (var i = 0; i < 14; i++)
        member('m$i', 'Member $i', GroupMemberInfo.roleMember),
    ];
    final group = GroupChannelRow(
      groupId: 'g',
      label: 'Runde',
      isAdmin: true,
      myMemberId: 'me',
      mySignSeed: '',
      myX25519Priv: '',
      keyEpoch: 1,
      pendingRotations: pending,
      createdAt: DateTime(2026),
      secondAdminSuggested: false,
      isOut: false,
      hasQueued: false,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          groupsProvider.overrideWith((ref) => Stream.value([group])),
          groupMembersProvider.overrideWith(
            (ref, groupId) => Stream.value(members),
          ),
          groupServiceProvider.overrideWithValue(
            service ?? _RefusingGroupService(),
          ),
        ],
        child: const MaterialApp(home: GroupInfoScreen(groupId: 'g')),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> removeBob(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.person_remove).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
  }

  const notice =
      'This group is too large for its last key change. Messages no longer '
      'reach the other members. Removing a member may help; otherwise create '
      'a new group with up to 9 members.';

  testWidgets('a removal in a group that is too large says so and keeps the '
      'member', (tester) async {
    await pumpScreen(tester);
    expect(find.text(notice), findsNothing);
    await removeBob(tester);

    expect(
      find.text(
        'Could not remove Bob: this group is too large (16 members). '
        'Nothing was changed; the group keeps working, and Bob stays a '
        'member and can still read new messages. To continue without them, '
        'create a new group with up to 9 members.',
      ),
      findsOneWidget,
    );
    expect(find.text('Bob'), findsOneWidget);
  });

  testWidgets('a group with an oversize pending box shows a notice to its '
      'admin', (tester) async {
    await pumpScreen(tester, pending: '{"bob":"${'00' * 4000}"}');
    expect(find.text(notice), findsOneWidget);
    await removeBob(tester);

    expect(
      find.text(
        'Could not remove Bob: this group is too large (16 members). '
        'Nothing was changed, and Bob stays a member. To continue without '
        'them, create a new group with up to 9 members.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('leaving says what is deleted, and cancelling keeps the group', (
    tester,
  ) async {
    final service = _RefusingGroupService();
    await pumpScreen(tester, service: service);

    await tester.scrollUntilVisible(find.text('Leave group'), 300);
    await tester.tap(find.text('Leave group'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'The group and its messages are deleted from this device. This '
        'cannot be undone. Other members keep their copies.',
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(service.left, isEmpty);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('leaving a group too large to tell the others is asked again', (
    tester,
  ) async {
    final service = _RefusingGroupService()..leave = GroupChangeResult.tooLarge;
    await pumpScreen(tester, service: service);

    Future<void> leave() async {
      await tester.scrollUntilVisible(find.text('Leave group'), 300);
      await tester.tap(find.text('Leave group'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Leave'));
      await tester.pumpAndSettle();
    }

    await leave();
    expect(find.textContaining('too large to tell them'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(service.left, ['g']);
  });
}
