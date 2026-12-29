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

    test('a removal notice takes the receiver out, a heavier branch back', () {
      final a = _rec(p, 'A', 'A* B+ C+ D');
      final notice = GroupRecord(
        id: a.id,
        parentId: p.id,
        signerIdHex: a.signerIdHex,
        epoch: a.epoch,
        receivedAtMs: 0,
        isNotice: true,
      );
      expect(_head(base, [p, notice]).isNotice, isTrue);
      // A later list of an admin from before the notice counts again.
      final back = _rec(null, 'B', 'A* B+ E+', epoch: 9, parentId: 'ee' * 16);
      expect(_head(base, [p, notice, back]).id, back.id);
      // The full snapshot of the same id replaces the notice, not the reverse.
      final h = _history(base, [p, notice]);
      expect(h.add(a), isTrue);
      expect(h.add(notice), isFalse);
      expect(h.head.members, a.members);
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
      final removed = h.prune(8 * _day);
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

    test('at most 32 waiting records, the oldest received go first', () {
      final h = _history(base, []);
      for (var i = 0; i < 40; i++) {
        h.add(_rec(null, 'D', 'D*', epoch: 2, tag: '$i', at: i + 1));
      }
      expect(h.waiting.length, GroupHistory.maxWaiting);
      expect(h.waiting.every((r) => r.receivedAtMs > 8), isTrue);
      // The dropped ids reach the key store also after a restart.
      final back = GroupHistory.fromJson(
        jsonDecode(jsonEncode(h.toJson())) as Map<String, dynamic>,
      );
      expect(back.prune(0).length, 8);
    });

    test('known ids are refused, the JSON round trip keeps everything', () {
      final a = _rec(p, 'A', 'A* B+ C+ D', at: 5);
      final b = _rec(p, 'B', 'A* B+ C+ E+', at: 6);
      final h = _history(base, [p, a, b]);
      expect(h.add(a), isFalse);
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

  group('catching up', () {
    final a = _rec(p, 'A', 'A* B+ C+ D E+');
    final b = _rec(p, 'B', 'A* B+ C+ D E+');

    test('twins do not set each other off', () {
      final h = _history(base, [p, a, b]);
      expect(h.losing, hasLength(1));
      expect(needsCatchUp(h), isFalse);
    });

    test('a lost change not below the head asks for one more', () {
      final add = _rec(p, 'A', 'A* B+ C+ D E+ F');
      final other = _rec(p, 'B', 'A* B+ C+ E+');
      final h = _history(base, [p, add, other]);
      expect(needsCatchUp(h), isTrue);
      // The next change goes above it.
      h.add(_rec(h.head, 'C', 'A* B+ C+ E+', epoch: h.highestEpoch + 1));
      expect(needsCatchUp(h), isFalse);
    });

    test('a record of a mere member does not count', () {
      final forged = _rec(p, 'D', 'A* D+', epoch: 50);
      final rootless = _rec(null, 'D', 'A* D+', epoch: 50, parentId: 'ee' * 16);
      expect(needsCatchUp(_history(base, [p, forged, rootless])), isFalse);
    });

    test('the admins take turns', () {
      final h = _history(base, [p]);
      final turns = [for (final n in 'ABCE'.split('')) catchUpTurn(h, _mid(n))];
      expect(turns.toSet(), {0, 1, 2, 3});
      expect(catchUpTurn(h, _mid('D')), -1);
    });

    test('strays are those listed only in a lost change', () {
      final x = _rec(p, 'A', 'A* B+ C+ D E+ X');
      final y = _rec(p, 'B', 'A* B+ C+ D E+ Y');
      final h = _history(base, [p, x, y]);
      final expected = h.head.id == x.id ? 'Y' : 'X';
      expect(strays(h).map((m) => m.displayName), [expected]);
    });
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
          parentId: parent == start
              ? (random.nextBool() ? 'ee' * 16 : 'base:1')
              : null,
          tag: '$i',
          at: i * _day ~/ 2,
        );
        made.add(record);
        final kind = random.nextInt(10);
        if (kind == 0) continue; // never arrives
        records[record.id] = kind == 1
            ? GroupRecord(
                id: record.id,
                parentId: record.parentId,
                signerIdHex: record.signerIdHex,
                epoch: record.epoch,
                receivedAtMs: record.receivedAtMs,
                isNotice: true,
              )
            : record;
      }
      final list = records.values.toList();
      final first = _history(start, list);
      final path = [for (final r in first.path) r.id];
      for (var i = 0; i < 4; i++) {
        final h = _history(start, list..shuffle(random));
        expect([for (final r in h.path) r.id], path, reason: 'seed $seed');
        expect(needsCatchUp(h), needsCatchUp(first), reason: 'seed $seed');
      }
      final head = first.head.id;
      for (var day = 7; day < 24; day += 2) {
        first.prune(day * _day);
        expect(first.head.id, head, reason: 'seed $seed, day $day');
      }
    }
  });
}
