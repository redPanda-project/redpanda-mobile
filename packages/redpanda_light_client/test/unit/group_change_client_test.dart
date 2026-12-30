/// `changeGroup` on the client, against the scripted node.
library;

import 'package:redpanda_light_client/src/domain/message_body.dart';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart' as fixnum;
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client_facade.dart';
import 'package:redpanda_light_client/src/client/isolate_client.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/group_control.dart';
import 'package:redpanda_light_client/src/crypto/group_crypto.dart';
import 'package:redpanda_light_client/src/crypto/group_wire.dart';
import 'package:redpanda_light_client/src/client/isolate_protocol.dart';
import 'package:redpanda_light_client/src/crypto/group_intents.dart';
import 'package:redpanda_light_client/src/crypto/group_ledger.dart';
import 'package:redpanda_light_client/src/crypto/channel_message.dart';
import 'package:redpanda_light_client/src/domain/send_exceptions.dart';
import 'package:redpanda_light_client/src/generated/outbound.pb.dart'
    show MailItem;
import 'package:redpanda_light_client/src/domain/group_state.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';
import 'package:redpanda_light_client/src/logging/logger.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';

import '../helpers/derived_registration.dart';
import '../helpers/wait_for.dart';
import 't234_group_mailbox_test.dart' show Fixture, Member, groupId, node;

/// Another member of the fixture's group, played with a ledger of its own.
Future<GroupLedger> _ledger(Fixture f, Member m) async => GroupLedger.open(
  GroupRegistration(
    groupId: groupId,
    label: 'T234',
    isAdmin: false,
    myMemberIdHex: m.id,
    mySignSeed: m.sign.privateKey.bytes,
    myX25519Priv: m.x25519.privateKey.bytes,
    keyEpoch: 1,
    members: [f.admin.info(0), f.bob.info(1), f.carol.info(1)],
    cryptoStateJson: (await f.peerSession()).toJson(),
  ),
  nowMs: DateTime.now().millisecondsSinceEpoch,
);

/// Lets the client send what its stored state holds, and [peer] read it.
Future<void> _toPeer(Fixture f, GroupLedger peer) async {
  await f.client.retryPendingRotations(
    groupId,
    storedRevision: f.states.last.revision,
  );
  await pumpEventQueue();
  for (final deposit in await f.boxes()) {
    // Those for others do not open.
    await peer.receive(
      deposit.payload,
      nowMs: DateTime.now().millisecondsSinceEpoch,
    );
  }
}

Future<void> _toClient(Fixture f, GroupLedger peer) async {
  for (final box in peer.sendable(storedEpoch: 1 << 30)) {
    if (box.memberIdHex != f.me.id) continue;
    await f.deliver(box.box);
    peer.confirmed(box.recordId, box.memberIdHex);
  }
}

Future<void> _work(GroupLedger peer) => peer.workIntents(
  budgets: () => (plain: 100000, acked: 100000),
  nowMs: DateTime.now().millisecondsSinceEpoch,
);

/// The fixture's admin with Bob as second admin, who knows it.
Future<(Fixture, GroupLedger)> _twoAdmins() async {
  final f = await Fixture.start(asAdmin: true);
  await f.client.restoreOutboundHandle(
    await derivedRegistration(channelId: groupId, serverEndpoint: node),
  );
  final bob = await _ledger(f, f.bob);
  await f.client.changeGroup(groupId, GroupIntent.setAdmin(f.bob.id, true));
  await pumpEventQueue();
  await _toPeer(f, bob);
  expect(bob.isAdmin, isTrue);
  return (f, bob);
}

/// Bob removes nobody: the client removes Carol and Bob renames on that. Two
/// hours later comes a list of Bob's from before, which loses, with a message
/// of Carol's under it. The message, which is held back.
Future<Uint8List> _heldMessage(Fixture f, GroupLedger bob) async {
  final parent = bob.headId;
  await f.client.changeGroup(groupId, GroupIntent.remove(f.carol.id));
  await pumpEventQueue();
  await _toPeer(f, bob);
  bob.request(const GroupIntent.rename('by Bob'));
  await _work(bob);
  await _toClient(f, bob);
  await f.client.fetchMessages(f.own);
  await waitFor(() => f.states.last.label == 'by Bob');

  f.net.clockOffset += const Duration(hours: 2);
  final secret = crypto.random.bytes(32);
  final epoch = f.states.last.keyEpoch;
  final signed = await signGroupControl(
    GroupControl.rotation(
      KeyRotation(
        groupSecret: secret,
        keyEpoch: epoch,
        members: [f.admin.info(0), f.bob.info(2), f.carol.info(1)],
        groupName: 'late',
        parentId: parent,
      ),
    ).encode(),
    signSeed: f.bob.sign.privateKey.bytes,
    groupId: groupId,
  );
  await f.deliver(
    (await sealGroupControl(
      signed,
      [f.me.info(0)],
      me: f.bob.id,
      groupId: groupId,
    ))[f.me.id]!,
  );
  final session = GroupCryptoSession.empty(groupId);
  await session.installEpoch(epoch, secret, [f.bob.id, f.carol.id]);
  final message = await session.encrypt(
    ChannelMessage(
      messageId: Uint8List.fromList(List.filled(16, 7)),
      timestampMs: 1,
      content: 'held',
    ).encode(),
    myMemberIdHex: f.carol.id,
    mySignSeed: f.carol.sign.privateKey.bytes,
  );
  await f.deliver(message);
  await waitFor(() => f.states.last.pendingItems.isNotEmpty);
  return message;
}

/// Reports a queued change and then stays silent; crashes on disconnect.
void _queuingWorker(SendPort mainSendPort) {
  final receivePort = ReceivePort();
  mainSendPort.send(receivePort.sendPort);
  receivePort.listen((message) {
    if (message is CmdRegisterGroup) {
      final r = message.registration;
      mainSendPort.send(EventLog('group:${r.isAdmin}:${r.cryptoStateJson}'));
    }
    if (message is CmdChangeGroup) {
      mainSendPort.send(
        EventStateUpdate(
          GroupStateUpdate(
            groupId: message.groupId,
            label: 'g',
            keyEpoch: 2,
            members: const [],
            cryptoStateJson: 'with-intent',
            pendingItems: const [],
            pendingRotations: const {},
            isAdmin: true,
            hasQueued: true,
            revision: 3,
          ),
        ),
      );
    }
    if (message is CmdDisconnect) throw StateError('simulated worker crash');
  });
}

void main() {
  setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
  tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

  int fetches(Fixture f) => f.net.nodes.single.fetches.length;

  test('one admin changes at once, two only after a fetch', () async {
    final f = await Fixture.start(asAdmin: true);
    await f.client.restoreOutboundHandle(
      await derivedRegistration(channelId: groupId, serverEndpoint: node),
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));
    var before = fetches(f);

    expect(
      await f.client.changeGroup(groupId, GroupIntent.setAdmin(f.bob.id, true)),
      GroupChangeResult.done,
    );
    await pumpEventQueue();
    expect(fetches(f), before);
    expect(f.states.last.isAdmin, isTrue);
    expect(f.entry(f.bob).role, GroupMemberInfo.roleFurtherAdmin);
    expect(
      f.states.last.revision,
      GroupLedger.revisionOf(f.states.last.cryptoStateJson),
    );

    before = fetches(f);
    expect(
      await f.client.changeGroup(groupId, const GroupIntent.rename('two')),
      GroupChangeResult.done,
    );
    await pumpEventQueue();
    expect(fetches(f), greaterThan(before));
    expect(f.states.last.label, 'two');

    // Not before the state holding them is stored.
    final stored = f.states.last.revision;
    await f.client.retryPendingRotations(
      groupId,
      storedEpoch: 1,
      storedRevision: 1,
    );
    expect(await f.boxes(), isEmpty);
    await f.client.retryPendingRotations(groupId, storedRevision: stored);
    expect(await f.boxes(), isNotEmpty);
  });

  test('without a fetch a change of several admins waits, also over a '
      'restart, and is made after one', () async {
    final f = await Fixture.start(asAdmin: true, withPrevious: false);
    await f.client.changeGroup(groupId, GroupIntent.setAdmin(f.bob.id, true));
    expect(
      await f.client.changeGroup(groupId, const GroupIntent.rename('later')),
      GroupChangeResult.queued,
    );
    await pumpEventQueue();
    final state = f.states.last;
    expect(state.hasQueued, isTrue);

    f.client.unregisterGroup(groupId);
    f.client.registerGroup(
      GroupRegistration(
        groupId: groupId,
        label: state.label,
        isAdmin: true,
        myMemberIdHex: f.me.id,
        mySignSeed: f.me.sign.privateKey.bytes,
        myX25519Priv: f.me.x25519.privateKey.bytes,
        keyEpoch: state.keyEpoch,
        members: state.members,
        cryptoStateJson: state.cryptoStateJson,
      ),
    );
    f.states.clear();
    final inbox = await derivedRegistration(
      channelId: groupId,
      serverEndpoint: node,
    );
    await f.client.restoreOutboundHandle(inbox);
    await f.client.fetchMessages(inbox);
    await waitFor(() => f.states.any((s) => s.label == 'later'));
    expect(f.states.last.hasQueued, isFalse);
  });

  test('two admins change at once: both happen and both end alike', () async {
    final (f, bob) = await _twoAdmins();
    bob.request(GroupIntent.remove(f.carol.id));
    await _work(bob);
    expect(
      await f.client.changeGroup(groupId, const GroupIntent.rename('mine')),
      GroupChangeResult.done,
    );
    await pumpEventQueue();
    for (var round = 0; round < 4; round++) {
      await _toPeer(f, bob);
      await _work(bob);
      await _toClient(f, bob);
    }
    expect(f.states.last.label, 'mine');
    expect(bob.label, 'mine');
    final ids = [for (final m in f.states.last.members) m.memberIdHex]..sort();
    expect(ids, [f.admin.id, f.bob.id]..sort());
    expect([for (final m in bob.members) m.memberIdHex]..sort(), ids);
    expect(bob.headId, isNot(startsWith('base:')));
    expect(f.states.last.hasQueued, isFalse);
    expect(bob.intents.queued, isEmpty);
    expect(f.states.last.keyEpoch, bob.epoch);
  });

  test('stopped between storing and sending, the restart sends', () async {
    final (f, bob) = await _twoAdmins();
    await f.client.changeGroup(groupId, const GroupIntent.rename('kept'));
    await pumpEventQueue();
    final state = f.states.last;
    f.client.unregisterGroup(groupId);
    f.client.registerGroup(
      GroupRegistration(
        groupId: groupId,
        label: state.label,
        isAdmin: true,
        myMemberIdHex: f.me.id,
        mySignSeed: f.me.sign.privateKey.bytes,
        myX25519Priv: f.me.x25519.privateKey.bytes,
        keyEpoch: state.keyEpoch,
        members: state.members,
        cryptoStateJson: state.cryptoStateJson,
      ),
    );
    // Not the revision it was stored under, and another epoch: what was
    // restored counts as stored.
    await f.client.retryPendingRotations(
      groupId,
      storedEpoch: 99,
      storedRevision: 1,
    );
    await pumpEventQueue();
    for (final deposit in await f.boxes()) {
      await bob.receive(
        deposit.payload,
        nowMs: DateTime.now().millisecondsSinceEpoch,
      );
    }
    expect(bob.label, 'kept');
  });

  test('a second admin who leaves learns that it is done', () async {
    final (f, bob) = await _twoAdmins();
    expect(
      await f.client.changeGroup(groupId, const GroupIntent.leave()),
      GroupChangeResult.done,
    );
    await pumpEventQueue();
    expect(f.states.last.leftDone, isFalse);
    // The revision decides, whatever epoch the app names.
    await f.client.retryPendingRotations(
      groupId,
      storedEpoch: 99,
      storedRevision: f.states.last.revision,
    );
    await pumpEventQueue();
    for (final deposit in await f.boxes()) {
      final got = await bob.receive(
        deposit.payload,
        nowMs: DateTime.now().millisecondsSinceEpoch,
      );
      if (got == GroupReceipt.applied &&
          !bob.members.any((m) => m.memberIdHex == f.me.id)) {
        await f.confirm(deposit);
      }
    }
    await f.client.fetchMessages(f.own);
    await waitFor(() => f.states.last.leftDone);
    expect(f.states.last.isOut, isTrue);
  });

  test('who still writes under an older change is behind', () async {
    final (f, _) = await _twoAdmins();
    final old = await f.peerSession();
    final before = DateTime.now()
        .subtract(const Duration(minutes: 1))
        .millisecondsSinceEpoch;
    f.net.clockOffset += const Duration(minutes: 11);
    Future<void> write(int id, int sentAtMs) async => f.deliver(
      await old.encrypt(
        ChannelMessage(
          messageId: Uint8List.fromList(List.filled(16, id)),
          timestampMs: sentAtMs,
          content: 'late',
        ).encode(),
        myMemberIdHex: f.carol.id,
        mySignSeed: f.carol.sign.privateKey.bytes,
      ),
    );

    // Sent before the change and only now arriving.
    await write(7, before);
    expect(f.states.last.behind, isEmpty);
    await write(
      8,
      DateTime.now().add(f.net.clockOffset).millisecondsSinceEpoch,
    );
    await waitFor(() => f.states.last.behind.contains(f.carol.id));
    // Nor does such a message take the hint back.
    await write(9, before);
    expect(f.states.last.behind, contains(f.carol.id));
  });

  test('two changes asked for at once are both answered', () async {
    final (f, _) = await _twoAdmins();
    expect(
      await Future.wait([
        f.client.changeGroup(groupId, const GroupIntent.leave()),
        f.client.changeGroup(groupId, const GroupIntent.leave()),
      ]),
      [GroupChangeResult.done, GroupChangeResult.nothingToDo],
    );
  });

  test('a queued change which cannot be made costs no message', () async {
    final f = await Fixture.start(asAdmin: true, withPrevious: false);
    final ledger = await _ledger(f, f.admin);
    // As a state stored by an app which did not check what it queued.
    ledger.intents.add(
      GroupIntent.add(
        GroupMemberInfo(
          memberIdHex: 'zz',
          displayName: 'X',
          x25519PubHex: f.bob.info(1).x25519PubHex,
          role: 1,
        ),
      ),
    );
    ledger.intents.add(const GroupIntent.rename('next'));
    f.client.unregisterGroup(groupId);
    f.client.registerGroup(
      GroupRegistration(
        groupId: groupId,
        label: 'T234',
        isAdmin: true,
        myMemberIdHex: f.me.id,
        mySignSeed: f.me.sign.privateKey.bytes,
        myX25519Priv: f.me.x25519.privateKey.bytes,
        keyEpoch: 1,
        members: f.members,
        cryptoStateJson: ledger.toJson(),
      ),
    );
    await f.client.restoreOutboundHandle(f.previous);
    final bob = await f.peerSession();
    f.net.nodes.single.mailbox.add(
      MailItem()
        ..payload = await bob.encrypt(
          ChannelMessage(
            messageId: Uint8List.fromList(List.filled(16, 7)),
            timestampMs: 1,
            content: 'kept',
          ).encode(),
          myMemberIdHex: f.bob.id,
          mySignSeed: f.bob.sign.privateKey.bytes,
        )
        ..receivedAtMs = fixnum.Int64(1),
    );
    final got = <String>[];
    f.client.incomingMessages.listen((m) => got.add(m.body.text));
    got.addAll(
      (await f.client.fetchMessages(f.previous)).map((m) => m.body.text),
    );
    await pumpEventQueue();
    expect(got, ['kept']);
    await waitFor(() => f.states.any((s) => s.label == 'next'));
    expect(f.states.last.hasQueued, isFalse);
  });

  test('what is held is read after an own change which lists its sender '
      'again', () async {
    final (f, bob) = await _twoAdmins();
    await _heldMessage(f, bob);
    // Past the first pass, which tries what was restored.
    await f.sweep();
    final got = <String>[];
    final times = <int?>[];
    f.client.incomingMessages.listen((m) {
      got.add(m.body.text);
      times.add(m.sentAtMs);
    });
    await f.client.changeGroup(groupId, GroupIntent.add(f.carol.info(1)));
    await waitFor(() => got.contains('held'));
    // It keeps the time its sender names.
    expect(times, [1]);
    expect(f.states.last.pendingItems, isEmpty);
  });

  test('what is held goes when the change it is held under does', () async {
    final (f, bob) = await _twoAdmins();
    await _heldMessage(f, bob);
    await f.sweep(after: const Duration(days: 8));
    await waitFor(() => f.states.last.pendingItems.isEmpty);
  });

  test('an empty mailbox id means none', () async {
    final f = await Fixture.start(asAdmin: true);
    final x = GroupMemberInfo(
      memberIdHex: '12' * 32,
      displayName: 'X',
      x25519PubHex: f.bob.info(1).x25519PubHex,
      ohId: const [],
      role: 1,
    );
    expect(
      await f.client.changeGroup(groupId, GroupIntent.add(x)),
      GroupChangeResult.done,
    );
    await pumpEventQueue();
    final added = f.states.last.members.where(
      (m) => m.memberIdHex == x.memberIdHex,
    );
    expect(added.single.ohId, isNull);
  });

  test('a change with a field of the wrong length is not queued', () async {
    final f = await Fixture.start(asAdmin: true);
    GroupMemberInfo member({String? id, List<int>? ohId}) => GroupMemberInfo(
      memberIdHex: id ?? '12' * 32,
      displayName: 'X',
      x25519PubHex: f.bob.info(1).x25519PubHex,
      ohId: ohId,
      role: 1,
    );
    for (final intent in [
      GroupIntent.add(member(id: 'zz')),
      GroupIntent.add(member(ohId: const [1])),
      const GroupIntent.remove('12'),
      const GroupIntent.setAdmin('12', true),
    ]) {
      await expectLater(
        f.client.changeGroup(groupId, intent),
        throwsArgumentError,
      );
    }
    expect(f.states.where((s) => s.hasQueued), isEmpty);
  });

  test('a notice goes out again until it is confirmed', () async {
    final f = await Fixture.start(asAdmin: true);
    await f.client.restoreOutboundHandle(
      await derivedRegistration(channelId: groupId, serverEndpoint: node),
    );
    await f.client.changeGroup(groupId, GroupIntent.remove(f.carol.id));
    await pumpEventQueue();
    await f.client.retryPendingRotations(
      groupId,
      storedRevision: f.states.last.revision,
    );
    await pumpEventQueue();
    final sent = (await f.boxes()).length;
    await f.sweep(after: const Duration(minutes: 40));
    expect((await f.boxes()).length, greaterThan(sent));
  });

  test('a group which is not registered has an error of its own', () async {
    final client = RedPandaIsolateClient(seeds: const []);
    addTearDown(client.dispose);
    await client.connect();
    final notRegistered = throwsA(
      isA<GroupNotRegisteredException>().having(
        (e) => e.groupId,
        'groupId',
        groupId,
      ),
    );
    await expectLater(
      client.changeGroup(groupId, const GroupIntent.leave()),
      notRegistered,
    );
    await expectLater(client.retryPendingRotations(groupId), notRegistered);
    await expectLater(
      client.sendMessage(groupId, const MessageBody(text: 'x')),
      notRegistered,
    );
  });

  test('a restarted worker gets the queued change of the group', () async {
    final logs = <String>[];
    final level = RpLog.minLevel;
    final sink = RpLog.sink;
    RpLog.minLevel = LogLevel.debug;
    RpLog.sink = (message, _) => logs.add(message);
    final client = RedPandaIsolateClient(
      seeds: const [],
      workerEntryPoint: _queuingWorker,
    );
    addTearDown(() {
      client.dispose();
      RpLog.minLevel = level;
      RpLog.sink = sink;
    });
    await client.connect();
    client.registerGroup(
      GroupRegistration(
        groupId: groupId,
        label: 'g',
        isAdmin: false,
        myMemberIdHex: 'aa',
        mySignSeed: const [],
        myX25519Priv: const [],
        keyEpoch: 1,
        members: const [],
        cryptoStateJson: jsonEncode('before'),
      ),
    );
    final states = <StateUpdate>[];
    client.stateUpdates.listen(states.add);
    final asked = client.changeGroup(groupId, const GroupIntent.leave());
    final lost = expectLater(asked, throwsA(anything));
    await waitFor(() => states.isNotEmpty);
    await client.disconnect();
    await lost;
    await waitFor(() => logs.any((l) => l.contains('group:true:with-intent')));
  });
}
