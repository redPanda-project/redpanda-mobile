import 'dart:convert';
import 'dart:math';

import 'package:hex/hex.dart';
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/crypto/group_history.dart';
import 'package:redpanda_light_client/src/crypto/group_intents.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';

final _group = 'ab' * 32;
const _day = 24 * 60 * 60 * 1000;

String _mid(String n) => HEX.encode(utf8.encode(n.padRight(32, '.')));

/// `A*` is the first admin, `B+` a further one, `C` a member.
List<GroupMemberInfo> _list(String spec) => [
  for (final s in spec.split(' '))
    GroupMemberInfo(
      memberIdHex: _mid(s.replaceAll(RegExp(r'[*+]'), '')),
      displayName: s.replaceAll(RegExp(r'[*+]'), ''),
      x25519PubHex: '11' * 32,
      role: s.endsWith('*') ? 0 : (s.endsWith('+') ? 2 : 1),
    ),
];

GroupRecord _rec(
  GroupRecord? parent,
  String signer,
  String spec, {
  int? epoch,
  String name = 'g',
  String tag = '',
  String? parentId,
  int at = 0,
}) {
  final e = epoch ?? parent!.epoch + 1;
  final p = parentId ?? parent?.id;
  return GroupRecord(
    id: GroupRecord.idOf(_group, utf8.encode('$p $signer $spec $e $name $tag')),
    parentId: p,
    signerIdHex: _mid(signer),
    epoch: e,
    members: _list(spec),
    name: name,
    receivedAtMs: at,
  );
}

GroupRecord _gone(GroupRecord change, GroupRecord parent, String signer) =>
    GroupRecord.removed(
      changeId: change.id,
      signerIdHex: _mid(signer),
      parentId: parent.id,
      epoch: change.epoch,
      receivedAtMs: 0,
    );

GroupRecord _base(String spec, {int epoch = 1}) => GroupRecord(
  id: 'base:$epoch',
  epoch: epoch,
  members: _list(spec),
  name: 'g',
  receivedAtMs: 0,
);

GroupHistory _history(GroupRecord base, List<GroupRecord> records) =>
    GroupHistory(_group, _mid('A'), base, records);

/// The head, checked to be the same for the reverse order of arrival.
GroupRecord _head(GroupRecord base, List<GroupRecord> records) {
  final head = _history(base, records).head;
  expect(_history(base, records.reversed.toList()).head.id, head.id);
  return head;
}

void main() {
  final base = _base('A* B C D E');
  // The first change with a known id, built by the only admin.
  final p = _rec(null, 'A', 'A* B+ C+ D E+', epoch: 2, parentId: 'cd' * 16);

  group('rules', () {
    test('1: only an admin of the parent, with a higher epoch', () {
      final byMember = _rec(p, 'D', 'A* B+ C+ D+ E+');
      final notAbove = _rec(p, 'B', 'A* B+ C+ D E+', epoch: p.epoch);
      final h = _history(base, [p, byMember, notAbove]);
      expect(h.head.id, p.id);
      expect(h.isValid(byMember.id), isFalse);
      expect(h.waiting.map((r) => r.id), {byMember.id, notAbove.id});
    });

    test('2: the heavier branch wins, then the rank of the signer', () {
      final a = _rec(p, 'A', 'A* B+ C+ D');
      final b = _rec(p, 'B', 'A* B+ C+ E+');
      final first = _head(base, [p, a, b]);
      final (won, lost) = first.id == a.id ? (a, b) : (b, a);
      // One more signer on the lost branch turns it round.
      final more = _rec(lost, 'C', 'A* B+ C+');
      expect(_head(base, [p, a, b, more]).id, more.id);
      expect(_history(base, [p, a, b]).losing.single.id, lost.id);
      // The rank does not depend on the content.
      for (var i = 0; i < 8; i++) {
        final other = _rec(p, won == a ? 'A' : 'B', 'A* B+ C+ E+', tag: '$i');
        expect(_head(base, [p, other, lost]).id, other.id);
      }
    });

    test('2: the same signer twice, the lower id', () {
      final one = _rec(p, 'B', 'A* B+ C+ D');
      final two = _rec(p, 'B', 'A* B+ C+ E+');
      final lower = one.id.compareTo(two.id) < 0 ? one : two;
      expect(_head(base, [p, one, two]).id, lower.id);
    });

    test('2: a removed admin cannot add weight with invented signers', () {
      for (var i = 0; i < 20; i++) {
        final h1 = _rec(p, 'A', 'A* B+ C+ D', tag: '$i');
        final h2 = _rec(h1, 'B', 'A* B+ C+');
        final h3 = _rec(h2, 'C', 'A* B+ C+ D');
        const list = 'A* E+ X+ Y+ Z+';
        final e1 = _rec(p, 'E', list, tag: '$i');
        final e2 = _rec(e1, 'X', list);
        final e3 = _rec(e2, 'Y', list);
        final e4 = _rec(e3, 'Z', list);
        expect(_head(base, [p, h1, h2, h3, e1, e2, e3, e4]).id, h3.id);
      }
    });

    test('3: down to the leaf of the winning child', () {
      final a = _rec(p, 'A', 'A* B+ C+ D');
      final b = _rec(a, 'B', 'A* B+ C+');
      expect(_history(base, [b, a, p]).path.map((r) => r.id), [
        base.id,
        p.id,
        a.id,
        b.id,
      ]);
    });

    test('4: the same missing parent makes siblings', () {
      final a = _rec(p, 'A', 'A* B+ C+ D');
      final b = _rec(p, 'B', 'A* B+ C+ E+');
      final known = _head(base, [p, a, b]);
      // The same list from the database, the parent record unknown.
      final old = _base('A* B+ C+ D E+', epoch: p.epoch);
      expect(_head(old, [a, b]).id, known.id);
      // A record of a non-admin does not take the siblings' place.
      for (var i = 0; i < 8; i++) {
        final d = _rec(p, 'D', 'A* B+ C+ D+', tag: '$i');
        expect(_head(old, [a, b, d]).id, known.id);
      }
    });

    test('5: an unknown parent needs a higher epoch and a known admin', () {
      final far = _rec(null, 'B', 'A* B+ C', epoch: 9, parentId: 'ee' * 16);
      expect(_head(base, [far]).id, base.id);
      expect(_history(base, [far]).waiting.single.id, far.id);
      // B is made admin by the record that was missing until now.
      expect(_head(base, [far, p]).id, far.id);
      final old = _rec(null, 'A', 'A*', epoch: 1, parentId: 'ee' * 16);
      expect(_head(base, [old]).id, base.id);
      // Records without a parent follow each other by epoch.
      final two = _rec(null, 'A', 'A* B C', epoch: 2);
      final three = _rec(null, 'A', 'A* B', epoch: 3);
      expect(_history(base, [three, two]).path.map((r) => r.id), [
        base.id,
        two.id,
        three.id,
      ]);
    });

    test('a removal notice takes the receiver out, a later list back', () {
      final a = _rec(p, 'A', 'A* B+ C+ D');
      final notice = _gone(a, p, 'A');
      expect(_head(base, [p, notice]).id, notice.id);
      // A later list of an admin from before the notice counts again.
      final back = _rec(null, 'B', 'A* B+ E+', epoch: 9, parentId: a.id);
      expect(_head(base, [p, notice, back]).id, back.id);
    });

    test('a forged notice does not keep the real one out', () {
      final a = _rec(p, 'A', 'A* B+ C+ D');
      final forged = _gone(a, p, 'F');
      final real = _gone(a, p, 'A');
      for (final order in [
        [forged, real],
        [real, forged],
      ]) {
        final h = _history(base, [p, ...order]);
        expect(h.head.id, real.id);
      }
      // Nobody can name a notice: its id is not the change's.
      expect(real.id, isNot(a.id));
    });

    test('no record is its own ancestor', () {
      GroupRecord ring(String id, String parent, int epoch) => GroupRecord(
        id: id,
        parentId: parent,
        signerIdHex: _mid('B'),
        epoch: epoch,
        members: _list('A* B+'),
        receivedAtMs: 0,
      );
      final h = _history(base, [p, ring('r1', 'r2', 3), ring('r2', 'r1', 4)]);
      expect(h.head.id, 'r2');
      h.prune(8 * _day);
      expect(h.path.map((r) => r.id), ['r2']);
    });

    test('6: ageing does not move the head', () {
      final old = _rec(p, 'A', 'A* B+ C+ D', at: _day);
      final lost = _rec(p, 'B', 'A* B+ C+ E+', at: _day);
      final [w, l] = _head(base, [p, old, lost]).id == old.id
          ? [old, lost]
          : [lost, old];
      // The lost branch got heavier only after the winner's chain did.
      final w2 = _rec(w, 'B', 'A* B+ C+', at: 6 * _day);
      final l2 = _rec(l, 'C', 'A* B+ C+', at: 6 * _day);
      final w3 = _rec(w2, 'C', 'A* B+ C+ D', at: 9 * _day);
      final h = _history(base, [p, w, l, w2, l2, w3]);
      expect(h.head.id, w3.id);
      final removed = h.prune(8 * _day + 1);
      expect(removed, containsAll([base.id, p.id, l.id, l2.id]));
      expect(h.head.id, w3.id);
      expect(h.path.first.id, w.id);
      expect(h.highestEpoch, w3.epoch);
      // A late competitor of the base stays lost.
      h.add(_rec(p, 'B', 'A* B+', epoch: 20, at: 9 * _day));
      expect(h.head.id, w3.id);
      h.prune(100 * _day);
      expect(h.path.map((r) => r.id), [w3.id]);
      expect(h.highestEpoch, 20);
    });

    test('a child which just came does not age its parent out', () {
      final w = _rec(p, 'A', 'A* B+ C+ D', at: 30 * _day);
      final l = _rec(p, 'B', 'A* B+ C+ E+', at: 30 * _day);
      final both = _history(base, [p, w, l]).head;
      for (final [one, two] in [
        [w, l],
        [l, w],
      ]) {
        final h = _history(base, [p])..add(one);
        expect(h.prune(30 * _day + 1000), [base.id]);
        h.add(two);
        expect(h.head.id, both.id);
      }
    });

    test('at most 256 records off the path, the oldest received go first', () {
      final h = _history(base, []);
      for (var i = 0; i < 264; i++) {
        h.add(_rec(null, 'D', 'D*', epoch: 2, tag: '$i', at: i + 1));
      }
      expect(h.waiting.length, GroupHistory.maxOffPath);
      expect(h.waiting.every((r) => r.receivedAtMs > 8), isTrue);
      // One which is at once the oldest is not held.
      expect(h.add(_rec(null, 'D', 'D*', epoch: 2, tag: 'x')), isFalse);
      // The dropped ids reach the key store also after a restart.
      final back = GroupHistory.fromJson(
        jsonDecode(jsonEncode(h.toJson())) as Map<String, dynamic>,
      );
      expect(back.prune(0).length, 9);
    });

    test('a long chain loads quickly', () {
      var tip = p;
      final records = [
        p,
        for (var i = 0; i < 300; i++) tip = _rec(tip, 'B', 'A* B+ C+'),
      ];
      final watch = Stopwatch()..start();
      final h = _history(base, records);
      expect(h.head.id, tip.id);
      expect(h.waiting, isEmpty);
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    });

    test('a newcomer invited by two admins at once follows the group', () {
      final one = _rec(p, 'B', 'A* B+ C+ X');
      final two = _rec(p, 'C', 'A* B+ C+ X');
      final won = _head(base, [p, one, two]);
      final next = _rec(won, 'A', 'A* B+ C+ E X');
      // The newcomer knows only the inviter whose change lost.
      final inviter = won.id == one.id ? 'C' : 'B';
      final from = _base('$inviter+ X', epoch: 0);
      final h = _history(from, [one, two, next]);
      expect(h.head.id, next.id);
      expect(h.path.map((r) => r.id), [from.id, won.id, next.id]);
      // Ageing does not take the newcomer back.
      h.prune(8 * _day);
      expect(h.head.id, next.id);
    });

    test('invited twice, nothing following: the winner counts', () {
      final one = _rec(p, 'B', 'A* B+ C+ X');
      final two = _rec(p, 'C', 'A* B+ C+ X');
      final won = _head(base, [p, one, two]);
      final lost = won.id == one.id ? two : one;
      // The losing branch may have grown before its author heard.
      final grown = _rec(lost, lost.id == one.id ? 'B' : 'C', 'A* B+ C+ X Y');
      for (final inviter in ['B', 'C']) {
        final from = _base('$inviter+ X', epoch: 0);
        expect(_history(from, [one, two]).head.id, won.id);
        expect(_history(from, [one, two, grown]).head.id, won.id);
      }
    });

    test('changes without a parent id age', () {
      final h = _history(base, []);
      var before = base;
      for (var day = 5; day <= 200; day += 5) {
        final next = _rec(
          null,
          'A',
          'A* B',
          epoch: before.epoch + 1,
          at: day * _day,
        );
        h.add(next);
        h.prune(day * _day);
        before = next;
      }
      expect(h.head.id, before.id);
      expect(h.path.length, lessThanOrEqualTo(3));
    });

    test('after a competitor that came too late the next change counts', () {
      final a = _rec(p, 'A', 'A* B+ C+ D', at: _day);
      final b = _rec(p, 'B', 'A* B+ C+ E', at: _day);
      final won = _head(base, [p, a, b]);
      final kept = won.id == a.id ? b : a;
      final h = _history(base, [p, kept])..prune(9 * _day);
      expect(h.add(won), isFalse);
      final next = _rec(won, 'C', 'A* B+ C+ D E', at: 9 * _day);
      h.add(next);
      expect(h.head.id, next.id);
    });

    test('a list without a signer is refused', () {
      final h = _history(base, []);
      final unsigned = GroupRecord(
        id: 'ff' * 16,
        epoch: 2,
        members: _list('A*'),
        receivedAtMs: 0,
      );
      expect(h.add(unsigned), isFalse);
      expect(h.waiting, isEmpty);
    });

    test('unreadable JSON is a FormatException', () {
      for (final read in <void Function()>[
        () => GroupRecord.fromJson({'id': 1}),
        () => GroupHistory.fromJson({'group': _group}),
        () => GroupIntent.fromJson({'kind': 'remove'}),
        () => GroupIntents.fromJson({
          'next': 0,
          'queue': [
            [1],
          ],
          'done': <String, dynamic>{},
        }),
      ]) {
        expect(read, throwsFormatException);
      }
    });

    test('known ids change nothing, the JSON round trip keeps everything', () {
      final a = _rec(p, 'A', 'A* B+ C+ D', at: 5);
      final b = _rec(p, 'B', 'A* B+ C+ E+', at: 6);
      final h = _history(base, [p, a, b]);
      expect(h.add(a), isTrue);
      final json = jsonEncode(h.toJson());
      final back = GroupHistory.fromJson(
        jsonDecode(json) as Map<String, dynamic>,
      );
      expect(jsonEncode(back.toJson()), json);
      expect(back.head.id, h.head.id);
      expect(back.head.members, h.head.members);
      expect(back.highestEpoch, h.highestEpoch);
    });
  });

  group('lost changes', () {
    GroupRecord out(GroupRecord lost, String signer, {int at = 0}) =>
        GroupRecord.lost(
          changeId: lost.id,
          signerIdHex: _mid(signer),
          epoch: lost.epoch,
          receivedAtMs: at,
        );
    final lost = _rec(p, 'B', 'A* B+ C+ D E+ F');

    test('a notice takes out who has the lost change as head', () {
      final notice = out(lost, 'A');
      expect(_head(base, [p, lost, notice]).id, notice.id);
      // Before the change arrives it only waits.
      final h = _history(base, [p, notice]);
      expect(h.head.id, p.id);
      expect(h.add(lost), isTrue);
      expect(h.head.id, notice.id);
    });

    test('a notice counts only from an admin of the lost change', () {
      expect(_head(base, [p, lost, out(lost, 'D')]).id, lost.id);
      // Such a notice does not keep the right one out.
      final right = out(lost, 'A');
      expect(_head(base, [p, lost, out(lost, 'D'), right]).id, right.id);
      // Of two valid ones the same is taken, whichever came first.
      _head(base, [p, lost, right, out(lost, 'B')]);
    });

    test('a notice does not beat a later change', () {
      final again = _rec(lost, 'A', 'A* B+ C+ D E+ F');
      final notice = out(lost, 'A', at: _day);
      expect(_head(base, [p, lost, notice, again]).id, again.id);
      final h = _history(base, [p, lost, notice, again]);
      expect(h.prune(9 * _day), contains(notice.id));
      expect(h.head.id, again.id);
    });

    test('after a lost head, who was admin on the way can go on', () {
      // C was admin until the change before the lost one.
      final q = _rec(p, 'A', 'A* B+ C D E+');
      final gone = _rec(q, 'B', 'A* B+ C D E+ F');
      final next = _rec(null, 'C', 'A* C+', epoch: 9, parentId: 'ee' * 16);
      expect(_head(base, [p, q, gone, next]).id, gone.id);
      expect(_head(base, [p, q, gone, next, out(gone, 'A')]).id, next.id);
      // After a plain removal only the last list counts.
      expect(
        _head(base, [p, q, _gone(gone, q, 'A'), next]).id,
        _gone(gone, q, 'A').id,
      );
    });

    test('strays are told by the admins of the lost change', () {
      final x = _rec(p, 'A', 'A* B+ C+ D E+ X');
      final y = _rec(p, 'B', 'A* B+ C+ D E+ Y');
      final won = _head(base, [p, x, y]).id == x.id ? x : y;
      final other = won == x ? y : x;
      List<(String, String)> told(String me) => [
        for (final s in strays(GroupHistory(_group, _mid(me), base, [p, x, y])))
          (s.member.displayName, s.lost.id),
      ];
      final name = won == x ? 'Y' : 'X';
      expect(told('A'), [(name, other.id)]);
      expect(told('E'), [(name, other.id)]);
      expect(told('D'), isEmpty);
    });

    test('every lost change is named, the latest first', () {
      final one = _rec(p, 'B', 'A* B+ C+ D E+ X');
      final two = _rec(one, 'B', 'A* B+ C+ E+ X');
      final won = _rec(p, 'A', 'A* B+ C+ D E+');
      final more = _rec(won, 'C', 'A* B+ C+ D E+', epoch: 9);
      final third = _rec(more, 'E', 'A* B+ C+ D E+');
      final h = _history(base, [p, one, two, won, more, third]);
      expect(h.head.id, third.id);
      // Nobody knows which of them X has in force.
      expect(strays(h).map((s) => s.lost.id), [two.id, one.id]);
    });
  });

  group('unacceptable roots', () {
    test('what is built on them can still be accepted', () {
      // D was made admin by a change that never arrived.
      final r = _rec(null, 'D', 'A* B+ D+', epoch: 9, parentId: 'ee' * 16);
      final child = _rec(r, 'A', 'A* B+');
      final next = _rec(child, 'B', 'A* B+ C');
      expect(_head(base, [p, r, child, next]).id, next.id);
      // A child signed by a non-admin of the head stays out.
      final own = _rec(r, 'D', 'A* D+');
      expect(_head(base, [p, r, own]).id, p.id);
      // And so does one which is not above the head.
      final old = _rec(null, 'D', 'A* D+', epoch: 1, parentId: 'ee' * 16);
      final from = _base('A* B+ C+ D E+', epoch: 2);
      expect(_head(from, [old, _rec(old, 'A', 'A*')]).id, from.id);
    });
  });

  test('ageing does not move the head under an unacceptable root', () {
    for (final [one, two] in [
      ['D', 'E'],
      ['E', 'D'],
    ]) {
      final r = _rec(null, one, 'A* $one+', epoch: 3, parentId: 'ee' * 16);
      final child = _rec(r, 'A', 'A* B+ D+ E+');
      // Its sibling lost against it, by the weight of what was built on it.
      final other = _rec(
        null,
        two,
        'A* $two+',
        epoch: 9,
        parentId: 'ee' * 16,
        at: 6 * _day,
      );
      final h = _history(base, [r, child, other]);
      expect(h.head.id, child.id);
      expect(h.prune(8 * _day), containsAll([r.id, other.id]));
      expect(h.head.id, child.id);
    }
  });

  test('a record far above the head is refused', () {
    const most = GroupHistory.maxAhead;
    final h = _history(base, [p]);
    final far = _rec(p, 'B', 'A* B+', epoch: p.epoch + most + 1);
    expect(h.add(far), isFalse);
    expect(h.highestEpoch, p.epoch);
    // One which is not valid counts for nothing.
    expect(h.add(_rec(p, 'D', 'D*', epoch: p.epoch + most)), isTrue);
    expect(h.highestEpoch, p.epoch);
    // One which does not take over does not push the own change out of reach.
    final first = _rec(p, 'A', 'A* B+', epoch: p.epoch + 1);
    final second = _rec(first, 'B', 'A* B+', epoch: p.epoch + 2);
    expect(h.add(first), isTrue);
    expect(h.add(second), isTrue);
    expect(h.add(_rec(p, 'B', 'A* B+ C', epoch: p.epoch + most)), isTrue);
    expect(h.head.id, second.id);
    expect(h.highestEpoch, second.epoch + GroupHistory.maxRaise);
    final own = _rec(second, 'A', 'A* B+', epoch: h.highestEpoch + 1);
    expect(h.add(own), isTrue);
    expect(h.head.id, own.id);
    // The limit moves with the head.
    final top = _rec(own, 'A', 'A* B+', epoch: own.epoch + most);
    expect(h.add(top), isTrue);
    expect(h.highestEpoch, top.epoch);
    final back = GroupHistory.fromJson(
      jsonDecode(jsonEncode(h.toJson())) as Map<String, dynamic>,
    );
    expect(back.head.id, top.id);
    expect(back.highestEpoch, top.epoch);
  });

  group('intents', () {
    final head = _rec(null, 'A', 'A* B+ C', epoch: 3);
    final a = _mid('A'), b = _mid('B'), c = _mid('C');
    ({List<GroupMemberInfo> members, String name})? apply(
      GroupIntent i, [
      String me = 'A',
    ]) => applyIntent(head, i, _mid(me));
    List<int>? roles(GroupIntent i) =>
        apply(i)?.members.map((m) => m.role).toList();

    test('add', () {
      final f = _list('F+').single;
      expect(roles(GroupIntent.add(f)), [0, 2, 1, 1]);
      expect(apply(GroupIntent.add(_list('C').single)), isNull);
      expect(apply(GroupIntent.add(f), 'C'), isNull);
      expect(apply(GroupIntent.add(f), 'Z'), isNull);
    });

    test('remove', () {
      expect(roles(GroupIntent.remove(c)), [0, 2]);
      expect(apply(GroupIntent.remove(_mid('Z'))), isNull);
    });

    test('setAdmin', () {
      expect(roles(GroupIntent.setAdmin(c, true)), [0, 2, 2]);
      expect(roles(GroupIntent.setAdmin(a, false)), [1, 2, 1]);
      expect(apply(GroupIntent.setAdmin(a, true)), isNull);
      expect(apply(GroupIntent.setAdmin(c, false)), isNull);
    });

    test('rename', () {
      expect(apply(const GroupIntent.rename('h'))?.name, 'h');
      expect(apply(const GroupIntent.rename('g')), isNull);
    });

    test('leave, never as the last admin', () {
      expect(roles(const GroupIntent.leave()), [2, 1]);
      expect(apply(const GroupIntent.leave(), 'C'), isNull);
      final one = _rec(null, 'A', 'A* C', epoch: 3);
      expect(applyIntent(one, const GroupIntent.leave(), a), isNull);
      expect(applyIntent(one, GroupIntent.remove(a), a), isNull);
      expect(applyIntent(one, GroupIntent.setAdmin(a, false), a), isNull);
    });

    test('settle repeats what lost, not what only aged', () {
      final start = _base('A* B+');
      final first = _rec(null, 'A', 'A* B+ C', epoch: 2);
      final second = _rec(first, 'A', 'A* B+', epoch: 3);
      final h = _history(start, [first, second]);
      final intents = GroupIntents()
        ..add(GroupIntent.add(_list('C').single))
        ..add(GroupIntent.remove(c))
        ..add(const GroupIntent.rename('h'));
      intents
        ..done(first.id)
        ..done(second.id)
        ..done('gone');
      expect(h.settle(intents, 8 * _day), containsAll([start.id, first.id]));
      expect(intents.queued.map((i) => i.toJson()['kind']), ['rename']);
      h.settle(intents, 9 * _day);
      expect(intents.queued, hasLength(1));
    });

    test('lost records give their intents back in order, also after a '
        'restart', () {
      var intents = GroupIntents()
        ..add(GroupIntent.remove(c))
        ..add(const GroupIntent.rename('h'))
        ..add(GroupIntent.setAdmin(b, false))
        ..add(const GroupIntent.leave())
        ..add(GroupIntent.add(_list('F').single));
      intents
        ..done('r1')
        ..done('r2')
        ..done('r3');
      intents = GroupIntents.fromJson(
        jsonDecode(jsonEncode(intents.toJson())) as Map<String, dynamic>,
      );
      final kept = GroupRecord(id: 'r2', epoch: 1, receivedAtMs: 0);
      expect(intents.requeueLost([kept]).map((i) => i.toJson()['kind']), [
        'remove',
        'admin',
      ]);
      expect(intents.queued.map((i) => i.toJson()['kind']), [
        'remove',
        'admin',
        'leave',
        'add',
      ]);
      intents.forget(['r2']);
      expect(intents.requeueLost(const []), isEmpty);
      intents.drop();
      expect(intents.queued, hasLength(3));
    });
  });

  test('the head is the same for every order of arrival', () {
    const names = ['A', 'B', 'C', 'D', 'E'];
    for (var seed = 0; seed < 400; seed++) {
      final random = Random(seed);
      T pick<T>(List<T> of) => of[random.nextInt(of.length)];
      final start = _base('A* B+ C D E');
      final made = [start];
      final records = <String, GroupRecord>{};
      for (var i = 0; i < 4 + random.nextInt(20); i++) {
        final parent = random.nextBool() ? made.last : pick(made);
        final admins = [
          for (final m in parent.members)
            if (m.isAdmin) m.displayName,
        ];
        // Now and then a signer who is no admin there.
        final signer = random.nextInt(10) == 0 || admins.isEmpty
            ? pick(names)
            : pick(admins);
        final other = [
          for (final n in names)
            if (random.nextBool()) n,
        ];
        final spec = [
          '$signer+',
          for (final n in other)
            if (n != signer) random.nextBool() ? '$n+' : n,
        ].join(' ');
        final record = _rec(
          parent,
          signer,
          spec,
          epoch: parent.epoch + 1 + random.nextInt(3),
          // Now and then a parent nobody has.
          parentId: parent == start
              ? (random.nextBool() ? 'ee' * 16 : 'base:1')
              : (random.nextInt(8) == 0 ? 'ee' * 16 : null),
          tag: '$i',
          at: i * _day ~/ 2,
        );
        made.add(record);
        final kind = random.nextInt(10);
        if (kind == 0) continue; // never arrives
        // A notice about this change, now and then from a non-admin.
        if (random.nextInt(6) == 0) {
          final from = random.nextInt(4) == 0 || record.adminIds.isEmpty
              ? _mid(pick(names))
              : pick(record.adminIds.toList());
          records['out:${record.id}:$from'] = GroupRecord.lost(
            changeId: record.id,
            signerIdHex: from,
            epoch: record.epoch,
            receivedAtMs: record.receivedAtMs,
          );
        }
        final held = kind == 1
            ? GroupRecord.removed(
                changeId: record.id,
                signerIdHex: record.signerIdHex!,
                parentId: record.parentId,
                epoch: record.epoch,
                receivedAtMs: record.receivedAtMs,
              )
            : record;
        records[held.id] = held;
      }
      final list = records.values.toList();
      final first = _history(start, list);
      final path = [for (final r in first.path) r.id];
      for (var i = 0; i < 4; i++) {
        final h = _history(start, list..shuffle(random));
        expect([for (final r in h.path) r.id], path, reason: 'seed $seed');
        expect(
          [for (final s in strays(h)) (s.member.memberIdHex, s.lost.id)],
          [for (final s in strays(first)) (s.member.memberIdHex, s.lost.id)],
          reason: 'seed $seed',
        );
      }
      final head = first.head.id;
      for (var day = 7; day < 24; day += 2) {
        first.prune(day * _day);
        expect(first.head.id, head, reason: 'seed $seed, day $day');
      }
    }
  });

  test('adding and ageing mixed leave every device with the same head', () {
    for (var seed = 0; seed < 300; seed++) {
      final random = Random(seed);
      final start = _base('A* B+ C+ D');
      final made = [p];
      for (var i = 0; i < 3 + random.nextInt(10); i++) {
        final parent = random.nextBool()
            ? made.last
            : made[random.nextInt(made.length)];
        final admins = [
          for (final m in parent.members)
            if (m.isAdmin) m.displayName,
        ];
        final signer = admins[random.nextInt(admins.length)];
        final spec = [
          '$signer+',
          for (final n in ['A', 'B', 'C', 'D', 'E'])
            if (n != signer && random.nextBool()) random.nextBool() ? '$n+' : n,
        ].join(' ');
        made.add(_rec(parent, signer, spec, tag: '$i'));
      }
      String? head;
      for (var device = 0; device < 4; device++) {
        final h = _history(start, []);
        // Everything arrives within seven days, long after the base.
        final times = [for (final _ in made) random.nextInt(7 * _day)]..sort();
        final order = [...made]..shuffle(random);
        for (var i = 0; i < order.length; i++) {
          final at = 30 * _day + times[i];
          h.add(GroupRecord.fromJson({...order[i].toJson(), 'at': at}));
          if (random.nextBool()) h.prune(at);
        }
        head ??= h.head.id;
        expect(h.head.id, head, reason: 'seed $seed, device $device');
        h.prune(60 * _day);
        expect(h.head.id, head, reason: 'seed $seed, aged');
      }
    }
  });
}
