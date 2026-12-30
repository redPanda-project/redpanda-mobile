/// What a ledger takes from others, and what it lets count.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:hex/hex.dart';
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/group_control.dart';
import 'package:redpanda_light_client/src/crypto/group_crypto.dart';
import 'package:redpanda_light_client/src/crypto/group_intents.dart';
import 'package:redpanda_light_client/src/crypto/group_ledger.dart';
import 'package:redpanda_light_client/src/crypto/group_wire.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';

import 'support/group_sim.dart';

/// [control] as [by] would send it to [to].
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
  List<int>? secret,
  String? parent,
}) => GroupControl.rotation(
  KeyRotation(
    groupSecret: Uint8List.fromList(secret ?? crypto.random.bytes(32)),
    keyEpoch: epoch,
    members: members,
    groupName: 'x',
    parentId: parent,
  ),
);

Future<KeyRotation> _open(GroupBox box, Device by) async =>
    (await openGroupControl(
      box.box,
      x25519Priv: by.x25519Priv,
      groupId: simGroupId,
    )).decoded.keyRotation!;

GroupMemberInfo _stranger(Device withKeyOf) => GroupMemberInfo(
  memberIdHex: HEX.encode(crypto.random.bytes(32)),
  displayName: '',
  ohId: crypto.random.bytes(20),
  ohEndpoint: '127.0.0.1:4000',
  x25519PubHex: withKeyOf.x25519Pub,
  role: 1,
);

Future<Sim> _group(List<String> names, {bool two = false}) async {
  final sim = Sim();
  await sim.existingGroup(names);
  if (two) {
    final second = sim.devices[1].id;
    await sim.change(sim.devices[0], GroupIntent.setAdmin(second, true));
    await sim.drain();
  }
  return sim;
}

GroupBox _boxFor(Device by, Device to) => by.group
    .sendable(storedEpoch: by.storedEpoch)
    .lastWhere((b) => b.memberIdHex == to.id);

void main() {
  for (final two in [false, true]) {
    test('a copy of the key which arrives first does not stand in the way '
        '(two admins: $two)', () async {
      final sim = await _group(['A', 'B', 'C', 'D'], two: two);
      final [a, b, c, d] = sim.devices;
      await sim.change(a, GroupIntent.remove(d.id));
      final honest = await _open(_boxFor(a, c), c);
      await b.group.receive(
        await _box(
          c,
          b,
          _list([c.info(0)], honest.keyEpoch, secret: honest.groupSecret),
        ),
        nowMs: sim.now,
      );
      expect(
        await b.group.receive(_boxFor(a, b).box, nowMs: sim.now),
        GroupReceipt.applied,
      );
      expect(b.group.members.map((m) => m.memberIdHex), isNot(contains(d.id)));
    });
  }

  test('a list which is not valid opens no message', () async {
    final sim = await _group(['A', 'B', 'C']);
    final b = sim.devices[1];
    final z = await Device.create('Z');
    final secret = crypto.random.bytes(32);
    await b.group.receive(
      await _box(z, b, _list([z.info(0)], 7, secret: secret)),
      nowMs: sim.now,
    );
    final other = GroupCryptoSession.empty(simGroupId);
    await other.installEpoch(7, secret, [z.id]);
    final message = await other.encrypt(
      utf8.encode('hello'),
      myMemberIdHex: z.id,
      mySignSeed: z.seed,
    );
    await expectLater(
      b.group.decrypt(message),
      throwsA(isA<GroupUnknownEpochException>()),
    );
    // Nor after a restart.
    sim.store(b);
    sim.restart(b);
    await expectLater(
      b.group.decrypt(message),
      throwsA(isA<GroupUnknownEpochException>()),
    );
  });

  test('a list which becomes valid later opens its messages, also after a '
      'restart', () async {
    final sim = await _group(['A', 'B', 'C', 'D'], two: true);
    final [a, _, c, d] = sim.devices;
    await sim.change(a, GroupIntent.setAdmin(c.id, true));
    final first = _boxFor(a, d);
    await c.group.receive(_boxFor(a, c).box, nowMs: sim.now);
    sim.store(c);
    await sim.change(c, const GroupIntent.rename('by C'));
    final message = await c.group.encrypt(utf8.encode('hi'));
    await d.group.receive(_boxFor(c, d).box, nowMs: sim.now);
    await expectLater(
      d.group.decrypt(message),
      throwsA(isA<GroupUnknownEpochException>()),
    );
    sim.store(d);
    sim.restart(d);
    await d.group.receive(first.box, nowMs: sim.now);
    expect((await d.group.decrypt(message)).senderMemberIdHex, c.id);
  });

  test('a list naming a member twice or no admin is refused', () async {
    final sim = await _group(['A', 'B', 'C'], two: true);
    final [a, b, c] = sim.devices;
    for (final list in [
      [a.info(0), b.info(2), b.info(2), c.info(1)],
      [a.info(1), b.info(1), c.info(1)],
    ]) {
      expect(
        await a.group.receive(
          await _box(
            b,
            a,
            _list(list, a.group.epoch + 1, parent: a.group.headId),
          ),
          nowMs: sim.now,
        ),
        GroupReceipt.dropped,
      );
    }
  });

  test('a flood of waiting lists does not keep out a list which waits for its '
      'parent', () async {
    final sim = await _group(['A', 'B', 'C', 'D'], two: true);
    final [a, _, c, d] = sim.devices;
    await sim.change(a, GroupIntent.setAdmin(c.id, true));
    final first = _boxFor(a, d);
    await c.group.receive(_boxFor(a, c).box, nowMs: sim.now);
    sim.store(c);
    await sim.change(c, const GroupIntent.rename('by C'));
    final second = _boxFor(c, d);
    await d.group.receive(second.box, nowMs: sim.now);
    final z = await Device.create('Z');
    for (var i = 1; i <= 40; i++) {
      await d.group.receive(
        await _box(z, d, _list([z.info(0)], 3)),
        nowMs: sim.now + i,
      );
    }
    await d.group.receive(first.box, nowMs: sim.now + 100);
    // Thrown out by the limit, so it may come again.
    await d.group.receive(second.box, nowMs: sim.now + 200);
    expect(d.group.label, 'by C');
  });

  test('who is only listed in a waiting list signs nothing', () async {
    final sim = await _group(['A', 'B', 'C']);
    final b = sim.devices[1];
    final z = await Device.create('Z'), y = await Device.create('Y');
    await b.group.receive(
      await _box(z, b, _list([z.info(0), y.info(1)], 3)),
      nowMs: sim.now,
    );
    final notice = GroupControl.notice(
      RemovalNotice(keyEpoch: 5, changeId: 'cd' * 16),
    );
    expect(
      await b.group.receive(await _box(y, b, notice), nowMs: sim.now),
      GroupReceipt.dropped,
    );
  });

  test(
    'a former admin does not get lists sent on through the others',
    () async {
      final sim = await _group(['A', 'B', 'C'], two: true);
      final [a, b, c] = sim.devices;
      await sim.change(a, GroupIntent.remove(b.id));
      await sim.drain();
      for (var i = 0; i < 30; i++) {
        await c.group.receive(
          await _box(
            b,
            c,
            _list(
              [b.info(0), for (var k = 0; k < 19; k++) _stranger(b)],
              2,
              parent: HEX.encode(crypto.random.bytes(16)),
            ),
          ),
          nowMs: sim.now,
        );
      }
      expect(c.group.sendable(storedEpoch: c.storedEpoch), isEmpty);
    },
  );

  test('a rename by message survives the next change and can be taken '
      'back', () async {
    final sim = await _group(['A', 'B']);
    final [a, b] = sim.devices;
    a.group.applyRename(a.id, 'renamed');
    b.group.applyRename(a.id, 'renamed');
    final x = await Device.create('X');
    sim.devices.add(x);
    sim.invite(x, a);
    await sim.change(a, GroupIntent.add(x.info(1)));
    await sim.drain();
    expect([a.group.label, b.group.label], ['renamed', 'renamed']);
    a.group.applyRename(a.id, 'second');
    await sim.change(a, const GroupIntent.rename('renamed'));
    expect(a.group.label, 'renamed');
  });

  // With [restarted] there has been a second admin before, so the stored state
  // holds a ledger, whose head has the older name.
  for (final restarted in [false, true]) {
    test('the next change starts from the name a message gave, also at who '
        'becomes admin later${restarted ? ', after a restart' : ''}', () async {
      final sim = await _group(['A', 'B', 'C']);
      final [a, b, c] = sim.devices;
      if (restarted) {
        for (final admin in [true, false]) {
          await sim.change(a, GroupIntent.setAdmin(b.id, admin));
          await sim.drain();
        }
      }
      for (final d in sim.devices) {
        d.group.applyRename(a.id, 'renamed');
        sim.store(d);
      }
      if (restarted) sim.devices.forEach(sim.restart);
      await sim.change(a, GroupIntent.setAdmin(b.id, true));
      await sim.drain();
      expect([
        for (final d in sim.devices) d.group.label,
      ], everyElement('renamed'));
      if (restarted) sim.devices.forEach(sim.restart);
      await sim.change(b, GroupIntent.remove(c.id));
      await sim.drain();
      expect([a.group.label, b.group.label], ['renamed', 'renamed']);
    });
  }

  test('after the epoch has fallen back, the stored revision lets the own '
      'boxes go', () async {
    // Which of the two admins loses depends on their keys.
    for (var i = 0; ; i++) {
      final sim = await _group(['A', 'B', 'C', 'D'], two: true);
      final [a, b, c, _] = sim.devices;
      a.group.request(GroupIntent.setAdmin(c.id, true));
      await sim.work(a);
      sim.store(a);
      b.group.request(const GroupIntent.rename('one'));
      b.group.request(const GroupIntent.rename('two'));
      await sim.work(b);
      final revision = ++b.group.revision;
      sim.store(b);
      await b.group.encrypt(utf8.encode('under the second'));
      final before = b.group.epoch;
      await b.group.receive(_boxFor(a, b).box, nowMs: sim.now);
      if (b.group.epoch >= before) {
        expect(i, lessThan(40));
        continue;
      }
      // What an app has which stores the epoch of the list in force.
      final own = b.group
          .sendable(storedEpoch: b.group.epoch, storedRevision: revision)
          .where((x) => x.own);
      expect(own.map((x) => x.epoch).toSet(), {before});
      for (final box in own) {
        b.group.confirmed(box.recordId, box.memberIdHex);
      }
      expect(
        b.group.sendable(storedRevision: revision).where((x) => x.own),
        isEmpty,
      );
      break;
    }
  });

  test('a mailbox update of an older epoch replaces nothing', () async {
    final sim = await _group(['A', 'B']);
    final [a, b] = sim.devices;
    GroupDecryptResult from(int epoch, int counter) => GroupDecryptResult(
      plaintext: Uint8List(0),
      senderMemberIdHex: b.id,
      epoch: epoch,
      recordId: 'base:$epoch',
      counter: counter,
    );
    a.group.applyMailbox(from(2, 0), List.filled(20, 9), '10.0.0.9:1');
    expect(
      a.group.applyMailbox(from(1, 5), List.filled(20, 8), '10.0.0.8:1'),
      isFalse,
    );
  });

  test('a waiting list changes nothing about reading and counting', () async {
    final sim = await _group(['A', 'B']);
    final [a, b] = sim.devices;
    final z = await Device.create('Z');
    await a.group.receive(
      await _box(z, a, _list([z.info(0), a.info(2)], 500)),
      nowMs: sim.now,
    );
    // One set of keys per epoch still: a damaged message is not kept.
    final message = await b.group.encrypt(utf8.encode('hi'));
    message[message.length - 1] ^= 1;
    await expectLater(
      a.group.decrypt(message),
      throwsA(isNot(isA<GroupUnknownEpochException>())),
    );
    await sim.change(a, const GroupIntent.rename('next'));
    expect(a.group.epoch, 2);
  });

  test('without a readable ledger a change is taken again, with its counters '
      'as they were', () async {
    final sim = await _group(['A', 'B', 'C'], two: true);
    final [a, b, c] = sim.devices;
    await sim.change(a, GroupIntent.remove(c.id));
    final box = _boxFor(a, b);
    await b.group.receive(box.box, nowMs: sim.now);
    final first = await b.group.encrypt(utf8.encode('one'));
    sim.store(b);
    // The keys stay readable, the rest does not, and the base is older.
    final state = jsonDecode(b.stored!) as Map<String, dynamic>;
    state['ledger'] = 'damaged';
    final record = state['id'] as String;
    (state['archive'] as Map<String, dynamic>)[record] = {
      'e': state['epoch'],
      'ko': state['ko'],
      'chains': state['chains'],
      'ts': DateTime.now().millisecondsSinceEpoch,
    };
    state['id'] = 'base:0';
    state['ko'] = null;
    state['chains'] = <String, dynamic>{};
    state['epoch'] = 0;
    b.stored = jsonEncode(state);
    sim.restart(b);
    expect(
      await b.group.receive(box.box, nowMs: sim.now),
      GroupReceipt.applied,
    );
    final second = await b.group.encrypt(utf8.encode('two'));
    await a.group.decrypt(first);
    expect((await a.group.decrypt(second)).counter, 1);
  });

  test('a leave whose boxes cannot ask for a confirmation is done after the '
      'allowed submissions', () async {
    final sim = await _group(['A', 'B', 'C'], two: true);
    final a = sim.devices[0];
    await sim.change(a, const GroupIntent.leave());
    for (var i = 0; i < GroupOutbox.maxUnackedSends; i++) {
      expect(a.group.fetched(), isFalse);
      for (final box in a.group.sendable(storedEpoch: a.storedEpoch)) {
        a.group.attempted(box.recordId, box.memberIdHex, acked: false);
      }
    }
    expect(a.group.fetched(), isTrue);
    expect(a.group.leftDone, isTrue);
  });

  test('an error while a later change is made loses no answer of the earlier '
      'ones', () async {
    final sim = await _group(['A', 'B', 'C']);
    final a = sim.devices[0];
    sim.request(a, const GroupIntent.rename('one'));
    sim.request(a, const GroupIntent.rename('two'));
    var calls = 0;
    final results = await a.group.workIntents(
      budgets: () => ++calls > 1 ? throw StateError('no route') : simBudgets,
      nowMs: sim.now,
    );
    expect(results.map((r) => r.$2), [GroupIntentOutcome.made]);
    expect(a.group.label, 'one');
    expect(a.group.intents.queued, hasLength(1));
  });
}
