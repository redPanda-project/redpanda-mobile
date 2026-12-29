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

  /// How far above the head a record may be. Honest changes go up by one;
  /// without a limit a single record could use up the whole range.
  static const int maxAhead = 1 << 20;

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
    // Stored records were within [maxAhead] when they arrived.
    records.forEach(_insert);
    _see(_records.values);
  }

  /// The highest epoch ever seen; the next own change goes above it.
  int get highestEpoch => _highestEpoch;

  /// False for a known record and for one more than [maxAhead] above the
  /// head. A full snapshot replaces a notice of the same id: its id is the
  /// hash of its bytes, a notice only claims one.
  bool add(GroupRecord record) {
    if (record.epoch - _headEpoch > maxAhead || !_insert(record)) return false;
    _see([record]);
    return true;
  }

  /// The head's epoch; a notice about a lost change does not count.
  int get _headEpoch => path.lastWhere((r) => r.lostId == null).epoch;

  /// Raises [highestEpoch]. Only half of [maxAhead] counts, so that a record
  /// which does not take over cannot push the own next change out of reach.
  void _see(Iterable<GroupRecord> records) {
    final head = _headEpoch;
    if (head > _highestEpoch) _highestEpoch = head;
    for (final r in records) {
      if (r.lostId == null &&
          r.epoch - head <= maxAhead ~/ 2 &&
          r.epoch > _highestEpoch) {
        _highestEpoch = r.epoch;
      }
    }
  }

  bool _insert(GroupRecord record) {
    final known = _records[record.id];
    if (known != null &&
        (known.id == _base.id || record.isNotice || !known.isNotice)) {
      return false;
    }
    _records[record.id] = record;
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
  /// parent (unknown, a notice, or itself rejected). Notices about lost
  /// changes are not part of the tree.
  (Map<String, List<GroupRecord>>, List<GroupRecord>) _links() {
    final children = <String, List<GroupRecord>>{};
    final roots = <GroupRecord>[];
    for (final r in _records.values) {
      if (r.id == _base.id || r.lostId != null || _rejected(r)) continue;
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
    final path = _treePath();
    final top = path.last;
    final notices = _sorted(
      _records.values.where(
        (r) => r.lostId == top.id && top.adminIds.contains(r.signerIdHex),
      ),
    );
    if (notices.isNotEmpty) path.add(notices.first);
    return path;
  }

  List<GroupRecord> _treePath() {
    final (children, roots) = _links();
    final path = _descend(_base, children);
    // Roots naming the same missing parent compete like siblings. Those of
    // the base's parent have already lost against the base.
    final groups = <String, List<GroupRecord>>{};
    for (final r in roots) {
      if (_base.parentId != null && r.parentId == _base.parentId) continue;
      (groups[r.parentId ?? 'id:${r.id}'] ??= []).add(r);
    }
    final taken = <String>{};
    while (true) {
      // A notice has no list: the admins before it still count.
      final admins = path.lastWhere((r) => !r.isNotice, orElse: () => _base);
      final adminIds = admins.adminIds;
      String? next;
      List<GroupRecord>? tree;
      final open = [for (final e in groups.entries) (e.key, e.value)];
      while (open.isNotEmpty) {
        final (key, siblings) = open.removeLast();
        if (taken.contains(key)) continue;
        final eligible = siblings
            .where((r) => adminIds.contains(r.signerIdHex))
            .toList();
        if (eligible.isEmpty) {
          // None can be accepted: what was built on them counts as roots.
          open.addAll([
            for (final r in siblings)
              if (children[r.id] != null) (r.id, children[r.id]!),
          ]);
          continue;
        }
        final chain = _descend(_winner(eligible, adminIds, children), children);
        if (chain.last.epoch <= path.last.epoch) continue;
        final first = chain.first, best = tree?.first;
        if (best == null ||
            first.epoch < best.epoch ||
            (first.epoch == best.epoch && first.id.compareTo(best.id) < 0)) {
          next = key;
          tree = chain;
        }
      }
      if (tree == null) return path;
      taken.add(next!);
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
        // Whoever competed with it for the same parent has lost, and so has
        // whoever competed with what it was built on. That can be off the
        // path, under a root which could not be accepted.
        GroupRecord? at = r;
        while (at != null && at.parentId != null) {
          for (final other in _records.values) {
            if (other.parentId == at.parentId && other.id != at.id) {
              gone.addAll(_subtree(other.id, keep));
            }
          }
          at = _records[at.parentId];
          if (at != null) gone.addAll(_subtree(at.id, keep));
        }
      }
      _base = path[i];
      drop(gone);
    }
    // Rejected records, unused notices and trees apart from the path age by
    // themselves.
    final onPath = {for (final r in path) r.id};
    bool old(String id) => _records[id]!.receivedAtMs < limit;
    drop([
      for (final r in _records.values)
        if (!onPath.contains(r.id) &&
            (r.lostId != null || _rejected(r)) &&
            old(r.id))
          r.id,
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

/// Whom to tell that a lost change does not hold: members listed in one but
/// not in the head, each with the change to name. Only changes in which the
/// own member is an admin, and only while it is in the head's group.
List<({GroupMemberInfo member, GroupRecord lost})> strays(
  GroupHistory history,
) {
  final head = history.head;
  final me = history.myMemberId;
  if (head.isNotice || !head.lists(me)) return const [];
  // The latest first; of two made at once, the one the receiver ranks higher.
  String rank(GroupRecord r) => history._rank(r.parentId, r.signerIdHex!);
  final lost =
      history.losing
          .where((r) => !r.isNotice && r.adminIds.contains(me))
          .toList()
        ..sort((a, b) {
          var c = b.epoch.compareTo(a.epoch);
          if (c == 0) c = rank(a).compareTo(rank(b));
          return c != 0 ? c : a.id.compareTo(b.id);
        });
  final found = <String, ({GroupMemberInfo member, GroupRecord lost})>{};
  for (final record in lost) {
    for (final m in record.members) {
      if (!head.lists(m.memberIdHex)) {
        found.putIfAbsent(m.memberIdHex, () => (member: m, lost: record));
      }
    }
  }
  return [for (final id in found.keys.toList()..sort()) found[id]!];
}
