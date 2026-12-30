/// The channel rendezvous record of protocol 24 against real nodes: published
/// by one client, found by the other, also after both have switched from
/// protocol 23. Skipped for a JAR without the formats (see
/// `protocol24FormatsSkip`).
@Tags(['e2e'])
@Timeout(Duration(minutes: 12))
library;

import 'package:redpanda_light_client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/client/rendezvous_timing.dart';
import 'package:test/test.dart';

import '../helpers/memory_crypto_store.dart';
import '../helpers/policy_vectors.dart';
import '../helpers/wait_for.dart';
import 'redpanda_node_launcher.dart';
import 'test_helpers.dart';

/// What the app keeps of a chat for one participant.
class _Kept {
  _Kept(this.keys, {required this.isCreator});

  final KeyPair keys;
  final bool isCreator;
  late OHRegistration own;
  OHDescriptor? contact;
  String? ratchetState;
  GarlicSessionUpdate? garlic;
}

void main() async {
  const nodePorts = [20290, 20291, 20292];
  final skip = e2eJarAvailable()
      ? await protocol24FormatsSkip(port: 20293, testRootJson: testnetRootJson)
      : 'no backend JAR';

  group('protocol 24 rendezvous against nodes', () {
    final nodes = <RedPandaNodeLauncher>[];
    final clients = <RedPandaLightClient>[];

    Future<void> stop() async {
      for (final client in clients) {
        await client.disconnect();
      }
      clients.clear();
      await stopNodes(nodes);
      nodes.clear();
    }

    tearDown(stop);

    Future<void> network({required bool protocol24}) async {
      for (final port in nodePorts) {
        nodes.add(
          RedPandaNodeLauncher(
            port: port,
            seeds: [
              for (final earlier in nodePorts.takeWhile((p) => p != port))
                '127.0.0.1:$earlier',
            ],
            protocol24: protocol24,
            testRootJson: testnetRootJson,
          ),
        );
      }
      await startNodes(nodes);
      await waitForNodeMesh(nodes);
      // a node stores to a peer only once it has been linked to it for 2 s
      // (redpandaj `Peer.INTEGRATION_DELAY_MS`), and reports nothing when it is
      await Future<void>.delayed(const Duration(seconds: 5));
    }

    /// A client at the node of [port] that knows the others as relays.
    Future<RedPandaLightClient> client(
      KeyPair keys,
      int port, {
      required bool protocol24,
    }) async {
      final client = RedPandaLightClient(
        selfNodeId: NodeId.fromPublicKey(keys),
        selfKeys: keys,
        seeds: ['127.0.0.1:$port'],
        protocol24: protocol24,
        testRootJson: testnetRootJson,
        // no side writes before it has read, and both go on asking; after the
        // switch the dense first steps are left out, which leaves about 108 s
        rendezvousTiming: RendezvousTiming(
          pairingLookupDelays: List.filled(40, const Duration(seconds: 3)),
        ),
      );
      clients.add(client);
      await useMemoryCryptoStore(client);
      await client.connect();
      expect(await waitForEncryption(client), isTrue);
      for (final other in nodePorts) {
        if (other != port) await client.addPeer('127.0.0.1:$other');
      }
      final relays = {for (final p in nodePorts) '127.0.0.1:$p'};
      await waitForRelayCandidates(client, relays, who: 'the client');
      await waitFor(
        () => client.activePeerAddresses.containsAll(relays),
        timeout: const Duration(seconds: 60),
        description: 'links to all nodes',
      );
      return client;
    }

    bool knows(
      RedPandaLightClient who,
      Channel channel,
      List<OHRegistration> mailboxes,
    ) => who
        .counterpartOhIds(channel.id)
        .any((id) => mailboxes.any((m) => m.ohId.join(',') == id.join(',')));

    Future<void> expectDelivery(
      RedPandaLightClient from,
      RedPandaLightClient to,
      Channel channel,
      String text,
    ) async {
      final inbox = DeliveryCollector(to);
      addTearDown(inbox.cancel);
      String? id;
      for (var attempt = 0; attempt < 8; attempt++) {
        id = await from.sendMessage(
          channel.id,
          MessageBody(text: text),
          messageId: id,
        );
        await inbox.waitUntil(
          (m) => m.any((x) => x.body.text == text),
          timeout: const Duration(seconds: 12),
        );
        if (inbox.messages.any((x) => x.body.text == text)) break;
      }
      expect(inbox.messages.map((m) => m.body.text), contains(text));
    }

    test('a record published by one client is found by another', () async {
      await network(protocol24: true);
      final channel = await Channel.generate('protocol 24 rendezvous');
      final alice = await client(
        await KeyPair.generate(),
        nodePorts[0],
        protocol24: true,
      );
      alice.addChannelKeys(
        channel.id,
        channel.encryptionKey,
        channelSecret: channel.channelSecret,
        isChannelCreator: true,
      );
      final aliceOh = await registerConfirmed(alice, channelId: channel.id);
      final bob = await client(
        await KeyPair.generate(),
        nodePorts[2],
        protocol24: true,
      );
      bob.addChannelKeys(
        channel.id,
        channel.encryptionKey,
        channelSecret: channel.channelSecret,
        isChannelCreator: false,
      );
      await registerConfirmed(bob, channelId: channel.id);
      await waitFor(
        () => knows(bob, channel, [aliceOh]),
        timeout: const Duration(seconds: 120),
        description: 'the mailbox of the creator from the record',
      );
      await expectDelivery(bob, alice, channel, 'found you');
    });

    test('a chat of protocol 23 is found again on 24', () async {
      final channel = await Channel.generate('protocol 24 rendezvous');
      final sides = [
        _Kept(await KeyPair.generate(), isCreator: true),
        _Kept(await KeyPair.generate(), isCreator: false),
      ];
      final ports = [nodePorts[0], nodePorts[2]];

      void open(RedPandaLightClient on, _Kept kept) {
        final contact = kept.contact;
        on.addChannelKeys(
          channel.id,
          channel.encryptionKey,
          channelSecret: channel.channelSecret,
          isChannelCreator: kept.isCreator,
          counterpartOhId: contact?.handleId,
          counterpartOhEndpoint: contact?.serverEndpoint,
          counterpartOhSet: contact == null ? null : [contact],
          ratchetState: kept.ratchetState,
          sessionTags: kept.garlic?.sessionTags,
          pendingRgbHex: kept.garlic?.pendingRgbHex,
        );
      }

      await network(protocol24: false);
      final before = <RedPandaLightClient>[];
      for (final (i, kept) in sides.indexed) {
        final on = await client(kept.keys, ports[i], protocol24: false);
        final sub = on.stateUpdates.listen((update) {
          if (update is RatchetStateUpdate) {
            kept.ratchetState = update.stateJson;
          }
          if (update is GarlicSessionUpdate) kept.garlic = update;
        });
        addTearDown(sub.cancel);
        kept.own = await registerConfirmed(on, channelId: channel.id);
        before.add(on);
      }
      final registered = Stopwatch()..start();
      for (final (i, kept) in sides.indexed) {
        final theirs = sides[1 - i].own;
        kept.contact = OHDescriptor(
          serverEndpoint: theirs.serverEndpoint!,
          handleId: theirs.ohId,
          authPublicKey: theirs.keypair.publicKeyBytes,
        );
        open(before[i], kept);
      }
      await waitForOhAnnounce(registered);
      await expectDelivery(before[0], before[1], channel, 'on 23');
      await expectDelivery(before[1], before[0], channel, 'still on 23');
      await stop();

      await network(protocol24: true);
      final after = <RedPandaLightClient>[];
      for (final (i, kept) in sides.indexed) {
        final on = await client(kept.keys, ports[i], protocol24: true);
        open(on, kept);
        await on.restoreOutboundHandle(kept.own);
        expect(on.counterpartOhIds(channel.id), isEmpty);
        after.add(on);
      }
      for (final on in after) {
        await on.ensureOhRedundancy(channel.id);
      }
      await waitFor(
        () =>
            knows(after[0], channel, after[1].registeredOutboundHandles) &&
            knows(after[1], channel, after[0].registeredOutboundHandles),
        timeout: const Duration(seconds: 150),
        description: 'the new mailboxes of both sides',
      );
      await expectDelivery(after[0], after[1], channel, 'on 24');
      await expectDelivery(after[1], after[0], channel, 'back on 24');
    });
  }, skip: skip);
}
