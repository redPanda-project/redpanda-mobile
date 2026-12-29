/// One snapshot of a group, as it is kept and stored.
library;

import 'dart:convert';

import 'package:hex/hex.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';

Map<String, Object?> groupMemberToJson(GroupMemberInfo m) => {
  'id': m.memberIdHex,
  'name': m.displayName,
  if (m.ohId != null) 'ohId': HEX.encode(m.ohId!),
  if (m.ohEndpoint != null) 'ohEndpoint': m.ohEndpoint,
  'x25519': m.x25519PubHex,
  'role': m.role,
};

GroupMemberInfo groupMemberFromJson(Map<String, dynamic> j) => GroupMemberInfo(
  memberIdHex: j['id'] as String,
  displayName: j['name'] as String,
  ohId: j['ohId'] == null ? null : HEX.decode(j['ohId'] as String),
  ohEndpoint: j['ohEndpoint'] as String?,
  x25519PubHex: j['x25519'] as String,
  role: j['role'] as int,
);

GroupMemberInfo groupMemberWithRole(GroupMemberInfo m, int role) =>
    GroupMemberInfo(
      memberIdHex: m.memberIdHex,
      displayName: m.displayName,
      ohId: m.ohId,
      ohEndpoint: m.ohEndpoint,
      x25519PubHex: m.x25519PubHex,
      role: role,
    );

/// Runs [read] on stored JSON; whatever is wrong with it is a
/// [FormatException].
T readingJson<T>(T Function() read) {
  try {
    return read();
  } on FormatException {
    rethrow;
  } catch (e) {
    throw FormatException('unreadable group state: $e');
  }
}

/// One snapshot of a group.
class GroupRecord {
  /// Hex, see [idOf]; `base:<epoch>` for a snapshot taken from the database,
  /// which no other record can name, and `gone:`/`out:` for notices.
  final String id;
  final String? parentId;
  final String? signerIdHex;
  final int epoch;
  final List<GroupMemberInfo> members;
  final String name;
  final int receivedAtMs;

  /// A removal notice: the receiver is out, there is no list.
  final bool isNotice;

  /// For a notice about a change that lost: the id of that change. It takes
  /// the receiver out only while that change is in force.
  final String? lostId;

  const GroupRecord({
    required this.id,
    this.parentId,
    this.signerIdHex,
    required this.epoch,
    this.members = const [],
    this.name = '',
    required this.receivedAtMs,
    this.isNotice = false,
    this.lostId,
  });

  /// The receiver was removed by the change [changeId]. Its id is one that no
  /// record can name as parent, and each signer has their own.
  GroupRecord.removed({
    required String changeId,
    required String signerIdHex,
    String? parentId,
    required int epoch,
    required int receivedAtMs,
  }) : this(
         id: 'gone:$changeId:$signerIdHex',
         parentId: parentId,
         signerIdHex: signerIdHex,
         epoch: epoch,
         receivedAtMs: receivedAtMs,
         isNotice: true,
       );

  /// The change [changeId], which lists the receiver, lost.
  GroupRecord.lost({
    required String changeId,
    required String signerIdHex,
    required int epoch,
    required int receivedAtMs,
  }) : this(
         id: 'out:$changeId:$signerIdHex',
         lostId: changeId,
         signerIdHex: signerIdHex,
         epoch: epoch,
         receivedAtMs: receivedAtMs,
         isNotice: true,
       );

  static String idOf(String groupIdHex, List<int> controlBytes) => HEX.encode(
    crypto.digest
        .hash([
          ...utf8.encode('rp-group-change'),
          ...HEX.decode(groupIdHex),
          ...controlBytes,
        ])
        .sublist(0, 16),
  );

  Set<String> get adminIds => {
    for (final m in members)
      if (m.isAdmin) m.memberIdHex,
  };

  bool lists(String memberIdHex) =>
      members.any((m) => m.memberIdHex == memberIdHex);

  Map<String, Object?> toJson() => {
    'id': id,
    if (parentId != null) 'parent': parentId,
    if (signerIdHex != null) 'signer': signerIdHex,
    'epoch': epoch,
    'members': members.map(groupMemberToJson).toList(),
    'name': name,
    'at': receivedAtMs,
    if (isNotice) 'notice': true,
    if (lostId != null) 'lost': lostId,
  };

  factory GroupRecord.fromJson(Map<String, dynamic> j) => readingJson(
    () => GroupRecord(
      id: j['id'] as String,
      parentId: j['parent'] as String?,
      signerIdHex: j['signer'] as String?,
      epoch: j['epoch'] as int,
      members: [
        for (final m in j['members'] as List)
          groupMemberFromJson(m as Map<String, dynamic>),
      ],
      name: j['name'] as String,
      receivedAtMs: j['at'] as int,
      isNotice: j['notice'] == true,
      lostId: j['lost'] as String?,
    ),
  );
}
