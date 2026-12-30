@Tags(['e2e'])
@Retry(2)
@Timeout(Duration(minutes: 10))
library;

import 'package:redpanda_light_client/src/domain/message_body.dart';
import 'dart:async';

import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/diagnostics/diag_catalogue.dart';
import 'package:redpanda_light_client/src/diagnostics/rp_diag.dart';
import 'package:redpanda_light_client/src/domain/channel.dart';
import 'package:redpanda_light_client/src/domain/counterpart_oh_update.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import '../helpers/memory_crypto_store.dart';
import '../helpers/protocol24_env.dart';
import '../helpers/wait_for.dart';
import 'redpanda_node_launcher.dart';
import 'test_helpers.dart';

/// T42 acceptance, end to end against the reference JAR: with TWO of Bob's own
/// mailboxes on disjoint nodes, a dead OH-host node no longer stalls delivery —
/// Alice's send fans out to both mailboxes and the copy on the surviving node
/// arrives WITHOUT waiting for a T21 failover cycle.
///
/// Topology: three local nodes seeded with each other (isolated from the
/// public testnet via REDPANDA_KNOWN_NODES). Bob's first mailbox lives on
/// node A, his redundant one (via [RedPandaLightClient.ensureOhRedundancy]) on
/// node B, the third of the k=3 set on node C; Alice's mailbox is on node C. Bob announces the whole set to Alice as an
/// in-band `oh_update` JSON array. Node A is then killed:
///
///  1. Alice already knows Bob's whole mailbox set, so her next send deposits
///     into all of them in parallel — the copy for node B lands immediately.
///  2. Bob fetches it over his production poll loop from the node-B mailbox
///     (checked in the raw fetch items, as node C could deliver it too).
///
/// No failover, no oh_update round-trip, no multi-cycle wait is needed for the
/// message to get through.
void main() async {
  final jarAvailable = e2eJarAvailable();

  const portA = 20621; // Bob's first mailbox host — killed mid-test
  const portB = 20622; // Bob's redundant mailbox host — stays alive
  const portC = 20623; // Alice's mailbox host
  const nodeA = '127.0.0.1:$portA';
  const nodeB = '127.0.0.1:$portB';
  const nodeC = '127.0.0.1:$portC';

  group('E2E T42: multi-OH redundancy survives a dead OH host', () {
    late RedPandaNodeLauncher launcherA;
    late RedPandaNodeLauncher launcherB;
    late RedPandaNodeLauncher launcherC;
    late RedPandaLightClient alice;
    late RedPandaLightClient bob;

    setUp(() async {
      launcherA = RedPandaNodeLauncher(port: portA, seeds: [nodeB, nodeC]);
      launcherB = RedPandaNodeLauncher(port: portB, seeds: [nodeA, nodeC]);
      launcherC = RedPandaNodeLauncher(port: portC, seeds: [nodeA, nodeB]);
      await startNodes([launcherA, launcherB, launcherC]);

      // Sends go direct (no garlic): the redundancy set is exercised exactly
      // when a host may be dead, and a garlic one-shot over a possibly-dead
      // hop can silently drop the message (T41). The multi-deposit path is
      // direct anyway; disabling hops keeps the single-OH warm-up direct too.
      final aliceKeys = await KeyPair.generate();
      alice = RedPandaLightClient(
        protocol24: testProtocol24,
        testRootJson: testRootJson,
        selfNodeId: NodeId.fromPublicKey(aliceKeys),
        selfKeys: aliceKeys,
        seeds: [nodeC],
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
        await stopNodes([launcherA, launcherB, launcherC]);
      }
    });

    Future<void> waitConnected(RedPandaLightClient c, String endpoint) =>
        waitFor(
          () => c.activePeerAddresses.contains(endpoint),
          timeout: const Duration(seconds: 60),
          interval: const Duration(milliseconds: 50),
          description: 'client connected to $endpoint',
        );

    test('delivery over the second OH when the first OH host dies', () async {
      // Bob's announce and Alice's sends reach a mailbox on another node,
      // which the forwarding node has to look up in the DHT. A node asks only
      // peers it has been linked to for 10 s (redpandaj `Peer.isIntegrated`);
      // a lookup before that finds nothing and parks the deposit for 15 s. A
      // time bound, because the node does not report when a link gets there.
      await waitForNodeMesh([launcherA, launcherB, launcherC]);
      final sinceMesh = Stopwatch()..start();

      await bob.connect();
      expect(await waitForEncryption(bob), isTrue);
      await alice.connect();
      expect(await waitForEncryption(alice), isTrue);

      // Bob's FIRST mailbox pins to node A (his only verified peer here).
      final channel = await Channel.generate('T42 Multi-OH');
      final bobOH1 = await bob.registerOutboundHandle(channelId: channel.id);
      expect(bobOH1.serverEndpoint, nodeA);
      // Alice's mailbox pins to node C.
      final aliceOH = await alice.registerOutboundHandle(channelId: channel.id);
      expect(aliceOH.serverEndpoint, nodeC);

      alice.addChannelKeys(
        channel.id,
        channel.encryptionKey,
        counterpartOhId: bobOH1.ohId,
        counterpartOhSet: contactSet(bobOH1),
        counterpartOhEndpoint: nodeA,
        isChannelCreator: true,
      );
      bob.addChannelKeys(
        channel.id,
        channel.encryptionKey,
        counterpartOhId: aliceOH.ohId,
        counterpartOhSet: contactSet(aliceOH),
        counterpartOhEndpoint: nodeC,
        isChannelCreator: false,
      );

      // Bob connects to node B — where his redundant mailbox will live — and
      // Alice connects to A and B so her fan-out can reach both of Bob's
      // mailboxes (through the node hosting each).
      await bob.addPeer(nodeB);
      await waitConnected(bob, nodeB);
      await alice.addPeer(nodeA);
      await alice.addPeer(nodeB);
      await waitConnected(alice, nodeA);
      await waitConnected(alice, nodeB);

      // Alice learns Bob's full mailbox set in-band.
      final counterpartOhMoves = <CounterpartOhUpdate>[];
      final counterpartOhSub = alice.stateUpdates
          .of<CounterpartOhUpdate>()
          .listen(counterpartOhMoves.add);
      addTearDown(counterpartOhSub.cancel);

      final untilIntegrated = const Duration(seconds: 10) - sinceMesh.elapsed;
      if (untilIntegrated > Duration.zero) {
        await Future.delayed(untilIntegrated);
      }

      // Bob tops up to the full k=3 target and announces the set. All three
      // nodes are seeded with each other, so Bob reaches every one of them
      // and the top-up finds a disjoint host for each mailbox.
      await bob.ensureOhRedundancy(channel.id);
      final bobOwnOhs = bob.registeredOutboundHandles
          .where((oh) => oh.channelId == channel.id)
          .toList();
      expect(
        bobOwnOhs.length,
        RedPandaLightClient.ohRedundancy,
        reason: 'Bob must hold the full k=3 set of own mailboxes',
      );
      final bobEndpoints = bobOwnOhs.map((oh) => oh.serverEndpoint).toSet();
      expect(
        bobEndpoints.length,
        bobOwnOhs.length,
        reason: 'no two of Bob\'s mailboxes may share a host node',
      );
      // The scenario below kills node A, so the set must span A and B — the
      // third mailbox lands on C and is incidental to the failover check.
      expect(bobEndpoints, containsAll(<String>{nodeA, nodeB}));

      await waitFor(
        () =>
            counterpartOhMoves.isNotEmpty &&
            counterpartOhMoves.last.descriptors.length >= 2,
        timeout: const Duration(seconds: 90),
        interval: const Duration(milliseconds: 100),
        description: 'Alice received the two-mailbox oh_update',
      );
      expect(
        counterpartOhMoves.last.descriptors
            .map((d) => d.serverEndpoint)
            .toSet(),
        containsAll(<String>{nodeA, nodeB}),
      );

      final bobInbox = DeliveryCollector(bob);
      addTearDown(bobInbox.cancel);

      // Sanity: the channel works while all nodes are alive.
      const before = 'before the node dies';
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

      // ── Node A dies (Bob's FIRST mailbox host). ──────────────────────
      // Killed, so that its sockets close at once: an orderly stop leaves
      // them open for a moment without answering on them.
      await launcherA.kill();
      // Send only once both clients know the node is gone.
      await waitFor(
        () =>
            !alice.activePeerAddresses.contains(nodeA) &&
            !bob.activePeerAddresses.contains(nodeA),
        interval: const Duration(milliseconds: 50),
        message: () =>
            'the dead node $nodeA is still an active peer of '
            'alice=${alice.activePeerAddresses} bob=${bob.activePeerAddresses}',
      );

      // Alice's next send fans out to all of Bob's mailboxes. The copy for
      // node A is lost; the copies for B and C land. C is normally also
      // Alice's own node, so the message can reach Bob without B. To show the
      // second OH works, wait until Bob's poll fetched the copy in B's
      // mailbox. Every mailbox gets the same bytes and the client accepts
      // whichever copy it fetches first; the other one is dropped as a
      // duplicate without a message id. So match the copy by its item hash.
      // This must succeed WITHOUT a failover.
      // One send only: a re-send could be rescued by a failover.
      final events = <DiagEvent>[];
      RpDiag.sink = events.add;
      RpDiag.setEnabled(true);
      addTearDown(() {
        RpDiag.setEnabled(false);
        RpDiag.sink = null;
      });
      String hex(List<int> bytes) =>
          bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
      final bobMailboxes = bobOwnOhs.map((oh) => hex(oh.ohId)).toSet();
      final mailboxB = hex(
        bobOwnOhs.firstWhere((oh) => oh.serverEndpoint == nodeB).ohId,
      );
      const after = 'after the node dies';
      // Measured from before the send: a send that stalls on the dead host
      // before it reaches node B must fail too.
      final sinceSend = Stopwatch()..start();
      final afterId = await alice.sendMessage(
        channel.id,
        MessageBody(text: after),
      );
      expect(
        sinceSend.elapsed,
        lessThan(const Duration(seconds: 5)),
        reason: 'the fan-out must not wait for the dead host',
      );
      bool copyInB() {
        final accepted = events.where(
          (e) =>
              e.name == DiagEvt.fetchItem &&
              bobMailboxes.contains(e.attrs[DiagKey.mailbox]) &&
              e.attrs[DiagKey.msg] == afterId,
        );
        if (accepted.isEmpty) return false;
        final hash = accepted.first.attrs[DiagKey.itemHash];
        return events.any(
          (e) =>
              e.name == DiagEvt.fetchItem &&
              e.attrs[DiagKey.mailbox] == mailboxB &&
              e.attrs[DiagKey.itemHash] == hash,
        );
      }

      await waitFor(
        copyInB,
        timeout: const Duration(seconds: 40),
        interval: const Duration(milliseconds: 100),
        message: () => 'Bob did not fetch the copy from the mailbox on node B',
      );
      print('copy from node B after ${sinceSend.elapsedMilliseconds} ms');
      // Above the 15 s a node may park a deposit.
      expect(
        sinceSend.elapsed,
        lessThan(const Duration(seconds: 25)),
        reason: 'the copy for node B must not be held up by the dead host',
      );
      // The fetch item is recorded before the message is handed over.
      await bobInbox.waitUntil(
        (m) => m.any((x) => x.body.text == after),
        timeout: const Duration(seconds: 10),
      );
      expect(
        bobInbox.messages.map((m) => m.body.text),
        contains(after),
        reason: 'the message must be delivered to Bob',
      );
    }, skip: jarAvailable ? null : 'RedPanda JAR not found');
  });
}
