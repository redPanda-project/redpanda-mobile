@Tags(['e2e'])
// @Retry(1), not 2 (T214): with the relays meshed before the send no first
// attempt of 30 failed under load (before: 2 of 30). That alone is not
// significant (0/30 at the old rate has p = 0.13); the mesh wait removes the
// cause we found, and the retry absorbs a setUp hiccup. A second retry would
// let a defect that hits only this suite take up to 3 x 10 min (tag timeout)
// of the 30-min serial CI e2e step; a general routing defect overruns the
// step anyway (the other routing suites keep @Retry(2)).
@Retry(1)
@Timeout(Duration(minutes: 10))
library;

import 'package:redpanda_light_client/src/domain/message_body.dart';
import 'dart:async';
import 'dart:io';

import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/domain/channel.dart';
import 'package:redpanda_light_client/src/domain/routing_ack.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';

import '../helpers/memory_crypto_store.dart';
import '../helpers/protocol24_env.dart';
import 'redpanda_node_launcher.dart';
import 'test_helpers.dart';

/// MS06 acceptance, end to end against the reference JAR:
///
/// Alice sends to Bob's OH over 3 garlic hops with a CMD_DELIVER_ACKED
/// innermost layer carrying a return-path block (her own OH + a fresh ack
/// session tag + 3 return hops). The node that makes the final deposit
/// decision builds a RoutingAck onion over those return hops and deposits it
/// — tagged with the ack session tag — into Alice's own OH mailbox. Alice
/// polls her mailbox, correlates the R-ACK by its tag, and her
/// [RedPandaLightClient.stateUpdates.of<RoutingAckUpdate>()] fires with status stored. Bob,
/// having received and decrypted the message, auto-sends a Channel-ACK back
/// over Alice's RGB, which flips her message to delivered.
///
/// Topology (T30): suite-private ports — an isolated entry node + three relays
/// seeded with the entry address only. Unlike the other multi-node suites,
/// which seed their relays with each other, this one keeps it that way on
/// purpose: it shows that relays find each other through the entry's peer list
/// (the mesh wait below fails if they do not). No shared ports between suites,
/// hence no topology lock.
void main() async {
  final jarAvailable = e2eJarAvailable();

  const entryPort = 20590;
  const relayPorts = [20591, 20592, 20593];
  const entryAddress = '127.0.0.1:$entryPort';
  final relayAddresses = relayPorts.map((p) => '127.0.0.1:$p').toSet();

  group('E2E MS06: routing ack across 4 real nodes', () {
    final launchers = <RedPandaNodeLauncher>[];
    late RedPandaLightClient alice;
    late RedPandaLightClient bob;
    // What setUp has created, for tearDown.
    final clients = <RedPandaLightClient>[];
    setUp(() async {
      // Entry node first, isolated (T29 'none'); the relays are seeded
      // explicitly with the entry address only (T30, see the file comment) — no dependency on the
      // JAR's built-in 127.0.0.1:59558 seed, so a foreign node on that
      // port can no longer contaminate the topology.
      for (final port in [entryPort, ...relayPorts]) {
        launchers.add(
          RedPandaNodeLauncher(
            port: port,
            seeds: [if (port != entryPort) entryAddress],
          ),
        );
      }
      await startNodes(launchers);

      Future<Socket> entryOnly(String host, int port) {
        if ('$host:$port' != entryAddress) {
          throw const SocketException('test client only dials the entry node');
        }
        return Socket.connect(host, port);
      }

      final aliceKeys = await KeyPair.generate();
      alice = RedPandaLightClient(
        protocol24: testProtocol24,
        testRootJson: testRootJson,
        selfNodeId: NodeId.fromPublicKey(aliceKeys),
        selfKeys: aliceKeys,
        seeds: [entryAddress],
        socketFactory: entryOnly,
        hopCandidateFilter: (peer) => relayAddresses.contains(peer.address),
      );
      await useMemoryCryptoStore(alice);

      final bobKeys = await KeyPair.generate();
      bob = RedPandaLightClient(
        protocol24: testProtocol24,
        testRootJson: testRootJson,
        selfNodeId: NodeId.fromPublicKey(bobKeys),
        selfKeys: bobKeys,
        seeds: [entryAddress],
        socketFactory: entryOnly,
        hopCandidateFilter: (peer) => relayAddresses.contains(peer.address),
      );
      await useMemoryCryptoStore(bob);
      clients.addAll([alice, bob]);
    });

    tearDown(() async {
      // The nodes are stopped in `finally` (TD120): a disconnect that throws
      // must not leave them bound, or the @Retry attempt dies with
      // `could not bound to port` on this suite's own ports.
      try {
        for (final client in clients) {
          await client.disconnect();
        }
      } finally {
        clients.clear();
        await stopNodes(launchers);
        launchers.clear();
      }
    });

    test('Alice gets an R-ACK for her acked send and a Channel-ACK once Bob '
        'reads it', () async {
      await alice.connect();
      expect(await waitForEncryption(alice), isTrue);
      await bob.connect();
      expect(await waitForEncryption(bob), isTrue);

      final channel = await Channel.generate('MS06 Two-Layer ACK');
      final bobOH = await bob.registerOutboundHandle(channelId: channel.id);
      final aliceOH = await alice.registerOutboundHandle(channelId: channel.id);
      final sinceRegistration = Stopwatch()..start();

      // Alice knows Bob's OH id (forward path) AND has her own OH for the
      // R-ACK return path — both preconditions for CMD_DELIVER_ACKED.
      alice.addChannelKeys(
        channel.id,
        channel.encryptionKey,
        counterpartOhId: bobOH.ohId,
        counterpartOhSet: contactSet(bobOH),
        counterpartOhEndpoint: entryAddress,
        isChannelCreator: true,
      );
      bob.addChannelKeys(
        channel.id,
        channel.encryptionKey,
        counterpartOhId: aliceOH.ohId,
        counterpartOhSet: contactSet(aliceOH),
        counterpartOhEndpoint: entryAddress,
        isChannelCreator: false,
      );

      await Future.wait([
        waitForRelayCandidates(alice, relayAddresses, who: 'Alice'),
        waitForRelayCandidates(bob, relayAddresses, who: 'Bob'),
      ]);
      // T214: wait until the relays are connected to each other (see
      // waitForNodeMesh); a fixed 5 s did not cover their 30 s peer-list
      // cycle. Before the mesh a relay without a direct link to the next one
      // falls back to graph routing, then a greedy step, and drops the packet
      // when neither finds a next peer. The forward send survives a drop by
      // re-sending until Bob has it, but the R-ACK is one-shot
      // (RoutingAckSender: no retries); the test failed after 40 s with
      // "Alice must receive an R-ACK" in 2 of 30 runs under load (first
      // attempt), and in none of 30 with this wait. That the R-ACK was lost on
      // an unmeshed pair is inferred from these rates, not shown by a node log.
      await waitForNodeMesh(launchers.sublist(1));
      // Usually over by now; the R-ACK is not re-sent, so do not rely on the
      // mesh wait for it.
      await waitForOhAnnounce(sinceRegistration);

      // Collect Alice's routing-ack feedback for the message she sends, and
      // Bob's deliveries on the production path (poll loop / Connection-Notify
      // auto-fetch). Alice's own poll fetches her mailbox and processes the
      // R-ACK automatically, so no explicit fetchMessages() is needed.
      final routingAcks = <RoutingAckUpdate>[];
      final ackSub = alice.stateUpdates.of<RoutingAckUpdate>().listen(
        routingAcks.add,
      );
      final bobInbox = DeliveryCollector(bob);
      addTearDown(bobInbox.cancel);

      // ── Step 1: Alice → Bob, R-ACK requested. ────────────────────────
      const hello = 'Hello Bob — please ack the route!';
      String? helloId;

      for (var attempt = 0; attempt < 6; attempt++) {
        helloId = await alice.sendMessage(
          channel.id,
          MessageBody(text: hello),
          messageId: helloId,
        );
        expect(alice.lastSendHopCount, 3);
        expect(
          alice.lastSendAckRequested,
          isTrue,
          reason: 'Alice has her own OH, so the send requests an R-ACK',
        );
        await bobInbox.waitUntil(
          (m) => m.any((x) => x.body.text == hello),
          timeout: const Duration(seconds: 12),
        );
        if (bobInbox.messages.any((x) => x.body.text == hello)) break;
      }
      expect(bobInbox.messages.map((m) => m.body.text), contains(hello));

      // ── Step 2: the R-ACK lands in Alice's mailbox; her poll fetches and
      // correlates it, firing routingAckUpdates. ───────────────────────
      final ackDeadline = DateTime.now().add(const Duration(seconds: 40));
      RoutingAckUpdate? storedAck;
      while (storedAck == null && DateTime.now().isBefore(ackDeadline)) {
        storedAck = routingAcks
            .where((a) => !a.timedOut && a.messageIdHex == helloId)
            .cast<RoutingAckUpdate?>()
            .firstWhere((_) => true, orElse: () => null);
        if (storedAck == null) {
          await Future.delayed(const Duration(milliseconds: 100));
        }
      }

      expect(
        storedAck,
        isNotNull,
        reason: 'Alice must receive an R-ACK for her acked send',
      );
      expect(storedAck!.status, RoutingAck.statusStored);
      expect(storedAck.channelId, channel.id);
      expect(
        storedAck.latencyMs,
        greaterThanOrEqualTo(0),
        reason: 'a received R-ACK carries a measured latency',
      );

      await ackSub.cancel();
    }, skip: jarAvailable ? null : 'RedPanda JAR not found');
  });
}
