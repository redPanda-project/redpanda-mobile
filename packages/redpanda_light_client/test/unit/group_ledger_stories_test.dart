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

/// Both change the group without having seen the other's change. Which of the
/// two holds hangs on the keys, so [seed] picks either.
Future<void> _leaveTakenBack(int seed, {required int renames}) async {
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
  // A has not fetched yet when it leaves itself.
  final boxes = List.of(a.mailbox);
  a.mailbox.clear();
  await sim.change(a, const GroupIntent.leave());
  a.mailbox.addAll(boxes);
  await sim.fetch(z);
  for (var i = 0; i < renames; i++) {
    await sim.change(z, GroupIntent.rename('z$i'));
    sim.flush(z);
  }
  expect(await sim.drain(), isTrue);

  final inside = sim.inside;
  expect(inside, contains(z), reason: 'seed $seed');
  for (final d in inside) {
    expect(sim.view(d), sim.view(z), reason: 'seed $seed, ${d.name}');
  }
  expect(
    {for (final m in z.group.members) m.memberIdHex},
    {for (final d in inside) d.id},
    reason: 'seed $seed: ${sim.view(z)}',
  );
  expect(sim.problems, isEmpty);
  expect(sim.unfinished, isEmpty);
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

void main() {
  test(
    'a leave which lost is taken back, also from who was added by it',
    () async {
      for (var seed = 1; seed <= 8; seed++) {
        await _leaveTakenBack(seed, renames: 0);
      }
    },
  );

  test('also when that one has changed the group since', () async {
    for (var seed = 1; seed <= 8; seed++) {
      await _leaveTakenBack(seed, renames: 3);
    }
  });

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
}
