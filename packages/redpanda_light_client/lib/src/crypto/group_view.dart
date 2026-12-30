/// The member list and name in force, with the newest mailboxes known here.
/// Records stay as they were signed; only this view moves with mailbox
/// updates and renames.
library;

import 'package:hex/hex.dart';
import 'package:redpanda_light_client/src/crypto/group_control.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';

class GroupView {
  final String me;
  List<GroupMemberInfo> members;
  String label;

  /// Epoch, record and counter of the last mailbox update applied, by member
  /// id.
  final Map<String, (int, String, int)> mailed = {};

  GroupView(this.me, this.members, this.label);

  GroupMemberInfo? _live(String id) =>
      members.where((m) => m.memberIdHex == id).firstOrNull;

  /// [m] with the mailbox known here, if any.
  GroupMemberInfo known(GroupMemberInfo m) {
    final live = _live(m.memberIdHex);
    return live?.ohId == null
        ? m
        : _mailbox(m, live!.ohId, live.ohEndpoint ?? m.ohEndpoint);
  }

  /// With the mailbox known here; an endpoint out of bounds is left out.
  GroupMemberInfo forRotation(GroupMemberInfo member) {
    final live = _live(member.memberIdHex);
    final newest = live?.ohId == null ? member : live!;
    final endpoint = newest.ohEndpoint;
    return _mailbox(
      member,
      newest.ohId,
      endpoint != null && GroupControl.isValidEndpoint(endpoint)
          ? endpoint
          : null,
    );
  }

  /// A list may leave endpoints out: another member keeps the known one of the
  /// same mailbox.
  GroupMemberInfo withKnownEndpoint(GroupMemberInfo m) {
    final ohId = m.ohId;
    if (m.ohEndpoint != null || ohId == null || m.memberIdHex == me) return m;
    final known = _live(m.memberIdHex);
    if (known?.ohId == null || HEX.encode(known!.ohId!) != HEX.encode(ohId)) {
      return m;
    }
    return _mailbox(m, ohId, known.ohEndpoint);
  }

  static GroupMemberInfo withoutEndpoint(GroupMemberInfo m) =>
      _mailbox(m, m.ohId, null);

  /// An update of [sender] under [recordId] of [epoch]; true if it changed
  /// something. One of a lower epoch never replaces; of two under one record
  /// the later counter wins.
  bool applyMailbox(
    String sender,
    int epoch,
    String recordId,
    int counter,
    List<int> ohId,
    String endpoint,
  ) {
    final i = members.indexWhere((m) => m.memberIdHex == sender);
    if (i < 0 || sender == me) return false;
    final last = mailed[sender];
    if (last != null &&
        (epoch < last.$1 ||
            epoch == last.$1 && recordId == last.$2 && counter < last.$3)) {
      return false;
    }
    mailed[sender] = (epoch, recordId, counter);
    final replaced = _mailbox(members[i], ohId, endpoint);
    if (replaced == members[i]) return false;
    members = List.of(members)..[i] = replaced;
    return true;
  }

  void setOwnMailbox(List<int> ohId, String endpoint) {
    members = [
      for (final m in members)
        m.memberIdHex == me ? _mailbox(m, ohId, endpoint) : m,
    ];
  }

  static GroupMemberInfo _mailbox(
    GroupMemberInfo m,
    List<int>? ohId,
    String? endpoint,
  ) => GroupMemberInfo(
    memberIdHex: m.memberIdHex,
    displayName: m.displayName,
    ohId: ohId,
    ohEndpoint: endpoint,
    x25519PubHex: m.x25519PubHex,
    role: m.role,
  );
}
