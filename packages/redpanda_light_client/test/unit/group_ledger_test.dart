/// Single stories of several admins, played with real ledgers.
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/group_control.dart';
import 'package:redpanda_light_client/src/crypto/group_crypto.dart';
import 'package:redpanda_light_client/src/crypto/group_intents.dart';
import 'package:redpanda_light_client/src/crypto/group_ledger.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';

import 'support/group_sim.dart';

/// A, B, C and D, with B as second admin, everything delivered.
Future<(Sim, Device, Device, Device, Device)> _twoAdmins() async {
  final sim = Sim();
  await sim.existingGroup(['A', 'B', 'C', 'D']);
  final [a, b, c, d] = sim.devices;
  await sim.change(a, GroupIntent.setAdmin(b.id, true));
  await sim.drain();
  return (sim, a, b, c, d);
}

/// Everybody listed by [reference] shows the same and can read it.
Future<void> _agree(Sim sim, List<Device> inside, List<Device> out) async {
  expect(await sim.drain(), isTrue);
  for (final d in inside) {
    expect(sim.view(d), sim.view(inside.first), reason: d.name);
    expect(d.group.isOut, isFalse, reason: d.name);
  }
  for (final d in out) {
    expect(d.group.isOut, isTrue, reason: d.name);
  }
  final number = (await sim.send(inside.last))!;
  await sim.drain();
  for (final d in inside.take(inside.length - 1)) {
    expect(d.read, contains(number), reason: d.name);
  }
}

void main() {
  test('one admin adds while another removes: both happen', () async {
    final (sim, a, b, c, d) = await _twoAdmins();
    final x = await Device.create('X');
    sim.devices.add(x);
    sim.invite(x, a);
    // Neither has seen the other's change.
    a.group.request(GroupIntent.add(x.info(1)));
    b.group.request(GroupIntent.remove(d.id));
    await sim.work(a);
    await sim.work(b);
    sim.store(a);
    sim.store(b);
    final between = [await sim.send(a), await sim.send(b)];
    await _agree(sim, [a, b, c, x], [d]);
    expect(c.read, containsAll(between));
  });

  test('two admins remove each other one after the other', () async {
    final (sim, a, b, c, d) = await _twoAdmins();
    await sim.change(a, GroupIntent.remove(b.id));
    sim.flush(a);
    await sim.change(b, GroupIntent.remove(a.id));
    await _agree(sim, [a, c, d], [b]);
  });

  test('two admins remove each other at the same time', () async {
    final (sim, a, b, c, d) = await _twoAdmins();
    a.group.request(GroupIntent.remove(b.id));
    b.group.request(GroupIntent.remove(a.id));
    await sim.work(a);
    await sim.work(b);
    sim.store(a);
    sim.store(b);
    expect(await sim.drain(), isTrue);
    final won = a.group.isOut ? b : a;
    await _agree(sim, [won, c, d], [won == a ? b : a]);
  });

  test('the last admin stays; after handing over, one can go', () async {
    final sim = Sim();
    await sim.existingGroup(['A', 'B', 'C']);
    final [a, b, c] = sim.devices;
    a.group.request(const GroupIntent.leave());
    final refused = await a.group.workIntents(
      budgets: () => simBudgets,
      nowMs: sim.now,
    );
    expect(refused.single.$2, GroupIntentOutcome.lastAdmin);
    expect(a.group.epoch, 1);
    await sim.change(a, GroupIntent.setAdmin(b.id, true));
    await sim.change(a, const GroupIntent.leave());
    await _agree(sim, [b, c], [a]);
    expect(b.group.changes().last.left, isTrue);
  });

  test('stopped between storing and sending, the boxes still go', () async {
    final (sim, a, b, c, d) = await _twoAdmins();
    a.group.request(GroupIntent.remove(d.id));
    await sim.work(a);
    expect(
      a.group.sendable(storedEpoch: a.storedEpoch),
      isEmpty,
      reason: 'nothing goes out before it is stored',
    );
    sim.store(a);
    sim.restart(a);
    expect(a.group.sendable(storedEpoch: a.storedEpoch), hasLength(3));
    await _agree(sim, [a, b, c], [d]);
  });

  test('stopped before storing, nothing has happened', () async {
    final (sim, a, b, _, d) = await _twoAdmins();
    final before = sim.view(a);
    a.group.request(GroupIntent.remove(d.id));
    await sim.work(a);
    sim.restart(a);
    expect(sim.view(a), before);
    expect(a.group.intents.queued, isEmpty);
    expect(sim.view(b), before);
  });

  test('what the app of today has stored is opened and used', () async {
    final sim = Sim();
    await sim.existingGroup(['A', 'B', 'C']);
    final [a, b, c] = sim.devices;
    final state =
        jsonDecode(a.registration!.cryptoStateJson!) as Map<String, dynamic>;
    expect(state.containsKey('ledger'), isFalse);
    expect(a.group.headId, 'base:1');
    expect(a.group.isAdmin, isTrue);
    expect(b.group.isAdmin, isFalse);
    final first = (await sim.send(b))!;
    await sim.fetch(a);
    expect(a.read, contains(first));
    // A broken ledger part costs neither the keys nor the list.
    final stored = jsonDecode(a.stored!) as Map<String, dynamic>;
    stored['ledger'] = {'history': 7};
    a.stored = jsonEncode(stored);
    sim.restart(a);
    expect(a.group.epoch, 1);
    expect(a.group.members, hasLength(3));
    final second = (await sim.send(c))!;
    await sim.fetch(a);
    expect(a.read, contains(second));
  });

  test('a single admin sends what the app of today accepts', () async {
    final sim = Sim();
    await sim.existingGroup(['A', 'B', 'C', 'D']);
    final [a, b, c, d] = sim.devices;
    await a.group.change(
      [a.info(0), b.info(1), c.info(1)],
      'group',
      budgets: () => simBudgets,
      nowMs: sim.now,
    );
    sim.store(a);
    final boxes = a.group.sendable(storedEpoch: a.storedEpoch);
    expect(boxes.map((x) => x.memberIdHex), {b.id, c.id, d.id});
    for (final box in boxes) {
      final device = sim.device(box.memberIdHex);
      final signed = await GroupCryptoSession.unseal(
        box.box,
        myX25519Priv: device.x25519Priv,
        groupId: simGroupId,
      );
      final length = signed.length - 4 - crypto.signatures.signatureLength;
      final control = GroupControl.decode(signed.sublist(4, 4 + length));
      if (device == d) {
        expect(control.removalNotice, isNotNull);
        continue;
      }
      final rotation = control.keyRotation!;
      expect(rotation.parentId, isNull);
      expect(rotation.signerIdHex, isNull);
      expect(rotation.keyEpoch, 2);
      final admin = rotation.members.firstWhere(
        (m) => m.role == GroupMemberInfo.roleAdmin,
      );
      expect(admin.memberIdHex, a.id);
    }
    await _agree(sim, [a, b, c], [d]);
  });

  test('a change is passed on: it arrives without its author', () async {
    final (sim, a, b, c, d) = await _twoAdmins();
    await sim.change(a, GroupIntent.rename('new'));
    final boxes = a.group.sendable(storedEpoch: a.storedEpoch);
    final toB = boxes.singleWhere((x) => x.memberIdHex == b.id);
    await b.group.receive(toB.box, nowMs: sim.now);
    sim.store(b);
    sim.flush(b);
    await sim.fetch(c);
    await sim.fetch(d);
    expect(c.group.label, 'new');
    expect(d.group.label, 'new');
    expect(c.group.changes().last.renamedTo, 'new');
  });

  test('a message under the lost one of two changes stays readable', () async {
    final (sim, a, b, c, _) = await _twoAdmins();
    a.group.request(GroupIntent.rename('of A'));
    b.group.request(GroupIntent.rename('of B'));
    await sim.work(a);
    await sim.work(b);
    sim.store(a);
    sim.store(b);
    final numbers = [await sim.send(a), await sim.send(b)];
    expect(await sim.drain(), isTrue);
    expect(c.read, containsAll(numbers));
    expect(c.group.lostIds(), isNotEmpty);
  });

  test(
    'the newcomer of the lost change reads what was sent under it',
    () async {
      final sim = Sim();
      await sim.existingGroup(['A', 'B']);
      final [a, b] = sim.devices;
      await sim.change(a, GroupIntent.setAdmin(b.id, true));
      await sim.drain();
      final newcomers = {
        a: await Device.create('X'),
        b: await Device.create('Y'),
      };
      for (final MapEntry(key: by, value: newcomer) in newcomers.entries) {
        sim.devices.add(newcomer);
        sim.invite(newcomer, by);
        by.group.request(GroupIntent.add(newcomer.info(1)));
        await sim.work(by);
        sim.store(by);
      }
      GroupBox boxFor(Device from, Device to) => from.group
          .sendable(storedEpoch: from.storedEpoch)
          .singleWhere((m) => m.memberIdHex == to.id);
      // Tried out and forgotten again, to see whose change holds.
      final head = b.group.headId;
      await b.group.receive(boxFor(a, b).box, nowMs: sim.now);
      final (winner, loser) = b.group.headId == head ? (b, a) : (a, b);
      sim.restart(b);
      final number = (await sim.send(loser))!;
      // The winner never hears of the lost change, so nobody passes it on.
      final lost = boxFor(loser, winner);
      await loser.group.receive(boxFor(winner, loser).box, nowMs: sim.now);
      expect([
        for (final b in loser.group.sendable(storedEpoch: 0)) b.recordId,
      ], contains(lost.recordId));
      loser.group.confirmed(lost.recordId, winner.id);
      sim.store(loser);
      expect(await sim.drain(), isTrue);
      expect(newcomers[loser]!.read, contains(number));
    },
  );

  test('the newcomer of a lost change learns that it is out', () async {
    final (sim, a, b, c, d) = await _twoAdmins();
    final x = await Device.create('X');
    final y = await Device.create('Y');
    sim.devices.addAll([x, y]);
    sim.invite(x, a);
    sim.invite(y, b);
    // Each takes the other one's admin and brings somebody: nothing is
    // repeated, one of the two lists holds.
    for (final (by, other, newcomer) in [(a, b, x), (b, a, y)]) {
      await by.group.change(
        [
          for (final m in by.group.members)
            m.memberIdHex == other.id ? other.info(1) : m,
          newcomer.info(1),
        ],
        'group',
        budgets: () => simBudgets,
        nowMs: sim.now,
      );
      sim.store(by);
      // Out before either hears of the other, so both newcomers get theirs.
      sim.flush(by);
    }
    expect(await sim.drain(), isTrue);
    final (winner, loser, in_, out) = a.group.isAdmin
        ? (a, b, x, y)
        : (b, a, y, x);
    await _agree(sim, [winner, loser, c, d, in_], [out]);
  });

  test('a change goes above every epoch seen, also of a lost one', () async {
    final (sim, a, b, c, _) = await _twoAdmins();
    Future<void> rename(Device by, String name) async {
      await by.group.change(
        by.group.members,
        name,
        budgets: () => simBudgets,
        nowMs: sim.now,
      );
      sim.store(by);
    }

    Future<void> hand(Device from, Device to) async {
      for (final m in from.group.sendable(storedEpoch: from.storedEpoch)) {
        if (m.memberIdHex == to.id) {
          await to.group.receive(m.box, nowMs: sim.now);
        }
      }
    }

    await rename(a, 'of A');
    await rename(b, 'of B');
    // C sees which of the two holds; the other one goes on unaware.
    await hand(a, c);
    await hand(b, c);
    final (winner, loser) = c.group.label == 'of A' ? (a, b) : (b, a);
    await rename(loser, 'again');
    final seen = loser.group.epoch;
    await hand(loser, winner);
    await rename(winner, 'next');
    expect(winner.group.epoch, seen + 1);
  });

  test('a notice which overtakes its signer is kept', () async {
    final sim = Sim();
    await sim.existingGroup(['A', 'B', 'C']);
    final [a, b, _] = sim.devices;
    final x = await Device.create('X');
    sim.devices.add(x);
    sim.invite(x, a);
    await sim.change(a, GroupIntent.add(x.info(1)));
    await sim.change(a, GroupIntent.setAdmin(x.id, true));
    sim.flush(a);
    await sim.change(x, GroupIntent.remove(b.id));
    sim.flush(x);
    // The notice first, while B has never heard of X.
    await sim.deliver(b, b.mailbox.length - 1);
    expect(b.group.isOut, isFalse);
    sim.store(b);
    sim.restart(b);
    await sim.fetch(b);
    expect(b.group.isOut, isTrue);
  });
}
