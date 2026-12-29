/// `changeGroup` on the client, against the scripted node.
library;

import 'package:test/test.dart';

import 'package:redpanda_light_client/src/crypto/group_intents.dart';
import 'package:redpanda_light_client/src/crypto/group_ledger.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';

import '../helpers/derived_registration.dart';
import '../helpers/wait_for.dart';
import 't234_group_mailbox_test.dart' show Fixture, groupId, node;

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
}
