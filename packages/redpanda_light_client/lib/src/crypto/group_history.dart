/// Which member list of a group is in force when several admins change it.
///
/// A change is a full snapshot built on an earlier one. Every app keeps the
/// recent snapshots (without secrets) as records; the one in force is a
/// function of the set of records, never of the order they arrived in.
library;

import 'dart:convert';

import 'package:hex/hex.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/group_record.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';

export 'package:redpanda_light_client/src/crypto/group_record.dart';

/// The records of one group and what follows from them.
class GroupHistory {
  /// How long a node keeps mail, and so how long a competitor may still come.
  static const int maxAgeMs = 7 * 24 * 60 * 60 * 1000;
  static const int maxWaiting = 32;

  final String groupId;
  final String myMemberId;
  GroupRecord _base;
  final Map<String, GroupRecord> _records = {};
  final List<String> _evicted = [];
  int _highestEpoch;
  List<GroupRecord>? _path;

  GroupHistory(
    this.groupId,
    this.myMemberId,
    GroupRecord base, [
    Iterable<GroupRecord> records = const [],
    int highestEpoch = 0,
  ]) : _base = base,
       _highestEpoch = highestEpoch > base.epoch ? highestEpoch : base.epoch {
    _records[base.id] = base;
    records.forEach(add);
  }

  /// The highest epoch ever seen; the next own change goes above it.
  int get highestEpoch => _highestEpoch;

  /// False for a known record. A full snapshot replaces a notice of the same
  /// id: its id is the hash of its bytes, a notice only claims one.
  bool add(GroupRecord record) {
    final known = _records[record.id];
    if (known != null &&
        (known.id == _base.id || record.isNotice || !known.isNotice)) {
      return false;
    }
    _records[record.id] = record;
    if (record.epoch > _highestEpoch) _highestEpoch = record.epoch;
    _path = null;
    final held = waiting;
    if (held.length > maxWaiting) {
      held.sort((a, b) {
        final c = a.receivedAtMs.compareTo(b.receivedAtMs);
        return c != 0 ? c : a.id.compareTo(b.id);
      });
      for (final old in held.take(held.length - maxWaiting)) {
        _records.remove(old.id);
        _evicted.add(old.id);
      }
      _path = null;
    }
    return true;
  }

  /// From the base to the snapshot in force.
  List<GroupRecord> get path => _path ??= List.unmodifiable(_computePath());

  GroupRecord get head => path.last;

  /// On the path, or a change by an admin that lost against it.
  bool isValid(String id) => _validIds().contains(id);

  List<GroupRecord> get losing {
    final onPath = {for (final r in path) r.id};
    final valid = _validIds();
    return _sorted(
      _records.values.where(
        (r) => valid.contains(r.id) && !onPath.contains(r.id),
      ),
    );
  }

  /// Records that nothing makes valid yet.
  List<GroupRecord> get waiting {
    final valid = _validIds();
    return _sorted(_records.values.where((r) => !valid.contains(r.id)));
  }

  static List<GroupRecord> _sorted(Iterable<GroupRecord> records) =>
      records.toList()..sort((a, b) => a.id.compareTo(b.id));

  /// Its parent is held and does not allow it.
  bool _rejected(GroupRecord r) {
    if (r.id == _base.id) return false;
    final parent = _records[r.parentId];
    if (parent == null || parent.isNotice || _rejected(parent)) return false;
    return r.epoch <= parent.epoch ||
        !parent.adminIds.contains(r.signerIdHex ?? '');
  }

  /// The valid children of each record, and the records without a usable
  /// parent (unknown, a notice, or itself rejected).
  (Map<String, List<GroupRecord>>, List<GroupRecord>) _links() {
    final children = <String, List<GroupRecord>>{};
    final roots = <GroupRecord>[];
    for (final r in _records.values) {
      if (r.id == _base.id || _rejected(r)) continue;
      final parent = _records[r.parentId];
      if (parent == null || parent.isNotice || _rejected(parent)) {
        roots.add(r);
      } else {
        (children[parent.id] ??= []).add(r);
      }
    }
    return (children, roots);
  }

  /// The most different signers out of [admins] on one chain from [r] down.
  static int _weight(
    GroupRecord r,
    Set<String> admins,
    Map<String, List<GroupRecord>> children,
  ) {
    var best = 0;
    final signers = <String>{};
    void walk(GroupRecord node) {
      final signer = node.signerIdHex;
      final added =
          signer != null && admins.contains(signer) && signers.add(signer);
      if (signers.length > best) best = signers.length;
      for (final child in children[node.id] ?? const <GroupRecord>[]) {
        walk(child);
      }
      if (added) signers.remove(signer);
    }

    walk(r);
    return best;
  }

  /// Hangs on the parent and the signer, so that no content can improve it.
  String _rank(String? parentId, String signerIdHex) => HEX.encode(
    crypto.digest.hash([
      ...utf8.encode('rp-group-rank'),
      ...HEX.decode(groupId),
      if (parentId != null)
        ...parentId.startsWith('base:')
            ? utf8.encode(parentId)
            : HEX.decode(parentId),
      ...HEX.decode(signerIdHex),
    ]),
  );

  GroupRecord _winner(
    List<GroupRecord> siblings,
    Set<String> admins,
    Map<String, List<GroupRecord>> children,
  ) {
    if (siblings.length == 1) return siblings.single;
    final keys = {
      for (final r in siblings)
        r.id: (_weight(r, admins, children), _rank(r.parentId, r.signerIdHex!)),
    };
    return siblings.reduce((a, b) {
      final (weightA, rankA) = keys[a.id]!;
      final (weightB, rankB) = keys[b.id]!;
      var c = weightB.compareTo(weightA);
      if (c == 0) c = rankA.compareTo(rankB);
      if (c == 0) c = a.id.compareTo(b.id);
      return c <= 0 ? a : b;
    });
  }

  List<GroupRecord> _descend(
    GroupRecord from,
    Map<String, List<GroupRecord>> children,
  ) {
    final chain = [from];
    while (children[chain.last.id] != null) {
      final parent = chain.last;
      chain.add(_winner(children[parent.id]!, parent.adminIds, children));
    }
    return chain;
  }

  List<GroupRecord> _computePath() {
    final (children, roots) = _links();
    final path = _descend(_base, children);
    // Roots naming the same missing parent compete like siblings. Those of
    // the base's parent have already lost against the base.
    final groups = <String, List<GroupRecord>>{};
    for (final r in roots) {
      if (_base.parentId != null && r.parentId == _base.parentId) continue;
      (groups[r.parentId ?? 'id:${r.id}'] ??= []).add(r);
    }
    while (true) {
      // A notice has no list: the admins before it still count.
      final admins = path.lastWhere((r) => !r.isNotice, orElse: () => _base);
      final adminIds = admins.adminIds;
      String? taken;
      List<GroupRecord>? tree;
      for (final entry in groups.entries) {
        final eligible = entry.value
            .where((r) => adminIds.contains(r.signerIdHex))
            .toList();
        if (eligible.isEmpty) continue;
        final chain = _descend(_winner(eligible, adminIds, children), children);
        if (chain.last.epoch <= path.last.epoch) continue;
        final first = chain.first, best = tree?.first;
        if (best == null ||
            first.epoch < best.epoch ||
            (first.epoch == best.epoch && first.id.compareTo(best.id) < 0)) {
          taken = entry.key;
          tree = chain;
        }
      }
      if (tree == null) return path;
      groups.remove(taken);
      path.addAll(tree);
    }
  }

  Set<String> _validIds() {
    final (children, roots) = _links();
    final admins = {for (final r in path) ...r.adminIds};
    final valid = <String>{};
    final open = [
      ...path,
      ...roots.where((r) => admins.contains(r.signerIdHex)),
    ];
    while (open.isNotEmpty) {
      final r = open.removeLast();
      if (valid.add(r.id)) open.addAll(children[r.id] ?? const []);
    }
    return valid;
  }

  /// [from] and everything naming it, without going through [keep].
  Set<String> _subtree(String from, Set<String> keep) {
    final found = <String>{};
    final open = [from];
    while (open.isNotEmpty) {
      final id = open.removeLast();
      if (keep.contains(id) || !found.add(id)) continue;
      open.addAll([
        for (final r in _records.values)
          if (r.parentId == id && r.id != _base.id) r.id,
      ]);
    }
    return found;
  }

  /// Drops what is older than [maxAgeMs] without moving the head, and
  /// returns the ids whose keys can go.
  List<String> prune(int nowMs) {
    final limit = nowMs - maxAgeMs;
    final removed = [..._evicted];
    _evicted.clear();
    void drop(Iterable<String> ids) {
      for (final id in ids.toList()) {
        if (_records.remove(id) != null) removed.add(id);
      }
      _path = null;
    }

    // A parent that ages out takes its losing children along; the winning
    // one becomes the base. A notice cannot: the admins before it still count.
    while (_base.receivedAtMs < limit) {
      final i = path.indexWhere((r) => !r.isNotice, 1);
      if (i < 0) break;
      final keep = {for (final r in path.skip(i)) r.id};
      final gone = <String>{};
      for (final r in path.take(i + 1)) {
        if (!keep.contains(r.id)) gone.addAll(_subtree(r.id, keep));
        // Whoever competed with it for the same parent has lost.
        if (r.parentId == null) continue;
        for (final other in _records.values) {
          if (other.parentId == r.parentId && other.id != r.id) {
            gone.addAll(_subtree(other.id, keep));
          }
        }
      }
      _base = path[i];
      drop(gone);
    }
    // Rejected records and trees apart from the path age by themselves.
    final onPath = {for (final r in path) r.id};
    bool old(String id) => _records[id]!.receivedAtMs < limit;
    drop([
      for (final r in _records.values)
        if (!onPath.contains(r.id) && _rejected(r) && old(r.id)) r.id,
    ]);
    // Trees naming the same missing parent age together: without the one that
    // won among them, another could take over the head.
    final groups = <String, List<String>>{};
    for (final r in _links().$2) {
      (groups[r.parentId ?? 'id:${r.id}'] ??= []).add(r.id);
    }
    for (final roots in groups.values) {
      if (roots.any(onPath.contains)) continue;
      final trees = {for (final id in roots) ..._subtree(id, onPath)};
      if (trees.every((id) => !_records.containsKey(id) || old(id))) {
        drop(trees);
      }
    }
    return removed;
  }

  Map<String, Object?> toJson() => {
    'group': groupId,
    'me': myMemberId,
    'highestEpoch': _highestEpoch,
    'base': _base.toJson(),
    'records': [
      for (final r in _records.values)
        if (r.id != _base.id) r.toJson(),
    ],
    'evicted': _evicted,
  };

  factory GroupHistory.fromJson(Map<String, dynamic> j) => GroupHistory(
    j['group'] as String,
    j['me'] as String,
    GroupRecord.fromJson(j['base'] as Map<String, dynamic>),
    [
      for (final r in j['records'] as List)
        GroupRecord.fromJson(r as Map<String, dynamic>),
    ],
    j['highestEpoch'] as int,
  ).._evicted.addAll((j['evicted'] as List).cast<String>());
}

/// Whether some app may stay on another snapshot unless an admin makes one
/// more change: a lost or waiting one is not below the head's epoch.
///
/// A twin of the head (same parent, list and name) does not count. Two admins
/// catching up at once make twins, which every app ranks alike, so they do
/// not set each other off again; any other change goes above all seen.
bool needsCatchUp(GroupHistory history) {
  final head = history.head;
  if (head.isNotice) return false;
  String content(GroupRecord r) => jsonEncode([
    r.name,
    [for (final m in r.members) '${m.memberIdHex} ${m.isAdmin}']..sort(),
  ]);
  final others = [...history.losing, ...history.waiting];
  // A waiting record's own list proves nothing about who is admin.
  final admins = {
    for (final r in [...history.path, ...history.losing]) ...r.adminIds,
  };
  return others.any(
    (r) =>
        !r.isNotice &&
        r.epoch >= head.epoch &&
        !history._rejected(r) &&
        admins.contains(r.signerIdHex) &&
        (head.lists(r.signerIdHex!) ||
            r.members.any((m) => head.lists(m.memberIdHex))) &&
        !(r.parentId == head.parentId && content(r) == content(head)),
  );
}

/// The place of [myId] in the order in which the head's admins catch up,
/// 0 for the first one, -1 if it is no admin.
int catchUpTurn(GroupHistory history, String myId) {
  final head = history.head;
  final ranks = {
    for (final id in head.adminIds) id: history._rank(head.id, id),
  };
  final order = ranks.keys.toList()
    ..sort((a, b) => ranks[a]!.compareTo(ranks[b]!));
  return order.indexOf(myId);
}

/// Members listed in a losing change but not in the head, who have to be
/// told that they are out.
List<GroupMemberInfo> strays(GroupHistory history) {
  final head = history.head;
  if (head.isNotice) return const [];
  final found = <String, GroupMemberInfo>{};
  final lost = history.losing..sort((a, b) => a.epoch.compareTo(b.epoch));
  for (final record in lost) {
    for (final m in record.members) {
      if (!head.lists(m.memberIdHex)) found[m.memberIdHex] = m;
    }
  }
  return [for (final id in found.keys.toList()..sort()) found[id]!];
}
