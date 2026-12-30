/// The changes of a group as data, one for each record, for the chat.
library;

import 'package:redpanda_light_client/src/crypto/group_record.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';

/// What one record changed compared with the one before it.
typedef GroupChangeLine = ({
  String id,
  String signerIdHex,
  // Empty if not known here.
  String signerName,
  List<GroupMemberInfo> added,
  List<GroupMemberInfo> removed,
  List<GroupMemberInfo> madeAdmin,
  List<GroupMemberInfo> adminTaken,
  String? renamedTo,
  bool left,
});

/// The name of [memberIdHex] in the first of [records] which lists it.
String nameIn(Iterable<GroupRecord> records, String memberIdHex) =>
    records
        .expand((r) => r.members)
        .where((m) => m.memberIdHex == memberIdHex)
        .firstOrNull
        ?.displayName ??
    '';

/// What each record on [path] changed against the one before it. None where
/// the one it was built on is not there to compare with.
List<GroupChangeLine> changeLines(List<GroupRecord> path) {
  final lines = <GroupChangeLine>[];
  for (var i = 1; i < path.length; i++) {
    final old = path[i - 1], now = path[i];
    if (old.isNotice || now.isNotice || old.epoch == 0) continue;
    if (now.parentId != null && now.parentId != old.id) continue;
    final was = {for (final m in old.members) m.memberIdHex: m};
    final both = [
      for (final m in now.members)
        if (was.containsKey(m.memberIdHex)) m,
    ];
    final signer = now.signerIdHex!;
    lines.add((
      id: now.id,
      signerIdHex: signer,
      signerName: nameIn([now, old], signer),
      added: [
        for (final m in now.members)
          if (!was.containsKey(m.memberIdHex)) m,
      ],
      removed: [
        for (final m in old.members)
          if (!now.lists(m.memberIdHex) && m.memberIdHex != signer) m,
      ],
      madeAdmin: [
        for (final m in both)
          if (m.isAdmin && !was[m.memberIdHex]!.isAdmin) m,
      ],
      adminTaken: [
        for (final m in both)
          if (!m.isAdmin && was[m.memberIdHex]!.isAdmin) m,
      ],
      renamedTo: now.name != old.name ? now.name : null,
      left: !now.lists(signer),
    ));
  }
  return lines;
}
