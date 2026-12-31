import 'dart:convert';

import 'package:redpanda_light_client/redpanda_light_client.dart';

/// `Messages.type`.
class MessageType {
  static const int text = 0;

  /// A group change: [encodeGroupLine] as content, never sent and no message
  /// of anybody.
  static const int groupChange = 1;

  /// A picture, with its caption as content.
  static const int picture = 2;

  /// The row which carries an own reaction; never shown.
  static const int reaction = 3;

  /// What stands in the chat.
  static const List<int> inChat = [text, picture, groupChange];

  /// Whether a person wrote it: a text or a picture.
  static bool isFromPerson(int type) => type == text || type == picture;

  /// [isFromPerson] in SQL, after the column.
  static const String fromPersonSql = 'IN ($text, $picture)';
}

/// What stands for a picture message where there is one line for it.
String pictureLine(String caption) =>
    caption.isEmpty ? 'Photo' : 'Photo: $caption';

/// The `Messages.messageId` of the line of change [recordId]. A sender's ids
/// are hex, so no message can take this one.
String groupLineMessageId(String recordId) => 'change:$recordId';

/// The content of a line row, null if the change did nothing to show.
String? encodeGroupLine(
  GroupChangeLine line, {
  String? signerName,
  String? renamedTo,
}) {
  List<List<String>> who(List<GroupMemberInfo> members) => [
    for (final m in members) [m.memberIdHex, m.displayName],
  ];
  if (line.added.isEmpty &&
      line.removed.isEmpty &&
      line.madeAdmin.isEmpty &&
      line.adminTaken.isEmpty &&
      renamedTo == null &&
      !line.left) {
    return null;
  }
  return jsonEncode({
    'by': line.signerIdHex,
    'byName': ?signerName,
    'added': who(line.added),
    'removed': who(line.removed),
    'admin': who(line.madeAdmin),
    'unadmin': who(line.adminTaken),
    'name': ?renamedTo,
    if (line.left) 'left': true,
  });
}

/// What the names shown in one group depend on; all of it local.
class GroupNames {
  final String myMemberId;

  /// Who invited this device, and the label of the 1:1 chat with them.
  final String? inviterId;
  final String? inviterLabel;

  /// Member id → name in the current list.
  final Map<String, String> members;

  const GroupNames({
    required this.myMemberId,
    this.inviterId,
    this.inviterLabel,
    this.members = const {},
  });

  /// The name to show for [memberId], listed as [listed]. The first admin
  /// is "Me" in everybody's list.
  String of(String memberId, [String? listed]) {
    if (memberId != myMemberId) {
      if (memberId == inviterId && inviterLabel != null) return inviterLabel!;
      final name = listed ?? members[memberId];
      if (name == 'Me') return 'Admin';
      return name ?? 'Unknown member';
    }
    return listed ?? members[memberId] ?? 'Me';
  }
}

/// Whether the line row says that [myMemberId] left by their own choice.
bool isOwnLeaveLine(String content, String myMemberId) {
  final line = jsonDecode(content) as Map<String, dynamic>;
  return line['left'] == true && line['by'] == myMemberId;
}

/// The text of a line row, one row per fact.
String groupLineText(String content, GroupNames names) {
  final line = jsonDecode(content) as Map<String, dynamic>;
  final by = line['by'] as String;
  final mine = by == names.myMemberId;
  List<List<dynamic>> entries(String key) =>
      (line[key] as List? ?? const []).cast<List<dynamic>>();
  final subject = mine ? 'You' : names.of(by, line['byName'] as String?);
  String who(List<dynamic> entry) => entry[0] == names.myMemberId
      ? 'you'
      : names.of(entry[0] as String, entry[1] as String);
  return [
    for (final e in entries('added')) '$subject added ${who(e)}',
    for (final e in entries('removed')) '$subject removed ${who(e)}',
    for (final e in entries('admin')) '$subject made ${who(e)} an admin',
    for (final e in entries('unadmin'))
      if (e[0] != by)
        '$subject removed ${who(e)} as admin'
      else
        '$subject ${mine ? 'are' : 'is'} no longer an admin',
    if (line['name'] != null) '$subject renamed the group to "${line['name']}"',
    if (line['left'] == true) '$subject left the group',
  ].join('\n');
}
