@Tags(['e2e'])
@Retry(2)
@Timeout(Duration(minutes: 8))
library;

import 'package:redpanda_light_client/src/domain/message_body.dart';
import 'dart:async';
import 'dart:io';

import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/domain/channel.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';

import '../helpers/memory_crypto_store.dart';
import '../helpers/protocol24_env.dart';
import 'redpanda_node_launcher.dart';
import 'test_helpers.dart';

/// MS04 acceptance, end to end against the reference JAR:
///
/// Alice builds a 3-layer Flaschenpost v2 garlic packet and submits it to her
/// connected node. Three local relay nodes peel exactly their own layer and
/// forward the rebuilt 2048-byte packet; the last relay deposits the payload
/// into Bob's OH mailbox (MS02b fallback forwarding, since the OH lives on
/// Alice's/Bob's entry node). Bob fetches and decrypts the message.
///
/// Topology (T30, T238): suite-private ports — the isolated entry node plus
/// three relays, each seeded with the entry and the relays started before it,
/// and the test waits until all nodes are connected pairwise. That relays find
/// each other through the entry's peer list is covered by the MS06 E2E.
/// No suite shares ports anymore, so there is no topology lock.
void main() async {
  final jarAvailable = e2eJarAvailable();

  const entryPort = 20570;
  const relayPorts = [20571, 20572, 20573];
  const entryAddress = '127.0.0.1:$entryPort';
  final relayAddresses = relayPorts.map((p) => '127.0.0.1:$p').toSet();

  group('E2E MS04: multi-hop garlic delivery across 4 real nodes', () {
    final launchers = <RedPandaNodeLauncher>[];
    late RedPandaLightClient alice;
    late RedPandaLightClient bob;
    // What setUp has created, for tearDown.
    final clients = <RedPandaLightClient>[];
    setUp(() async {
      // Entry node first, isolated (T29 'none'); every relay is seeded
      // explicitly with the entry and the relays started before it (T30,
      // T238), so all pairs connect at boot — and nothing depends on the
      // JAR's built-in 127.0.0.1:59558 seed, so a foreign node on that
      // port can no longer contaminate the topology.
      final ports = [entryPort, ...relayPorts];
      for (var i = 0; i < ports.length; i++) {
        launchers.add(
          RedPandaNodeLauncher(
            port: ports[i],
            seeds: [for (final port in ports.take(i)) '127.0.0.1:$port'],
          ),
        );
      }
      await startNodes(launchers);
      // Without a direct link to the next hop a relay can drop the packet.
      await waitForNodeMesh(launchers);

      // Both clients talk only to the entry node: Alice's relay candidates
      // must stay *known peers*, not connections (deterministic submission
      // path), and the hop candidate filter pins the three local relays so
      // discovered public-internet nodes never become hops in this test.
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

    test('Alice sends over 3 garlic hops; Bob receives the message', () async {
      await alice.connect();
      expect(await waitForEncryption(alice), isTrue);
      await bob.connect();
      expect(await waitForEncryption(bob), isTrue);

      final channel = await Channel.generate('MS04 Garlic');
      final bobOH = await bob.registerOutboundHandle(channelId: channel.id);
      final sinceRegistration = Stopwatch()..start();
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
        isChannelCreator: false,
      );

      await waitForRelayCandidates(alice, relayAddresses, who: 'Alice');
      await waitForOhAnnounce(sinceRegistration);

      // Garlic delivery is fire-and-forget (no R-ACK before MS06), so the
      // test mirrors the MS02 retry queue: re-send the SAME logical
      // message id until Bob's poll (Connection-Notify auto-fetch) sees it.
      // Every attempt picks fresh hops, so a single struggling relay cannot
      // fail the test.
      const content = 'Multi-hop garlic hello!';
      String? messageId;
      final received = DeliveryCollector(bob);
      addTearDown(received.cancel);

      for (var attempt = 0; attempt < 6; attempt++) {
        messageId = await alice.sendMessage(
          channel.id,
          MessageBody(text: content),
          messageId: messageId,
        );
        expect(
          alice.lastSendHopCount,
          equals(3),
          reason: 'the message must travel the full 3-hop garlic path',
        );
        await received.waitUntil(
          (m) => m.any((x) => x.body.text == content),
          timeout: const Duration(seconds: 12),
        );
        if (received.messages.any((x) => x.body.text == content)) break;
      }

      expect(
        received.messages.map((m) => m.body.text),
        contains(content),
        reason: 'the garlic-routed message must reach Bob\'s OH mailbox',
      );
      expect(
        received.messages.firstWhere((m) => m.body.text == content).id,
        equals(messageId),
      );
    }, skip: jarAvailable ? null : 'RedPanda JAR not found');
  });
}
