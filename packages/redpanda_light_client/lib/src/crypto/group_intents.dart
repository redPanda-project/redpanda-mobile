/// What an admin wants to change in a group, kept until a change that does
/// it is in force.
library;

import 'package:redpanda_light_client/src/crypto/group_record.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';

/// What an admin wants to change, independent of the list it is applied to.
sealed class GroupIntent {
  const GroupIntent();
  const factory GroupIntent.add(GroupMemberInfo member) = AddMemberIntent;
  const factory GroupIntent.remove(String memberIdHex) = RemoveMemberIntent;
  const factory GroupIntent.setAdmin(String memberIdHex, bool admin) =
      SetAdminIntent;
  const factory GroupIntent.rename(String name) = RenameIntent;
  const factory GroupIntent.leave() = LeaveIntent;

  Map<String, Object?> toJson() => switch (this) {
    AddMemberIntent(:final member) => {
      'kind': 'add',
      'member': groupMemberToJson(member),
    },
    RemoveMemberIntent(:final memberIdHex) => {
      'kind': 'remove',
      'id': memberIdHex,
    },
    SetAdminIntent(:final memberIdHex, :final admin) => {
      'kind': 'admin',
      'id': memberIdHex,
      'admin': admin,
    },
    RenameIntent(:final name) => {'kind': 'rename', 'name': name},
    LeaveIntent() => {'kind': 'leave'},
  };

  factory GroupIntent.fromJson(Map<String, dynamic> j) => readingJson(
    () => switch (j['kind']) {
      'add' => GroupIntent.add(
        groupMemberFromJson(j['member'] as Map<String, dynamic>),
      ),
      'remove' => GroupIntent.remove(j['id'] as String),
      'admin' => GroupIntent.setAdmin(j['id'] as String, j['admin'] as bool),
      'rename' => GroupIntent.rename(j['name'] as String),
      'leave' => const GroupIntent.leave(),
      _ => throw const FormatException('GroupIntent: unknown kind'),
    },
  );
}

final class AddMemberIntent extends GroupIntent {
  final GroupMemberInfo member;
  const AddMemberIntent(this.member);
}

final class RemoveMemberIntent extends GroupIntent {
  final String memberIdHex;
  const RemoveMemberIntent(this.memberIdHex);
}

final class SetAdminIntent extends GroupIntent {
  final String memberIdHex;
  final bool admin;
  const SetAdminIntent(this.memberIdHex, this.admin);
}

final class RenameIntent extends GroupIntent {
  final String name;
  const RenameIntent(this.name);
}

final class LeaveIntent extends GroupIntent {
  const LeaveIntent();
}

final _hex32 = RegExp(r'^[0-9a-fA-F]{64}$');

/// Throws [ArgumentError] for a field of a length no change can carry. A key
/// nothing can be sealed for is left to [applyIntent].
void checkIntent(GroupIntent intent) {
  void id(String value) {
    if (!_hex32.hasMatch(value)) {
      throw ArgumentError.value(value, 'memberIdHex', 'not 32 bytes of hex');
    }
  }

  switch (intent) {
    case AddMemberIntent(:final member):
      id(member.memberIdHex);
      final ohId = member.ohId;
      // An empty one means none.
      if (ohId != null && ohId.isNotEmpty && ohId.length != 20) {
        throw ArgumentError.value(ohId.length, 'ohId', 'not 20 bytes');
      }
    case RemoveMemberIntent(:final memberIdHex):
      id(memberIdHex);
    case SetAdminIntent(:final memberIdHex):
      id(memberIdHex);
    case RenameIntent() || LeaveIntent():
      break;
  }
}

/// Points of small order, with which anybody could open what is sealed for
/// them. The top bit does not count.
const _smallOrder = {
  '0000000000000000000000000000000000000000000000000000000000000000',
  '0100000000000000000000000000000000000000000000000000000000000000',
  'e0eb7a7c3b41b8ae1656e3faf19fc46ada098deb9c32b1fd866205165f49b800',
  '5f9c95bca3508c24b1d0b1559c83ef5b04445cc4581c8e86d8224eddd09f1157',
  'ecffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f',
  'edffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f',
  'eeffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f',
};

/// Whether a box can be sealed for this key.
bool usableX25519Pub(String hex) {
  if (!RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(hex)) return false;
  final last = int.parse(hex.substring(62), radix: 16) & 0x7f;
  return !_smallOrder.contains(
    hex.substring(0, 62).toLowerCase() + last.toRadixString(16).padLeft(2, '0'),
  );
}

/// The list and name that [intent] makes of [head], or null if there is
/// nothing to do: already so, the target is gone, [myId] is no admin of
/// [head], or no admin would remain. A list without the own entry is a leave.
({List<GroupMemberInfo> members, String name})? applyIntent(
  GroupRecord head,
  GroupIntent intent,
  String myId,
) {
  if (head.isNotice || !head.adminIds.contains(myId)) return null;
  var members = [...head.members];
  var name = head.name;
  int at(String id) => members.indexWhere((m) => m.memberIdHex == id);
  switch (intent) {
    case AddMemberIntent(:final member):
      if (head.lists(member.memberIdHex) ||
          !usableX25519Pub(member.x25519PubHex)) {
        return null;
      }
      members.add(
        groupMemberWithRole(
          // An empty one means none, as on the wire.
          member.ohId?.isEmpty ?? false
              ? GroupMemberInfo(
                  memberIdHex: member.memberIdHex,
                  displayName: member.displayName,
                  ohEndpoint: member.ohEndpoint,
                  x25519PubHex: member.x25519PubHex,
                  role: member.role,
                )
              : member,
          GroupMemberInfo.roleMember,
        ),
      );
    case RemoveMemberIntent(:final memberIdHex):
      if (!head.lists(memberIdHex)) return null;
      members.removeAt(at(memberIdHex));
    case SetAdminIntent(:final memberIdHex, :final admin):
      final i = at(memberIdHex);
      if (i < 0 || members[i].isAdmin == admin) return null;
      members[i] = groupMemberWithRole(
        members[i],
        admin ? GroupMemberInfo.roleFurtherAdmin : GroupMemberInfo.roleMember,
      );
    case RenameIntent(name: final wanted):
      if (wanted == name) return null;
      name = wanted;
    case LeaveIntent():
      members.removeAt(at(myId));
  }
  if (!members.any((m) => m.isAdmin)) return null;
  return (members: members, name: name);
}

/// The intents still to be carried out, and those carried out by a record
/// that can still lose.
class GroupIntents {
  final List<(int, GroupIntent)> _queue = [];
  final Map<String, (int, GroupIntent)> _done = {};
  int _next = 0;

  GroupIntents();

  List<GroupIntent> get queued => [for (final (_, intent) in _queue) intent];

  /// The records which carried out an intent and can still lose.
  Set<String> get doneRecords => _done.keys.toSet();

  /// Returns the number of the request, which stays with the intent.
  int add(GroupIntent intent) {
    _queue.add((_next, intent));
    return _next++;
  }

  /// The number of the first queued intent.
  int? get firstRequest => _queue.firstOrNull?.$1;

  /// The first queued intent was carried out by the record [recordId].
  void done(String recordId) => _done[recordId] = _queue.removeAt(0);

  /// The first queued intent has nothing to do.
  void drop() => _queue.removeAt(0);

  /// A step of `GroupHistory.settle`, which is what to call. Queues again, in
  /// their original order, the intents whose record is not
  /// on [path], and returns them.
  List<GroupIntent> requeueLost(List<GroupRecord> path) {
    final onPath = {for (final r in path) r.id};
    final lost = [
      for (final id in _done.keys.toList())
        if (!onPath.contains(id)) _done.remove(id)!,
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    _queue
      ..addAll(lost)
      ..sort((a, b) => a.$1.compareTo(b.$1));
    return [for (final (_, intent) in lost) intent];
  }

  /// A step of `GroupHistory.settle`: forgets the intents of records that
  /// aged out.
  void forget(Iterable<String> recordIds) => recordIds.forEach(_done.remove);

  static List<Object?> _entry((int, GroupIntent) e) => [e.$1, e.$2.toJson()];

  static (int, GroupIntent) _entryFrom(Object? j) {
    final [seq, intent] = j as List;
    return (seq as int, GroupIntent.fromJson(intent as Map<String, dynamic>));
  }

  Map<String, Object?> toJson() => {
    'next': _next,
    'queue': _queue.map(_entry).toList(),
    'done': {for (final e in _done.entries) e.key: _entry(e.value)},
  };

  factory GroupIntents.fromJson(Map<String, dynamic> j) => readingJson(() {
    final intents = GroupIntents().._next = j['next'] as int;
    intents._queue.addAll((j['queue'] as List).map(_entryFrom));
    for (final e in (j['done'] as Map<String, dynamic>).entries) {
      intents._done[e.key] = _entryFrom(e.value);
    }
    return intents;
  });
}
