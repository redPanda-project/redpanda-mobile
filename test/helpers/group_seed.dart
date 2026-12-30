import 'package:drift/drift.dart' show Value;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/domain/message_lifecycle.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

const admin = GroupMemberInfo.roleAdmin;
const plain = GroupMemberInfo.roleMember;
const otherAdmin = GroupMemberInfo.roleFurtherAdmin;

/// The group `g`, "Runde", in which this device is the member `me`.
Future<void> seedGroup(
  AppDatabase db, {
  Map<String, (String, int)> members = const {
    'me': ('Me', admin),
    'bob': ('Bob', plain),
    'carol': ('Carol', plain),
  },
  int keyEpoch = 1,
  bool isOut = false,
  bool hasQueued = false,
  bool suggested = false,
  String? behind,
  String? pending,
}) async {
  final mine = members['me']?.$2;
  await db
      .into(db.groupChannels)
      .insert(
        GroupChannelsCompanion.insert(
          groupId: 'g',
          label: 'Runde',
          myMemberId: 'me',
          mySignSeed: '00' * 32,
          myX25519Priv: '00' * 32,
          keyEpoch: Value(keyEpoch),
          isAdmin: Value(!isOut && (mine == admin || mine == otherAdmin)),
          isOut: Value(isOut),
          hasQueued: Value(hasQueued),
          secondAdminSuggested: Value(suggested),
          behind: Value(behind),
          pendingRotations: Value(pending),
        ),
      );
  for (final MapEntry(key: id, value: (name, role)) in members.entries) {
    await db
        .into(db.groupMembers)
        .insert(
          GroupMembersCompanion.insert(
            groupId: 'g',
            memberId: id,
            displayName: name,
            x25519Pub: '09' * 32,
            role: role,
          ),
        );
  }
}

/// A change line of the group `g`, as the repository stores it.
Future<void> seedLine(AppDatabase db, String id, String content) => db
    .into(db.messages)
    .insert(
      MessagesCompanion.insert(
        conversationId: 'g',
        content: content,
        timestamp: DateTime.now(),
        status: MessageStatus.received,
        type: MessageType.groupChange,
        messageId: Value(groupLineMessageId(id)),
      ),
    );

/// Lets the database streams deliver. No `pumpAndSettle`: a loading spinner
/// would not settle before they do.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Disposes the tree and lets drift's stream-close timer fire.
Future<void> unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(milliseconds: 1));
}
