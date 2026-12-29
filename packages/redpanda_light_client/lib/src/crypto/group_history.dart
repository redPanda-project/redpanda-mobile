/// Which member list of a group is in force when several admins change it.
///
/// A change is a full snapshot built on an earlier one. Every app keeps the
/// recent snapshots (without secrets) as records; the one in force is a
/// function of the set of records, never of the order they arrived in.
library;

import 'dart:convert';
import 'dart:math';

import 'package:hex/hex.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/group_intents.dart';
import 'package:redpanda_light_client/src/crypto/group_record.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';

export 'package:redpanda_light_client/src/crypto/group_record.dart';

/// The records of one group and what follows from them.
class GroupHistory {
  /// How long a node keeps mail, and so how long a competitor may still come.
  static const int maxAgeMs = 7 * 24 * 60 * 60 * 1000;

  /// Lost changes named to one member at most, the latest first.
  static const int maxNamed = 8;

  /// The oldest received records off the path go beyond this number.
  static const int maxOffPath = 256;

  /// How far above the head a record may be. Honest changes go up by one;
  /// without a limit a single record could use up the whole range.
  static const int maxAhead = 1 << 20;

  /// How far above the head a record off the path can raise [highestEpoch],
  /// so that it cannot push the own next change out of reach.
  static const int maxRaise = 1024;

  final String groupId;
  final String myMemberId;
  GroupRecord _base;
  final Map<String, GroupRecord> _records = {};
  final List<String> _evicted = [];
  int _highestEpoch;

  // What follows from [_records], computed once after each change of them.
  _Links? _cachedLinks;
  List<GroupRecord>? _cachedPath;
  Set<String>? _cachedValid;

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
    _evict();
    _see();
  }

  /// The highest epoch of a valid record ever seen; the next own change goes
  /// above it.
  int get highestEpoch {
    _see();
    return _highestEpoch;
  }

  /// Who is an admin in a valid record.
  Set<String> get knownAdmins => {
    for (final r in _records.values)
      if (isValid(r.id)) ...r.adminIds,
  };

  /// Ids a limit has thrown out, not yet reported by [prune].
  Set<String> get evicted => _evicted.toSet();

  void remove(String id) {
    if (id != _base.id && _records.remove(id) != null) _changed();
  }

  /// Whether the record is held afterwards. Not held are a list without a
  /// signer, one more than [maxAhead] above the head, one which is at once
  /// the oldest beyond [maxOffPath], and one that competes with the base: it
  /// came too late, and what is built on it is to count as a new root.
  bool add(GroupRecord record) {
    if (_records.containsKey(record.id)) return true;
    if (record.epoch - _headEpoch > maxAhead) return false;
    if (record.parentId != null && record.parentId == _base.parentId) {
      // It lost against the base, but its epoch has been used.
      final epoch = min(record.epoch, _headEpoch + maxRaise);
      if (epoch > _highestEpoch) _highestEpoch = epoch;
      return false;
    }
    if (_insert(record)) {
      _evict();
      _see();
    }
    return _records.containsKey(record.id);
  }

  GroupRecord? record(String id) => _records[id];

  Iterable<GroupRecord> get records => _records.values;

  /// Drops waiting records beyond [max], first those whose signer is an admin
  /// in no valid one, the oldest first; [prune] reports them.
  void limitWaiting(int max) {
    final found = waiting;
    if (found.length <= max) return;
    final admins = knownAdmins;
    int known(GroupRecord r) => admins.contains(r.signerIdHex) ? 1 : 0;
    found.sort((a, b) {
      final c = known(a).compareTo(known(b));
      return c != 0 ? c : a.receivedAtMs.compareTo(b.receivedAtMs);
    });
    for (final old in found.take(found.length - max)) {
      _records.remove(old.id);
      _evicted.add(old.id);
    }
    _changed();
  }

  /// The head's epoch; a notice about a lost change does not count.
  int get _headEpoch => path.lastWhere((r) => r.lostId == null).epoch;

  void _see() {
    final head = _headEpoch;
    if (head > _highestEpoch) _highestEpoch = head;
    for (final r in _records.values) {
      if (r.lostId != null || !isValid(r.id)) continue;
      final epoch = min(r.epoch, head + maxRaise);
      if (epoch > _highestEpoch) _highestEpoch = epoch;
    }
  }

  bool _insert(GroupRecord record) {
    if (record.signerIdHex == null || _records.containsKey(record.id)) {
      return false;
    }
    _records[record.id] = record;
    _changed();
    return true;
  }

  void _changed() {
    _cachedLinks = null;
    _cachedPath = null;
    _cachedValid = null;
  }

  void _evict() {
    if (_records.length <= maxOffPath + 1) return;
    final onPath = {_base.id, for (final r in path) r.id};
    final off = [
      for (final r in _records.values)
        if (!onPath.contains(r.id)) r,
    ];
    if (off.length <= maxOffPath) return;
    off.sort((a, b) {
      final c = a.receivedAtMs.compareTo(b.receivedAtMs);
      return c != 0 ? c : a.id.compareTo(b.id);
    });
    for (final old in off.take(off.length - maxOffPath)) {
      _records.remove(old.id);
      _evicted.add(old.id);
    }
    _changed();
  }

  /// From the base to the snapshot in force.
  List<GroupRecord> get path =>
      _cachedPath ??= List.unmodifiable(_computePath());

  GroupRecord get head => path.last;

  /// On the path, or a change by an admin that lost against it.
  bool isValid(String id) => _valid.contains(id);

  List<GroupRecord> get losing {
    final onPath = {for (final r in path) r.id};
    return _sorted(
      _records.values.where(
        (r) => _valid.contains(r.id) && !onPath.contains(r.id),
      ),
    );
  }

  /// Whether the losing record [id] arrived more than [graceMs] after the one
  /// in force in its place: the sibling on the path of it or of what it was
  /// built on, or else the head.
  bool cameLate(String id, int graceMs) {
    final record = _records[id];
    final path = this.path;
    if (record == null || path.any((r) => r.id == id)) return false;
    GroupRecord? at = record;
    GroupRecord? winner;
    while (at != null && winner == null) {
      final parentId = at.parentId;
      if (parentId != null) {
        winner = path
            .skip(1)
            .where((r) => !r.isNotice && r.parentId == parentId)
            .firstOrNull;
      }
      final up = _records[parentId];
      at = up != null && up.epoch < at.epoch ? up : null;
    }
    return record.receivedAtMs - (winner ?? head).receivedAtMs > graceMs;
  }

  /// Records that nothing makes valid yet.
  List<GroupRecord> get waiting =>
      _sorted(_records.values.where((r) => !_valid.contains(r.id)));

  static List<GroupRecord> _sorted(Iterable<GroupRecord> records) =>
      records.toList()..sort((a, b) => a.id.compareTo(b.id));

  _Links get _links => _cachedLinks ??= _computeLinks();

  /// Parents before children: a link only counts if the epoch goes up, so
  /// that no record can be its own ancestor. Notices about lost changes are
  /// not part of the tree.
  _Links _computeLinks() {
    final children = <String, List<GroupRecord>>{};
    final roots = <GroupRecord>[];
    final rejected = <String>{};
    final byEpoch = _records.values.toList()
      ..sort((a, b) => a.epoch.compareTo(b.epoch));
    for (final r in byEpoch) {
      if (r.id == _base.id || r.lostId != null) continue;
      final parent = _records[r.parentId];
      if (parent == null) {
        roots.add(r);
      } else if (r.epoch <= parent.epoch) {
        rejected.add(r.id);
      } else if (rejected.contains(parent.id)) {
        roots.add(r);
      } else if (parent.adminIds.contains(r.signerIdHex)) {
        (children[parent.id] ??= []).add(r);
      } else {
        rejected.add(r.id);
      }
    }
    return (children: children, roots: roots, rejected: rejected);
  }

  /// The most different signers out of [admins] on one chain from [r] down.
  static int _weight(
    GroupRecord r,
    Set<String> admins,
    Map<String, List<GroupRecord>> children,
  ) {
    var best = 0;
    final signers = <String>{};
    // Depth first. A null node takes its signer out again on the way back.
    final open = <(GroupRecord?, String?)>[(r, null)];
    while (open.isNotEmpty) {
      final (node, done) = open.removeLast();
      if (node == null) {
        signers.remove(done);
        continue;
      }
      final signer = node.signerIdHex!;
      if (admins.contains(signer) && signers.add(signer)) {
        open.add((null, signer));
      }
      if (signers.length > best) best = signers.length;
      for (final child in children[node.id] ?? const <GroupRecord>[]) {
        open.add((child, null));
      }
    }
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
    final notices = _lostNotices(path.last);
    if (notices.isNotEmpty) path.add(notices.first);
    return path;
  }

  /// The notices that [top] lost, by an admin of it or by the one who left
  /// by it.
  List<GroupRecord> _lostNotices(GroupRecord top) => _sorted(
    _records.values.where(
      (r) =>
          r.lostId == top.id &&
          (top.adminIds.contains(r.signerIdHex) ||
              r.signerIdHex == top.signerIdHex && _isLeave(top)),
    ),
  );

  static bool _isLeave(GroupRecord r) =>
      !r.isNotice && !r.lists(r.signerIdHex ?? '');

  /// Whether [r] is, or is built on a chain down from, a record of the path.
  bool forksFromPath(GroupRecord r) {
    final onPath = {for (final p in path) p.id};
    GroupRecord? at = r;
    while (at != null) {
      if (onPath.contains(at.parentId)) return true;
      final up = _records[at.parentId];
      at = up != null && up.epoch < at.epoch ? up : null;
    }
    return false;
  }

  /// Whether somebody has acted since the leave `path[i]` who was a member
  /// before the leaver's own changes which end with it.
  bool _answered(List<GroupRecord> path, int i) {
    final leaver = path[i].signerIdHex;
    var from = i;
    while (from > 1 && path[from - 1].signerIdHex == leaver) {
      from--;
    }
    // Who joined by an invitation starts from a list which names the inviter
    // and itself: it was not there before, and can tell of nobody else.
    final start = path[from - 1];
    final before = {
      for (final m in start.members)
        if (start.epoch != 0 || m.memberIdHex != myMemberId) m.memberIdHex,
    };
    // Also on a branch which lost since.
    final children = _links.children;
    final since = [...?children[path[i].id]];
    for (var k = 0; k < since.length; k++) {
      final r = since[k];
      if (r.signerIdHex != leaver && before.contains(r.signerIdHex)) {
        return true;
      }
      since.addAll(children[r.id] ?? const []);
    }
    // And what hangs on nothing known.
    return path
        .skip(i + 1)
        .any((r) => r.signerIdHex != leaver && before.contains(r.signerIdHex));
  }

  List<GroupRecord> _treePath() {
    final (:children, :roots, rejected: _) = _links;
    final path = _descend(_base, children);
    // Roots naming the same missing parent compete like siblings. Those of
    // the base's parent have already lost against the base.
    final groups = <String, List<GroupRecord>>{};
    for (final r in roots) {
      if (_base.parentId != null && r.parentId == _base.parentId) continue;
      (groups[r.parentId ?? 'id:${r.id}'] ??= []).add(r);
    }
    final compared = <String>{};
    while (true) {
      // The first leave on the path which its signer has taken back, unless
      // somebody who was there before has acted since. What others built on it
      // gives way to what the signer builds instead.
      var back = -1;
      for (var i = 1; i < path.length && back < 0; i++) {
        final r = path[i];
        if (_isLeave(r) &&
            (i + 1 == path.length ||
                path[i + 1].signerIdHex != r.signerIdHex) &&
            _lostNotices(r).isNotEmpty &&
            !_answered(path, i)) {
          back = i;
        }
      }
      // A notice has no list: the admins before it still count. A head which
      // lost says nothing about who is one now: all those on the path count.
      final adminIds = _lostNotices(path.last).isEmpty
          ? path.lastWhere((r) => !r.isNotice, orElse: () => _base).adminIds
          : {for (final r in path) ...r.adminIds};
      final leaver = back < 0 ? null : path[back].signerIdHex!;
      bool instead(GroupRecord r) =>
          r.signerIdHex == leaver && r.epoch > path[back].epoch;
      List<GroupRecord>? tree, among;
      final open = [...groups.values];
      while (open.isNotEmpty) {
        final siblings = open
            .removeLast()
            .where((r) => !compared.contains(r.id))
            .toList();
        // Who is an admin in one that counts was most likely one before too.
        final known = {...adminIds, ?leaver};
        var eligible = <GroupRecord>[];
        while (true) {
          final now = siblings
              .where((r) => known.contains(r.signerIdHex))
              .toList();
          if (now.length == eligible.length) break;
          eligible = now;
          for (final r in now) {
            known.addAll(r.adminIds);
          }
        }
        if (eligible.isEmpty) {
          // None can be accepted: what was built on them counts as roots.
          open.addAll([
            for (final r in siblings)
              if (children[r.id] != null) children[r.id]!,
          ]);
          continue;
        }
        final chain = _descend(_winner(eligible, known, children), children);
        final replaces = leaver != null && instead(chain.first);
        if (chain.last.epoch <= path.last.epoch && !replaces) continue;
        final first = chain.first, best = tree?.first;
        if (best == null ||
            first.epoch < best.epoch ||
            (first.epoch == best.epoch && first.id.compareTo(best.id) < 0)) {
          among = eligible;
          tree = chain;
        }
      }
      if (tree == null) return path;
      // A sibling whose signer was unknown stays open.
      compared.addAll(among!.map((r) => r.id));
      if (leaver != null && instead(tree.first)) {
        path.removeRange(back + 1, path.length);
      }
      path.addAll(tree);
    }
  }

  Set<String> get _valid => _cachedValid ??= _computeValid();

  /// A record with an unknown parent counts if an admin of the head signed it,
  /// or an earlier one a sibling of such a record on the path. While the head
  /// is a notice about a lost change, every earlier admin counts.
  Set<String> _computeValid() {
    final (:children, :roots, rejected: _) = _links;
    final all = {for (final r in path) ...r.adminIds};
    final admins = path.last.lostId != null
        ? all
        : path.lastWhere((r) => !r.isNotice, orElse: () => _base).adminIds;
    final onPath = {for (final r in path) r.id};
    final parents = {
      for (final r in roots)
        if (onPath.contains(r.id)) ?r.parentId,
    };
    final valid = <String>{};
    final open = [
      ...path,
      ...roots.where(
        (r) =>
            admins.contains(r.signerIdHex) ||
            parents.contains(r.parentId) && all.contains(r.signerIdHex),
      ),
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

  /// What is due after records or time have moved on: intents whose record
  /// lost are queued again, old records go. Returns the ids whose keys can
  /// go. In this order, or an intent carried out long ago would be repeated.
  List<String> settle(GroupIntents intents, int nowMs) {
    intents.requeueLost(path);
    final removed = prune(nowMs);
    intents.forget(removed);
    return removed;
  }

  /// Whether `path[k]` lost and what follows it was not built on it.
  bool _lostBelowRoot(List<GroupRecord> path, int k) =>
      path[k + 1].parentId != path[k].id && _lostNotices(path[k]).isNotEmpty;

  /// A step of [settle], which is what to call. Drops what is older than
  /// [maxAgeMs] without moving the head.
  List<String> prune(int nowMs) {
    _see();
    final limit = nowMs - maxAgeMs;
    final removed = [..._evicted];
    _evicted.clear();
    void drop(Iterable<String> ids) {
      for (final id in ids.toList()) {
        if (_records.remove(id) != null) removed.add(id);
      }
      _changed();
    }

    // A parent that ages out takes its losing children along; the winning
    // one becomes the base. A notice cannot: the admins before it still count.
    // Not before the child is old: a competitor may still be on its way.
    while (true) {
      var i = path.indexWhere((r) => !r.isNotice, 1);
      if (i < 0) break;
      // A sibling taken later must not be left behind the new base.
      for (var j = i + 1; j < path.length; j++) {
        final parent = path[j].parentId;
        if (parent != null &&
            path.sublist(1, i + 1).any((r) => r.parentId == parent)) {
          i = j;
        }
      }
      // A root taken after a lost head hangs on all the lists before it:
      // the base moves there in one step.
      for (var k = i; k + 1 < path.length; k++) {
        if (_lostBelowRoot(path, k)) i = k + 1;
      }
      while (i < path.length && path[i].isNotice) {
        i++;
      }
      if (i == path.length || path[i].receivedAtMs >= limit) break;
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
          final up = _records[at.parentId];
          at = up != null && up.epoch < at.epoch ? up : null;
          if (at != null) gone.addAll(_subtree(at.id, keep));
        }
      }
      _base = path[i];
      drop(gone);
    }
    // Rejected records, unused notices and trees apart from the path age by
    // themselves.
    final onPath = {for (final r in path) r.id};
    // Such a root needs the notice as long as the lost list is kept.
    final needed = {
      for (var k = 0; k + 1 < path.length; k++)
        if (_lostBelowRoot(path, k)) path[k].id,
    };
    bool old(String id) => _records[id]!.receivedAtMs < limit;
    drop([
      for (final r in _records.values)
        if (!onPath.contains(r.id) &&
            !needed.contains(r.lostId) &&
            (r.lostId != null || _links.rejected.contains(r.id)) &&
            old(r.id))
          r.id,
    ]);
    // Trees naming the same missing parent age together: without the one that
    // won among them, another could take over the head.
    final groups = <String, List<String>>{};
    for (final r in _links.roots) {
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

  /// Throws [FormatException] for anything else than [toJson] writes.
  factory GroupHistory.fromJson(Map<String, dynamic> j) => readingJson(
    () => GroupHistory(
      j['group'] as String,
      j['me'] as String,
      GroupRecord.fromJson(j['base'] as Map<String, dynamic>),
      [
        for (final r in j['records'] as List)
          GroupRecord.fromJson(r as Map<String, dynamic>),
      ],
      j['highestEpoch'] as int,
    ).._evicted.addAll((j['evicted'] as List).cast<String>()),
  );
}

typedef _Links = ({
  Map<String, List<GroupRecord>> children,
  List<GroupRecord> roots,
  Set<String> rejected,
});

/// Whom to tell that a lost change does not hold: members listed in one but
/// not in the head, with each change to name, as nobody knows which of them
/// they have in force. Only changes in which the own member is an admin, or
/// which it left by.
List<({GroupMemberInfo member, GroupRecord lost})> strays(
  GroupHistory history,
) {
  final head = history.head;
  final me = history.myMemberId;
  // Who was removed only knows the list it was removed from, and speaks for
  // its own changes alone: whom they added, nobody else may know of.
  final removed = head.isNotice && head.lostId == null;
  final kept = removed ? history.record(head.parentId ?? '') : head;
  if (kept == null || kept.isNotice || !removed && !kept.lists(me)) {
    return const [];
  }
  // The latest first; of two made at once, the one the receiver ranks higher.
  String rank(GroupRecord r) => history._rank(r.parentId, r.signerIdHex!);
  // Not for a list of a former admin which hangs on nothing known, whoever it
  // names. The own leave is taken back the same way.
  final lost =
      history.losing
          .where(
            (r) =>
                !r.isNotice &&
                (!removed || r.signerIdHex == me) &&
                (r.adminIds.contains(me) ||
                    r.signerIdHex == me && !r.lists(me)) &&
                (removed ||
                    head.adminIds.contains(r.signerIdHex) ||
                    history.forksFromPath(r)),
          )
          .toList()
        ..sort((a, b) {
          var c = b.epoch.compareTo(a.epoch);
          if (c == 0) c = rank(a).compareTo(rank(b));
          return c != 0 ? c : a.id.compareTo(b.id);
        });
  final found = <String, List<({GroupMemberInfo member, GroupRecord lost})>>{};
  for (final record in lost) {
    for (final m in record.members) {
      if (m.memberIdHex == me || kept.lists(m.memberIdHex)) continue;
      final named = found[m.memberIdHex] ??= [];
      if (named.length < GroupHistory.maxNamed) {
        named.add((member: m, lost: record));
      }
    }
  }
  return [for (final id in found.keys.toList()..sort()) ...found[id]!];
}
