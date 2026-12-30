@Tags(['e2e'])
@Retry(2)
@Timeout(Duration(minutes: 10))
library;

import 'package:redpanda_light_client/src/domain/message_body.dart';
import 'dart:async';

import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/domain/channel.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:redpanda_light_client/src/domain/counterpart_oh_update.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import '../helpers/memory_crypto_store.dart';
import '../helpers/protocol24_env.dart';
import '../helpers/wait_for.dart';
import 'redpanda_node_launcher.dart';
import 'test_helpers.dart';

/// T21 acceptance, end to end against the reference JAR: a channel heals
/// itself over a second node when its own-mailbox host dies.
///
/// Topology: two local nodes seeded with each other (isolated from the
/// public testnet via REDPANDA_KNOWN_NODES). Bob's mailbox lives on node A,
/// Alice's on node B. Node A is then killed:
///
///  1. Bob's fetches fail host-unreachable while node B stays verified —
///     after the threshold his client registers a REPLACEMENT mailbox on
///     node B and publishes it as an `OwnOhSetUpdate` on `stateUpdates`.
///  2. The replacement descriptor travels IN-BAND to Alice as a
///     ratchet-encrypted `oh_update` into her (still healthy) mailbox on
///     node B; her `stateUpdates.of<CounterpartOhUpdate>()` fires.
///  3. Alice's next send deposits into Bob's NEW mailbox on node B and Bob
///     receives it over his production poll loop.
///
/// Ports are private to this suite (no 59558 dependency), so no topology
/// lock is needed.
void main() async {
  final jarAvailable = e2eJarAvailable();

  const portA = 20611; // Bob's mailbox host — stopped mid-test
  const portB = 20612; // stays alive; the channel heals over it
  const nodeA = '127.0.0.1:$portA';
  const nodeB = '127.0.0.1:$portB';

  group('E2E T21: OH failover over a second node', () {
    late RedPandaNodeLauncher launcherA;
    late RedPandaNodeLauncher launcherB;
    late RedPandaLightClient alice;
    late RedPandaLightClient bob;

    setUp(() async {
      launcherA = RedPandaNodeLauncher(port: portA, seeds: [nodeB]);
      launcherB = RedPandaNodeLauncher(port: portB, seeds: [nodeA]);
      await startNodes([launcherA, launcherB]);

      // Garlic hops are disabled for both clients: after node A dies it is
      // guaranteed to be among the hop candidates, and a garlic one-shot
      // over a dead hop is silently lost (T41 — sender-side hop resilience
      // is its own task; in the app the R-ACK-timeout requeue papers over
      // it). This suite proves the T21 healing chain, so sends go direct.
      final aliceKeys = await KeyPair.generate();
      alice = RedPandaLightClient(
        protocol24: testProtocol24,
        testRootJson: testRootJson,
        selfNodeId: NodeId.fromPublicKey(aliceKeys),
        selfKeys: aliceKeys,
        seeds: [nodeB],
        relayHops: false,
      );
      await useMemoryCryptoStore(alice);
      final bobKeys = await KeyPair.generate();
      bob = RedPandaLightClient(
        protocol24: testProtocol24,
        testRootJson: testRootJson,
        selfNodeId: NodeId.fromPublicKey(bobKeys),
        selfKeys: bobKeys,
        seeds: [nodeA],
        relayHops: false,
      );
      await useMemoryCryptoStore(bob);
    });

    tearDown(() async {
      // Stop the nodes in `finally`: if setUp failed before the clients were
      // assigned, disconnect throws and the started nodes would leak.
      try {
        await alice.disconnect();
        await bob.disconnect();
      } finally {
        await stopNodes([launcherA, launcherB]);
      }
    });

    test('channel heals itself when the mailbox host node dies', () async {
      // Alice's first send goes through node B, which has to look up Bob's
      // mailbox host in the DHT. A node asks only peers it has been linked to
      // for 10 s (redpandaj `Peer.isIntegrated`); a lookup before that finds
      // nothing and parks the deposit for 15 s. A time bound, because the
      // node does not report when a link gets there.
      await waitForNodeMesh([launcherA, launcherB]);
      final sinceMesh = Stopwatch()..start();

      await bob.connect();
      expect(await waitForEncryption(bob), isTrue);
      await alice.connect();
      expect(await waitForEncryption(alice), isTrue);

      // Bob registers while node A is his only verified peer, Alice while
      // node B is hers — this pins the mailbox hosts deterministically.
      final channel = await Channel.generate('T21 Failover');
      final bobOH = await bob.registerOutboundHandle(channelId: channel.id);
      expect(bobOH.serverEndpoint, nodeA);
      final aliceOH = await alice.registerOutboundHandle(channelId: channel.id);
      expect(aliceOH.serverEndpoint, nodeB);

      alice.addChannelKeys(
        channel.id,
        channel.encryptionKey,
        counterpartOhId: bobOH.ohId,
        counterpartOhSet: contactSet(bobOH),
        counterpartOhEndpoint: nodeA,
        isChannelCreator: true,
      );
      bob.addChannelKeys(
        channel.id,
        channel.encryptionKey,
        counterpartOhId: aliceOH.ohId,
        counterpartOhSet: contactSet(aliceOH),
        counterpartOhEndpoint: nodeB,
        isChannelCreator: false,
      );

      // Bob additionally connects to node B — the reachable alternative his
      // failover will use.
      await bob.addPeer(nodeB);
      await waitFor(
        () => bob.activePeerAddresses.contains(nodeB),
        timeout: const Duration(seconds: 60),
        interval: const Duration(milliseconds: 50),
        description: 'Bob connected to the alternative node $nodeB',
      );

      final bobInbox = DeliveryCollector(bob);
      addTearDown(bobInbox.cancel);

      final untilIntegrated = const Duration(seconds: 10) - sinceMesh.elapsed;
      if (untilIntegrated > Duration.zero) {
        await Future.delayed(untilIntegrated);
      }

      // Sanity: the channel works while node A is alive.
      const before = 'before failover';
      String? beforeId;
      for (var attempt = 0; attempt < 6; attempt++) {
        beforeId = await alice.sendMessage(
          channel.id,
          MessageBody(text: before),
          messageId: beforeId,
        );
        await bobInbox.waitUntil(
          (m) => m.any((x) => x.body.text == before),
          timeout: const Duration(seconds: 12),
        );
        if (bobInbox.messages.any((x) => x.body.text == before)) break;
      }
      expect(bobInbox.messages.map((m) => m.body.text), contains(before));

      // ── Node A dies. ─────────────────────────────────────────────────
      // Bob may hold a mailbox on node B already, and Alice may hear of it
      // only now. The replacement is the handle that is new from here on.
      final earlier = {
        for (final oh in bob.registeredOutboundHandles) oh.ohId.join(','),
      };
      final replacements = <OHRegistration>[];
      final replacementSub = bob.stateUpdates.of<OwnOhSetUpdate>().listen(
        (u) => replacements.addAll(
          u.handles.where((oh) => !earlier.contains(oh.ohId.join(','))),
        ),
      );
      addTearDown(replacementSub.cancel);
      final counterpartOhMoves = <CounterpartOhUpdate>[];
      final counterpartOhSub = alice.stateUpdates
          .of<CounterpartOhUpdate>()
          .listen(counterpartOhMoves.add);
      addTearDown(counterpartOhSub.cancel);

      // Killed, so that its sockets close at once: an orderly stop leaves
      // them open for a moment without answering on them.
      await launcherA.kill();
      // Let Bob notice the dead connection first, so fetches fail fast
      // (host-not-connected) instead of first riding a 10 s timeout each.
      await waitFor(
        () => !bob.activePeerAddresses.contains(nodeA),
        interval: const Duration(milliseconds: 50),
        description: 'Bob dropped the connection to the dead node $nodeA',
      );

      // Drive fetch cycles explicitly (the production poll does the same,
      // just on its 5–30 s cadence — the E2E should not wait minutes).
      final failoverDeadline = DateTime.now().add(const Duration(seconds: 90));
      while (replacements.isEmpty) {
        if (DateTime.now().isAfter(failoverDeadline)) {
          fail('Bob never failed over to the alternative node');
        }
        await bob.fetchMessages(bobOH);
        await Future.delayed(const Duration(milliseconds: 100));
      }

      final replacement = replacements.first;
      expect(
        replacement.serverEndpoint,
        nodeB,
        reason: 'the replacement mailbox must live on the surviving node',
      );
      expect(replacement.channelId, channel.id);

      // Alice learns the new mailbox in-band over her healthy mailbox.
      bool carriesReplacement(CounterpartOhUpdate update) =>
          update.channelId == channel.id &&
          update.descriptors.any(
            (d) =>
                d.serverEndpoint == nodeB &&
                d.handleId.join(',') == replacement.ohId.join(','),
          );
      await waitFor(
        () => counterpartOhMoves.any(carriesReplacement),
        timeout: const Duration(seconds: 90),
        interval: const Duration(milliseconds: 100),
        description:
            'Alice received the in-band oh_update with the replacement',
      );

      // Alice's next send reaches Bob via his NEW mailbox on node B.
      const after = 'after failover';
      String? afterId;
      for (var attempt = 0; attempt < 6; attempt++) {
        afterId = await alice.sendMessage(
          channel.id,
          MessageBody(text: after),
          messageId: afterId,
        );
        await bobInbox.waitUntil(
          (m) => m.any((x) => x.body.text == after),
          timeout: const Duration(seconds: 15),
        );
        if (bobInbox.messages.any((x) => x.body.text == after)) break;
      }
      expect(
        bobInbox.messages.map((m) => m.body.text),
        contains(after),
        reason: 'the channel must heal over the surviving node',
      );
    }, skip: jarAvailable ? null : 'RedPanda JAR not found');
  });
}
