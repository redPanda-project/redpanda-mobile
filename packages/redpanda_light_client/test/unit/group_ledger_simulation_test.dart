/// Random histories of one group: changes by several admins, deliveries in
/// any order and twice, messages in between, restarts and time offline.
library;

import 'dart:io';
import 'dart:math';

import 'package:test/test.dart';

import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/group_intents.dart';
import 'package:redpanda_light_client/src/crypto/group_ledger.dart';

import '../crypto_core/support/test_random_sources.dart';
import 'support/group_rogue.dart';
import 'support/group_sim.dart';

const _committedSeeds = [1, 2, 3, 28, 137, 223];

/// A device which an admin brought in and then left by changes that lost: it
/// is on them, listed again since by that admin, and follows only who is an
/// admin in the list it has. Returns it with one of those who stayed.
(Device, Device)? _stranded(Sim sim) {
  final inside = [
    for (final d in sim.inside)
      if (!sim.fooled(d)) d,
  ];
  if (inside.isEmpty) return null;
  final newest = inside.reduce(
    (a, b) => a.group.epoch >= b.group.epoch ? a : b,
  );
  final winning = {for (final r in newest.group.history.path) r.id};
  for (final d in sim.devices) {
    if (d.ledger == null || d == newest) continue;
    if (!newest.group.members.any((m) => m.memberIdHex == d.id)) continue;
    final path = d.group.history.path;
    final head = path.lastWhere((r) => !r.isNotice);
    if (winning.contains(head.id)) continue;
    final leftOnIt = path.any(
      (r) =>
          !winning.contains(r.id) &&
          r.signerIdHex != null &&
          !r.isNotice &&
          !r.lists(r.signerIdHex!),
    );
    if (!leftOnIt) continue;
    for (final w in inside) {
      if (w != d &&
          winning.contains(w.group.headId) &&
          w.group.isAdmin &&
          head.adminIds.contains(w.id)) {
        return (d, w);
      }
    }
  }
  return null;
}

var _extraSeeds = 0, _cheatedSeeds = 0, _unawareSeeds = 0;

Future<List<String>> _run(int seed) async {
  // Keys and nonces too, or a seed could not be run again.
  overrideCryptoForTesting(
    CryptoRoot.standard(random: SeededRandomSource(seed)),
  );
  addTearDown(resetCryptoForTesting);
  final random = Random(seed);
  bool chance(double p) => random.nextDouble() < p;
  T pick<T>(List<T> from) => from[random.nextInt(from.length)];
  final sim = Sim();
  final size = 3 + random.nextInt(3);
  await sim.existingGroup(['A', 'B', 'C', 'D', 'E'].sublist(0, size));
  final newcomers = [
    for (final name in ['X', 'Y', 'Z']) await Device.create(name),
  ];
  sim.devices.addAll(newcomers);
  // A plain member with a changed app, later perhaps a former one.
  await sim.addPlainMember('M');
  final rogue = await Rogue.create(sim, sim.device(sim.plainMember!), random);
  var requested = 0;

  String n(String id) =>
      sim.devices.where((d) => d.id == id).firstOrNull?.name ?? 'S';
  String lines(Device d) => [
    for (final r in d.group.history.records)
      '${r.id.substring(0, 6)}<${r.parentId?.substring(0, 6)} e${r.epoch} '
          '${r.signerIdHex == null ? "" : n(r.signerIdHex!)}'
          '${r.isNotice ? " notice" : ""}[${[for (final m in r.members) '${n(m.memberIdHex)}${m.role}'].join()}]',
  ].join('\n    ');
  void trace(String Function() text) {
    if (Platform.environment['GROUP_TRACE'] != null) {
      // ignore: avoid_print
      print('T ${text()}');
    }
  }

  GroupIntent? intentOf(Device admin) {
    final others = [
      for (final m in admin.group.members)
        if (m.memberIdHex != admin.id) m,
    ];
    // Never an admin, or it would not have to cheat.
    final trusted = [
      for (final m in others)
        if (m.memberIdHex != rogue.self.id) m,
    ];
    switch (random.nextInt(10)) {
      case 0 || 1:
        // Only who never joined: to come back, one joins as a new member.
        final free = [
          for (final d in newcomers)
            if (d.ledger == null) d,
        ];
        if (free.isEmpty) return null;
        final d = pick(free);
        sim.invite(d, admin);
        return GroupIntent.add(d.info(1));
      case 2 || 3:
        if (others.isEmpty) return null;
        return GroupIntent.remove(pick(others).memberIdHex);
      case 4 || 5 || 6:
        if (trusted.isEmpty) return null;
        return GroupIntent.setAdmin(pick(trusted).memberIdHex, true);
      case 7:
        if (trusted.isEmpty) return null;
        return GroupIntent.setAdmin(pick(trusted).memberIdHex, false);
      case 8:
        return GroupIntent.rename('name${random.nextInt(5)}');
      default:
        return const GroupIntent.leave();
    }
  }

  final steps = 60 + random.nextInt(120);
  for (var step = 0; step < steps; step++) {
    sim.now += random.nextInt(chance(0.02) ? 7200000 : 60000);
    final live = [
      for (final d in sim.devices)
        if (d.ledger != null) d,
    ];
    if (chance(0.06)) await rogue.act();
    if (chance(0.3)) await cheatingLeaver(sim, random);
    final d = pick(live);
    final roll = random.nextInt(100);
    if (roll < 14) {
      final admins = [
        for (final a in live)
          if (a.group.isAdmin) a,
      ];
      if (admins.isEmpty) continue;
      final a = pick(admins);
      final intent = intentOf(a);
      if (intent == null) continue;
      sim.request(a, intent);
      trace(
        () =>
            '$step ${a.name} wants ${intent.toJson()['kind']} '
            '${intent is RemoveMemberIntent
                ? n(intent.memberIdHex)
                : intent is SetAdminIntent
                ? '${n(intent.memberIdHex)} ${intent.admin}'
                : intent is AddMemberIntent
                ? intent.member.displayName
                : ''} head ${a.group.headId.substring(0, 6)}',
      );
      requested++;
      // Usually it has fetched just before; sometimes the two overlap.
      if (a.online && chance(0.7)) await sim.fetch(a);
      if (a.online) await sim.work(a);
      if (chance(0.85)) sim.store(a);
    } else if (roll < 50) {
      if (!d.online || d.mailbox.isEmpty) continue;
      await sim.deliver(d, random.nextInt(d.mailbox.length), keep: chance(0.1));
      if (chance(0.85)) sim.store(d);
    } else if (roll < 72) {
      if (!d.online) continue;
      await sim.work(d);
      if (chance(0.9)) sim.store(d);
      sim.flush(d, confirm: () => chance(0.85));
      if (chance(0.85)) sim.store(d);
    } else if (roll < 86) {
      if (d.online) {
        final number = await sim.send(d);
        if (number != null) {
          trace(
            () =>
                '$step message $number by ${d.name} under '
                '${d.group.session.recordId!.substring(0, 6)}',
          );
        }
      }
    } else if (roll < 91) {
      trace(() => '$step restart ${d.name}');
      sim.restart(d);
    } else {
      d.online = !d.online;
    }
  }

  final problems = sim.problems;
  if (!await sim.drain()) return [...problems, 'does not come to rest'];
  if (sim.made > requested * (requested + 1) / 2) {
    problems.add('${sim.made} changes for $requested intents');
  }

  List<Device> members() => [
    for (final d in sim.inside)
      if (!sim.fooled(d)) d,
  ];

  // Differ and are let off, see [Sim.unaware].
  final unaware = <String>{};

  void check(String when) {
    final inside = members();
    if (inside.isEmpty) {
      problems.add('$when: nobody is left');
      return;
    }
    // Who is in the group: listed by the one with the newest state.
    final newest = inside.reduce(
      (a, b) => a.group.epoch >= b.group.epoch ? a : b,
    );
    final listed = {for (final m in newest.group.members) m.memberIdHex};
    for (final d in sim.devices) {
      if (d.ledger == null) continue;
      if (listed.contains(d.id)) {
        if (sim.view(d) == sim.view(newest) && !d.group.isOut) continue;
        if (sim.unaware(d)) {
          unaware.add(d.name);
        } else {
          problems.add(
            '$when: ${d.name} has ${sim.view(d)}, ${newest.name} has '
            '${sim.view(newest)}',
          );
        }
      } else if (!d.group.isOut && d.group.session.hasEpoch && !sim.fooled(d)) {
        // Who is out hears of no later change, and so may believe a list which
        // a former admin sends. Nobody in the group is touched by that.
        problems.add(
          '$when: ${d.name} is out and does not know it: ${sim.view(d)} '
          'against ${sim.view(newest)}',
        );
      }
    }
  }

  if (_stranded(sim) case (final device, final helper)?) {
    sim.extraChanges++;
    trace(() => '${device.name} is stranded, ${helper.name} changes once more');
    await sim.change(helper, const GroupIntent.rename('once more'));
    if (!await sim.drain()) return [...problems, 'does not come to rest'];
  }
  check('at the end');
  problems.addAll(sim.unfinished);
  for (final d in sim.devices) {
    if (d.ledger != null) {
      trace(
        () =>
            '${d.name} head ${d.group.headId.substring(0, 6)} out=${d.group.isOut} '
            'buffered ${d.buffer.length}\n    ${lines(d)}',
      );
    }
  }
  if (sim.extraChanges > 0) _extraSeeds++;
  if (sim.cheats > 0) _cheatedSeeds++;
  if (problems.isNotEmpty) return problems;
  final inside = members();
  final ids = {for (final d in inside) d.id};
  // A message under a losing change which reached a device more than an hour
  // after the winning one, from who is not in its list, stays unread there.
  bool heldBack(Device d, int i) =>
      d.buffer.any((m) => m.message == i) &&
      sim.late(d, sim.under[i], GroupLedger.lateAfterMs) &&
      !d.group.members.any((m) => m.memberIdHex == sim.senders[i]);
  for (var i = 0; i < sim.sent.length; i++) {
    // Written under a list which only the fooled take for one.
    if (sim.declared.containsKey(sim.under[i])) continue;
    for (final d in inside) {
      final sender = sim.senders[i];
      if (d.id != sender &&
          sim.sent[i].contains(d.id) &&
          !d.read.contains(i) &&
          !heldBack(d, i)) {
        problems.add(
          '${d.name} never read message $i of ${sim.device(sender).name} '
          '(${sim.dropped['${d.name} $i']})',
        );
      }
    }
  }
  final fresh = <int>[];
  for (final d in inside) {
    final number = await sim.send(d);
    if (number == null) {
      problems.add('${d.name} cannot send');
    } else {
      fresh.add(number);
    }
  }
  await sim.drain();
  for (final d in inside) {
    for (final i in fresh) {
      if (sim.senders[i] != d.id && ids.contains(d.id) && !d.read.contains(i)) {
        problems.add(
          '${d.name} cannot read a new message of '
          '${sim.device(sim.senders[i]).name}',
        );
      }
    }
  }
  sim.now += 8 * 24 * 60 * 60 * 1000;
  for (final d in sim.devices) {
    await d.ledger?.settle(nowMs: sim.now);
  }
  await sim.drain();
  check('eight days later');
  if (unaware.isNotEmpty) {
    _unawareSeeds++;
    // ignore: avoid_print
    print('seed $seed: $unaware differs, never heard of the leave');
  }
  if (Platform.environment['GROUP_SEED'] != null) {
    // ignore: avoid_print
    print(
      'seed $seed: $requested intents, ${sim.made} changes, '
      '${sim.sent.length} messages, ${inside.length} inside, '
      '${sim.cheats} leaves declared lost, '
      '${sim.view(inside.first)}',
    );
  }
  return problems;
}

void main() {
  final wanted = int.tryParse(Platform.environment['GROUP_SEEDS'] ?? '');
  final first = int.tryParse(Platform.environment['GROUP_SEED'] ?? '') ?? 1;

  test('random histories end the same on all devices', () async {
    final failed = <int, List<String>>{};
    final seeds = wanted == null && Platform.environment['GROUP_SEED'] == null
        ? _committedSeeds
        : [for (var i = 0; i < (wanted ?? 1); i++) first + i];
    for (final seed in seeds) {
      try {
        final problems = await _run(seed);
        if (problems.isNotEmpty) failed[seed] = problems;
      } catch (e, trace) {
        failed[seed] = ['$e', '$trace'.split('\n').take(6).join('\n')];
      }
      if (failed[seed] case final problems?) {
        // ignore: avoid_print
        print('seed $seed: ${problems.take(4).join('; ')}');
      }
    }
    // ignore: avoid_print
    print(
      '${seeds.length} seeds from ${seeds.first}: ${failed.length} failed, '
      '$_cheatedSeeds with a former admin cheating, '
      '$_extraSeeds needed one more change, '
      '$_unawareSeeds with a device differing as it never heard of a leave',
    );
    expect(failed.keys, isEmpty, reason: 'run one with GROUP_SEED=n');
  }, timeout: const Timeout(Duration(minutes: 30)));
}
