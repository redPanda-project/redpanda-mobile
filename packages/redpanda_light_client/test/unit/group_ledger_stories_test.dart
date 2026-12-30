/// Histories which once ended differently on two devices, and what follows a
/// list which hangs on nothing known.
library;

import 'dart:typed_data';

import 'package:hex/hex.dart';
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/group_control.dart';
import 'package:redpanda_light_client/src/crypto/group_crypto.dart';
import 'package:redpanda_light_client/src/crypto/group_history.dart';
import 'package:redpanda_light_client/src/crypto/group_intents.dart';
import 'package:redpanda_light_client/src/crypto/group_ledger.dart';
import 'package:redpanda_light_client/src/crypto/group_wire.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';

import '../crypto_core/support/test_random_sources.dart';
import 'support/group_sim.dart';

/// C brings in Z, makes it an admin and leaves, while A renames the group. If
/// A's change wins, C does all three again, and Z has the lost leave, after
/// which C is nobody to follow. A hears of C's first attempt before C's second
/// one, or only afterwards. False if A's change did not win.
Future<bool> _redoneAfterALostLeave(int seed, {required bool late}) async {
  overrideCryptoForTesting(
    CryptoRoot.standard(random: SeededRandomSource(seed)),
  );
  addTearDown(resetCryptoForTesting);
  final sim = Sim();
  await sim.existingGroup(['A', 'C']);
  final a = sim.devices[0], c = sim.devices[1];
  await sim.change(a, GroupIntent.setAdmin(c.id, true));
  sim.flush(a);
  await sim.fetch(c);
  sim.store(c);
  final z = await Device.create('Z');
  sim.devices.add(z);
  sim.invite(z, c);
  for (final intent in [
    GroupIntent.add(z.info(1)),
    GroupIntent.setAdmin(z.id, true),
    const GroupIntent.leave(),
  ]) {
    sim.request(c, intent);
    await sim.work(c);
    sim.store(c);
    sim.flush(c);
  }
  await sim.fetch(z);
  sim.store(z);
  final first = List.of(a.mailbox);
  a.mailbox.clear();
  await sim.change(a, const GroupIntent.rename('by A'));
  sim.flush(a);
  if (!late) {
    a.mailbox.addAll(first);
    await sim.fetch(a);
    sim.store(a);
    sim.flush(a);
  }
  await sim.fetch(c);
  if (c.group.intents.queued.isEmpty) return false;
  await sim.work(c);
  sim.store(c);
  sim.flush(c);
  if (late) {
    await sim.fetch(a);
    a.mailbox.addAll(first);
  }
  expect(await sim.drain(), isTrue);

  expect(sim.view(z), sim.view(a), reason: 'seed $seed, late $late');
  expect(z.group.isOut, isFalse, reason: 'seed $seed, late $late');
  expect(z.group.isAdmin, isTrue);
  expect(c.group.isOut, isTrue);
  expect(sim.problems, isEmpty);
  expect(sim.unfinished, isEmpty);
  return true;
}

/// The first admin adds somebody while being removed by the other one, who
/// never hears of it.
Future<bool> _addedByTheRemoved(int seed) async {
  overrideCryptoForTesting(
    CryptoRoot.standard(random: SeededRandomSource(seed)),
  );
  addTearDown(resetCryptoForTesting);
  final sim = Sim();
  await sim.existingGroup(['A', 'C']);
  final a = sim.devices[0], c = sim.devices[1];
  await sim.change(a, GroupIntent.setAdmin(c.id, true));
  sim.flush(a);
  await sim.fetch(c);
  sim.store(c);
  await sim.change(c, GroupIntent.remove(a.id));
  final removal = List.of(c.group.sendable(storedEpoch: c.storedEpoch));
  final y = await Device.create('Y');
  sim.devices.add(y);
  sim.invite(y, a);
  // A has not fetched the removal yet.
  await sim.change(a, GroupIntent.add(y.info(1)));
  sim.flush(a);
  await sim.fetch(y);
  sim.store(y);
  // What A sent and Y passed on never reaches C.
  sim.flush(y);
  c.mailbox.clear();
  sim.flush(c);
  expect(removal, isNotEmpty);
  expect(await sim.drain(), isTrue);

  // Otherwise the addition holds here, and only its lost box keeps C from it.
  if (!a.group.isOut) return false;
  expect(y.group.isOut, isTrue, reason: 'seed $seed: ${sim.view(y)}');
  return true;
}

Future<Uint8List> _box(Device by, Device to, GroupControl control) async {
  final signed = await signGroupControl(
    control.encode(),
    signSeed: by.seed,
    groupId: simGroupId,
  );
  return (await sealGroupControl(
    signed,
    [to.info(1)],
    me: by.id,
    groupId: simGroupId,
  ))[to.id]!;
}

GroupControl _list(
  List<GroupMemberInfo> members,
  int epoch, {
  Uint8List? secret,
  String? parent,
}) => GroupControl.rotation(
  KeyRotation(
    groupSecret: secret ?? crypto.random.bytes(32),
    keyEpoch: epoch,
    members: members,
    groupName: 'x',
    parentId: parent,
  ),
);

/// A, B, C and D, all admins.
Future<Sim> _fourAdmins() async {
  final sim = Sim();
  await sim.existingGroup(['A', 'B', 'C', 'D']);
  final a = sim.devices.first;
  for (final d in sim.devices.skip(1)) {
    await sim.change(a, GroupIntent.setAdmin(d.id, true));
  }
  expect(await sim.drain(), isTrue);
  return sim;
}

/// [leaver], who was an admin, says that [leave] lost and sends [told] a list
/// of its own with [listed] in it.
Future<void> _declareLost(
  Sim sim,
  Device leaver,
  GroupRecord leave,
  List<Device> listed,
  List<Device> told, {
  String? parent,
  bool notice = true,
}) async {
  final list = _list(
    [leaver.info(0), for (final d in listed) d.info(1)],
    leave.epoch + 1,
    parent: parent ?? HEX.encode(crypto.random.bytes(16)),
  );
  for (final d in told) {
    for (final control in [
      if (notice)
        GroupControl.notice(
          RemovalNotice(keyEpoch: leave.epoch, changeId: leave.id),
        ),
      list,
    ]) {
      d.mailbox.add((
        control: true,
        bytes: await _box(leaver, d, control),
        message: -1,
      ));
    }
  }
}

Map<String, String> _views(Sim sim, List<Device> of) => {
  for (final d in of) d.name: '${sim.view(d)} out=${d.group.isOut}',
};

/// A leaves, [acted] of B and C rename the group, and B adds X. Then A declares
/// its leave lost. Returns the views of B, C, D and X before and after.
Future<(Map<String, String>, Map<String, String>)> _afterDeclaredLost(
  int seed, {
  required int acted,
  required bool onlyOneTold,
  bool besideTheLeave = false,
  bool notice = true,
}) async {
  overrideCryptoForTesting(
    CryptoRoot.standard(random: SeededRandomSource(seed)),
  );
  addTearDown(resetCryptoForTesting);
  final sim = await _fourAdmins();
  final [a, b, c, d] = sim.devices;
  await sim.change(a, const GroupIntent.leave());
  final leave = a.group.history.head;
  expect(await sim.drain(), isTrue);
  for (final x in [b, c].take(acted)) {
    await sim.change(x, GroupIntent.rename('by ${x.name}'));
    expect(await sim.drain(), isTrue);
  }
  final others = [b, c, d];
  if (acted > 0) {
    // Invited afterwards: it never saw A leave.
    final x = await Device.create('X');
    sim.devices.add(x);
    sim.invite(x, b);
    await sim.change(b, GroupIntent.add(x.info(1)));
    expect(await sim.drain(), isTrue);
    others.add(x);
  }
  final before = _views(sim, others);
  await _declareLost(
    sim,
    a,
    leave,
    others,
    onlyOneTold ? [others.last] : others,
    parent: besideTheLeave ? leave.parentId : null,
    notice: notice,
  );
  expect(await sim.drain(), isTrue);
  return (before, _views(sim, others));
}

void _declaredLostTests() {
  for (final acted in [0, 1, 2]) {
    for (final onlyOneTold in [false, true]) {
      test('an admin who left changes nothing by calling the leave lost, after '
          '$acted others have acted'
          '${onlyOneTold ? ', one device told' : ''}', () async {
        final (before, after) = await _afterDeclaredLost(
          1,
          acted: acted,
          onlyOneTold: onlyOneTold,
        );
        expect(after, before);
      });
    }
    test('beside the leave such a notice adds nothing to the list, after '
        '$acted others have acted', () async {
      for (var seed = 1; seed <= 8; seed++) {
        Future<Map<String, String>> run(bool notice) async =>
            (await _afterDeclaredLost(
              seed,
              acted: acted,
              onlyOneTold: false,
              besideTheLeave: true,
              notice: notice,
            )).$2;
        expect(await run(true), await run(false), reason: 'seed $seed');
      }
    });
  }

  test('nor in a young group whose first records are all of the one who '
      'left', () async {
    for (final days in [0, 8]) {
      final sim = Sim();
      await sim.existingGroup(['A']);
      final a = sim.devices.first;
      for (final name in ['B', 'C', 'D']) {
        final d = await Device.create(name);
        sim.devices.add(d);
        sim.invite(d, a);
        await sim.change(a, GroupIntent.add(d.info(1)));
        expect(await sim.drain(), isTrue);
      }
      final [_, b, c, d] = sim.devices;
      await sim.change(a, GroupIntent.setAdmin(b.id, true));
      await sim.change(a, GroupIntent.setAdmin(c.id, true));
      expect(await sim.drain(), isTrue);
      sim.now += Duration(days: days).inMilliseconds;
      for (final x in sim.devices) {
        await x.group.settle(nowMs: sim.now);
      }
      await sim.change(a, const GroupIntent.leave());
      final leave = a.group.history.head;
      expect(await sim.drain(), isTrue);
      final before = _views(sim, [b, c, d]);
      await _declareLost(sim, a, leave, [b, d], [b, c, d]);
      expect(await sim.drain(), isTrue);
      expect(_views(sim, [b, c, d]), before, reason: '$days days');
    }
  });
}

/// One admin; the list which removes C overtakes the rename before it, which
/// comes [after] that. Whether B reads what C wrote under the older one.
Future<bool> _readUnderOvertaken(Duration after) async {
  final sim = Sim();
  await sim.existingGroup(['A', 'B', 'C']);
  final [a, b, c] = sim.devices;
  final secret = crypto.random.bytes(32);
  final two = await _box(
    a,
    b,
    _list([a.info(0), b.info(1), c.info(1)], 2, secret: secret),
  );
  final three = await _box(a, b, _list([a.info(0), b.info(1)], 3));
  b.mailbox.add((control: true, bytes: three, message: -1));
  await sim.fetch(b);
  // After a restart the list in force is where its history begins.
  sim.store(b);
  sim.restart(b);
  sim.now += after.inMilliseconds;
  b.mailbox.add((control: true, bytes: two, message: -1));
  await sim.fetch(b);
  final session = GroupCryptoSession.empty(simGroupId);
  await session.installEpoch(2, secret, [a.id, b.id, c.id]);
  try {
    await b.group.decrypt(
      await session.encrypt([1], myMemberIdHex: c.id, mySignSeed: c.seed),
    );
    return true;
  } on GroupUnknownEpochException {
    return false;
  }
}

/// B removes A, others go on, and [after] that a list of A's arrives which was
/// built where A still was an admin. Returns who of [senders] B shows a
/// message of.
Future<List<String>> _shownUnderLosing(
  Duration after, {
  bool thenReadd = false,
}) async {
  final sim = await _fourAdmins();
  final [a, b, c, d] = sim.devices;
  final parent = a.group.headId, epoch = a.group.epoch;
  await sim.change(b, GroupIntent.remove(a.id));
  expect(await sim.drain(), isTrue);
  // Two more, so that the list of A's cannot win.
  for (final x in [c, d]) {
    await sim.change(x, GroupIntent.rename('by ${x.name}'));
    expect(await sim.drain(), isTrue);
  }
  sim.now += after.inMilliseconds;
  final stranger = await Device.create('S');
  final secret = crypto.random.bytes(32);
  b.mailbox.add((
    control: true,
    bytes: await _box(
      a,
      b,
      _list(
        [a.info(0), b.info(2), c.info(2), stranger.info(1)],
        epoch + 1,
        secret: secret,
        parent: parent,
      ),
    ),
    message: -1,
  ));
  await sim.fetch(b);
  expect(b.group.members.map((m) => m.memberIdHex), isNot(contains(a.id)));
  final session = GroupCryptoSession.empty(simGroupId);
  await session.installEpoch(epoch + 1, secret, [stranger.id, a.id, c.id]);
  final shown = <String>[];
  final held = <Uint8List>[];
  for (final sender in [stranger, a, c]) {
    final message = await session.encrypt(
      [1],
      myMemberIdHex: sender.id,
      mySignSeed: sender.seed,
    );
    try {
      await b.group.decrypt(message);
      shown.add(sender.name);
    } on GroupUnknownEpochException {
      held.add(message);
    }
  }
  if (thenReadd) {
    await sim.change(b, GroupIntent.add(a.info(1)));
    for (final message in held) {
      try {
        final read = await b.group.decrypt(message);
        shown.add(sim.device(read.senderMemberIdHex).name);
      } on GroupUnknownEpochException {
        // Still waits.
      }
    }
  }
  return shown;
}

/// D renames and writes while it is removed, without either having seen the
/// other's change. [after] that, B gets both of D's. Whether B reads it.
Future<bool> _sentWhileBeingRemoved(Duration after) async {
  final sim = await _fourAdmins();
  final [a, b, c, d] = sim.devices;
  await sim.change(d, const GroupIntent.rename('by D'));
  final number = (await sim.send(d))!;
  sim.flush(d);
  final late = List.of(b.mailbox);
  for (final x in [a, c]) {
    x.mailbox.clear();
  }
  b.mailbox.clear();
  await sim.change(a, GroupIntent.remove(d.id));
  sim.flush(a);
  await sim.fetch(b);
  // A second admin on top, so that the removal wins.
  await sim.change(b, const GroupIntent.rename('by B'));
  sim.now += after.inMilliseconds;
  b.mailbox.addAll(late);
  await sim.fetch(b);
  expect(b.group.members.map((m) => m.memberIdHex), isNot(contains(d.id)));
  return b.read.contains(number);
}

void main() {
  test('who two admins brought in at once stays in whoever wins', () async {
    final wonBy = <String>{};
    for (var seed = 1; seed <= 3; seed++) {
      overrideCryptoForTesting(
        CryptoRoot.standard(random: SeededRandomSource(seed)),
      );
      addTearDown(resetCryptoForTesting);
      final sim = Sim();
      await sim.existingGroup(['A', 'B', 'C']);
      final [a, b, c] = sim.devices.toList();
      await sim.change(a, GroupIntent.setAdmin(b.id, true));
      await sim.drain();
      await sim.change(a, GroupIntent.setAdmin(c.id, true));
      await sim.drain();
      final w = await Device.create('W'), z = await Device.create('Z');
      sim.devices.addAll([w, z]);
      sim.invite(w, c);
      sim.invite(z, c);
      await sim.change(c, GroupIntent.add(z.info(1)));
      await sim.change(c, GroupIntent.add(w.info(1)));
      await sim.change(a, GroupIntent.add(w.info(1)));
      await sim.change(a, GroupIntent.add(z.info(1)));
      final byA = a.group.headId;
      sim.flush(c);
      sim.flush(a);
      await sim.drain();
      wonBy.add(b.group.headId == byA ? 'A' : 'C');
      for (final brought in [w, z]) {
        final reason = 'seed $seed, ${brought.name}';
        expect(brought.group.isOut, isFalse, reason: reason);
        final fromB = await sim.send(b), back = await sim.send(brought);
        await sim.drain();
        expect(brought.read, contains(fromB), reason: reason);
        expect(b.read, contains(back), reason: reason);
      }
    }
    expect(wonBy, {'A', 'C'});
  });

  _declaredLostTests();

  test('who an admin brought in and then left by changes which lost learns it '
      'from another admin', () async {
    for (final late in [false, true]) {
      var won = 0;
      for (var seed = 1; seed <= 8; seed++) {
        if (await _redoneAfterALostLeave(seed, late: late)) won++;
      }
      expect(won, isPositive);
    }
  });

  test('where there was always one admin, a list which comes late holds no '
      'message back', () async {
    expect(await _readUnderOvertaken(const Duration(hours: 2)), isTrue);
  });
  test('what an honest member wrote under a losing change is not read after '
      'its removal, if the change comes more than an hour late', () async {
    expect(await _sentWhileBeingRemoved(const Duration(days: 1)), isFalse);
    expect(await _sentWhileBeingRemoved(const Duration(minutes: 30)), isTrue);
  });

  test('under a losing change which came late only members are read', () async {
    expect(await _shownUnderLosing(const Duration(days: 5)), ['C']);
  });

  test('what waits is read once its sender is a member again', () async {
    expect(await _shownUnderLosing(const Duration(days: 5), thenReadd: true), [
      'C',
      'A',
    ]);
  });

  test('under a losing change which came within the hour all listed are '
      'read', () async {
    expect(await _shownUnderLosing(const Duration(minutes: 30)), [
      'S',
      'A',
      'C',
    ]);
  });

  test(
    'who was added by an admin while that one was removed learns it',
    () async {
      var removed = 0;
      for (var seed = 1; seed <= 8; seed++) {
        if (await _addedByTheRemoved(seed)) removed++;
      }
      expect(removed, isPositive);
    },
  );

  test('a message stays readable when the app restarts before the key '
      'it was sent under has gone out', () async {
    final sim = Sim();
    await sim.existingGroup(['A', 'B', 'C']);
    final [a, b, c] = sim.devices;
    await sim.change(a, const GroupIntent.rename('new'));
    final number = (await sim.send(a))!;
    sim.restart(a);
    await sim.change(a, GroupIntent.remove(c.id));
    expect(await sim.drain(), isTrue);
    expect(b.read, contains(number));
  });

  test('a list of a former admin which hangs on nothing known opens no '
      'message', () async {
    final sim = Sim();
    await sim.existingGroup(['A', 'B', 'C']);
    final [a, b, c] = sim.devices;
    await sim.change(a, GroupIntent.setAdmin(b.id, true));
    expect(await sim.drain(), isTrue);
    await sim.change(a, GroupIntent.setAdmin(b.id, false));
    expect(await sim.drain(), isTrue);

    final other = await Device.create('S');
    final secret = crypto.random.bytes(32);
    c.mailbox.add((
      control: true,
      bytes: await _box(
        b,
        c,
        _list(
          [b.info(2), c.info(1), other.info(1)],
          c.group.epoch + 1,
          secret: secret,
          parent: HEX.encode(crypto.random.bytes(16)),
        ),
      ),
      message: -1,
    ));
    await sim.fetch(c);
    final session = GroupCryptoSession.empty(simGroupId);
    await session.installEpoch(c.group.epoch + 1, secret, [other.id]);
    final message = await session.encrypt(
      [1],
      myMemberIdHex: other.id,
      mySignSeed: other.seed,
    );
    await expectLater(
      c.group.decrypt(message),
      throwsA(isA<GroupUnknownEpochException>()),
    );
  });

  group('a key anybody can seal for', () {
    final unusable = ['00' * 32, '01${'00' * 31}', '${'00' * 31}80', 'zz'];

    test('is not added, and what was asked for next is done', () async {
      final sim = Sim();
      await sim.existingGroup(['A', 'B']);
      final a = sim.devices.first;
      final x = await Device.create('X');
      for (final key in unusable) {
        final member = GroupMemberInfo(
          memberIdHex: x.id,
          displayName: 'X',
          x25519PubHex: key,
          role: 1,
        );
        sim.request(a, GroupIntent.add(member));
        sim.request(a, GroupIntent.rename('after $key'));
        final results = await a.group.workIntents(
          budgets: () => simBudgets,
          nowMs: sim.now,
        );
        expect(results.map((r) => r.$2), [
          GroupIntentOutcome.nothingToDo,
          GroupIntentOutcome.made,
        ], reason: key);
        expect(a.group.label, 'after $key');
      }
    });

    test('in a received list: the list is refused', () async {
      final sim = Sim();
      await sim.existingGroup(['A', 'B']);
      final [a, b] = sim.devices;
      final bad = GroupMemberInfo(
        memberIdHex: HEX.encode(crypto.random.bytes(32)),
        displayName: '',
        x25519PubHex: '00' * 32,
        role: 1,
      );
      final box = await _box(a, b, _list([a.info(0), b.info(1), bad], 2));
      expect(await b.group.receive(box, nowMs: sim.now), GroupReceipt.dropped);
    });

    test('already in the list: the next change leaves it out', () async {
      final sim = Sim();
      await sim.existingGroup(['A', 'B']);
      final [a, b] = sim.devices;
      final bad = GroupMemberInfo(
        memberIdHex: HEX.encode(crypto.random.bytes(32)),
        displayName: '',
        x25519PubHex: 'zz',
        role: 1,
      );
      await a.group.change(
        [a.info(0), b.info(1), bad],
        'with',
        budgets: () => simBudgets,
        nowMs: sim.now,
      );
      expect(a.group.members.map((m) => m.memberIdHex), [a.id, b.id]);
      sim.store(a);
      expect(await sim.drain(), isTrue);
      expect(sim.view(b), sim.view(a));
    });
  });

  test('nothing is sent for a list of a former admin which hangs on nothing '
      'known, whoever it names', () {
    final group = 'ab' * 32;
    String id(String n) => n.codeUnitAt(0).toRadixString(16) * 32;
    GroupMemberInfo member(String n, int role) => GroupMemberInfo(
      memberIdHex: id(n),
      displayName: n,
      x25519PubHex: '11' * 32,
      role: role,
    );
    GroupRecord record(
      String recordId,
      String? parent,
      String signer,
      List<GroupMemberInfo> members,
      int epoch,
    ) => GroupRecord(
      id: recordId,
      parentId: parent,
      signerIdHex: id(signer),
      epoch: epoch,
      members: members,
      name: 'g',
      receivedAtMs: 0,
    );
    final history = GroupHistory(
      group,
      id('A'),
      GroupRecord(
        id: 'base:1',
        epoch: 1,
        members: [member('A', 0), member('B', 2)],
        receivedAtMs: 0,
      ),
      [
        record('aa', 'ee', 'A', [member('A', 0), member('B', 1)], 3),
        record('bb', 'ee', 'B', [
          member('A', 0),
          member('B', 2),
          member('S', 1),
        ], 2),
      ],
    );
    expect(history.head.id, 'aa');
    expect(strays(history), isEmpty);
  });

  group('what the app is told', () {
    test('a rename by message gets one line, signed by the admin', () async {
      final sim = Sim();
      await sim.existingGroup(['A', 'B']);
      final [a, b] = sim.devices;
      expect(b.group.applyRename(a.id, 'new', messageId: 'm1'), isTrue);
      var line = b.group.changes().single;
      expect(
        [line.id, line.signerIdHex, line.signerName, line.renamedTo],
        ['m1', a.id, 'A', 'new'],
      );
      // The next list carries the name; it is not told twice.
      a.group.applyRename(a.id, 'new', messageId: 'm1');
      await sim.change(a, const GroupIntent.rename('new'));
      await a.group.change(
        a.group.members,
        'new',
        budgets: () => simBudgets,
        nowMs: sim.now,
      );
      sim.store(a);
      expect(await sim.drain(), isTrue);
      expect(
        b.group.changes().where((l) => l.renamedTo != null).map((l) => l.id),
        ['m1'],
      );
    });

    test(
      'the own removal gets a line, a leave is told until it is through',
      () async {
        final sim = Sim();
        await sim.existingGroup(['A', 'B', 'C']);
        final [a, b, c] = sim.devices;
        await sim.change(a, GroupIntent.setAdmin(b.id, true));
        expect(await sim.drain(), isTrue);
        await sim.change(a, GroupIntent.remove(c.id));
        sim.flush(a);
        await sim.fetch(c);
        final line = c.group.changes().last;
        expect(
          [line.signerIdHex, line.signerName, line.removed.single.memberIdHex],
          [a.id, 'A', c.id],
        );
        expect(line.id, a.group.changes().last.id);

        expect(b.group.leaving, isFalse);
        sim.request(b, const GroupIntent.leave());
        expect(b.group.leaving, isTrue);
        await sim.fetch(b);
        await sim.work(b);
        sim.store(b);
        expect(b.group.leaving, isTrue);
        sim.flush(b);
        b.group.fetched();
        expect(b.group.leftDone, isTrue);
        expect(b.group.leaving, isFalse);
      },
    );
  });
}
