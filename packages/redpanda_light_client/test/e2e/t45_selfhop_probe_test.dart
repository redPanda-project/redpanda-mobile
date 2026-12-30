@Tags(['e2e'])
@Timeout(Duration(minutes: 4))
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

/// Reproduces the single-node emulator-gate topology at the light-client level:
/// ONE isolated node, Alice + Bob both connected to it, NO other relay
/// candidates. A garlic-only send must therefore self-hop through the connected
/// node, which peels its own layer and deposits into Bob's LOCAL OH. This
/// probes whether the degenerate self-hop path actually delivers against the
/// reference JAR (gate S1 failed with an OhForwarder NOT_FOUND drop).
void main() async {
  final jarAvailable = e2eJarAvailable();

  // Own port — this probe used to share ms08's entry port (TD120, see
  // `e2e_port_isolation_test.dart`).
  const port = 20670;
  const address = '127.0.0.1:$port';

  group('E2E T45: single-node self-hop garlic delivery', () {
    late RedPandaNodeLauncher node;
    late RedPandaLightClient alice;
    late RedPandaLightClient bob;

    setUp(() async {
      node = RedPandaNodeLauncher(port: port, seeds: const []);
      await node.start();

      Future<Socket> onlyNode(String host, int p) {
        if ('$host:$p' != address) {
          throw const SocketException('test client only dials the node');
        }
        return Socket.connect(host, p);
      }

      final aliceKeys = await KeyPair.generate();
      alice = RedPandaLightClient(
        protocol24: testProtocol24,
        testRootJson: testRootJson,
        selfNodeId: NodeId.fromPublicKey(aliceKeys),
        selfKeys: aliceKeys,
        seeds: [address],
        socketFactory: onlyNode,
      );
      await useMemoryCryptoStore(alice);
      final bobKeys = await KeyPair.generate();
      bob = RedPandaLightClient(
        protocol24: testProtocol24,
        testRootJson: testRootJson,
        selfNodeId: NodeId.fromPublicKey(bobKeys),
        selfKeys: bobKeys,
        seeds: [address],
        socketFactory: onlyNode,
      );
      await useMemoryCryptoStore(bob);
    });

    tearDown(() async {
      // Stop the node in `finally`: if setUp failed before the clients were
      // assigned, disconnect throws and the started node would leak.
      try {
        await alice.disconnect();
        await bob.disconnect();
      } finally {
        await node.stop();
      }
    });

    test(
      'Alice self-hop garlic deposit reaches Bob on the single node',
      () async {
        await alice.connect();
        expect(await waitForEncryption(alice), isTrue);
        await bob.connect();
        expect(await waitForEncryption(bob), isTrue);

        final channel = await Channel.generate('T45 self-hop');
        final bobOH = await bob.registerOutboundHandle(channelId: channel.id);
        expect(bobOH.serverEndpoint, address);
        alice.addChannelKeys(
          channel.id,
          channel.encryptionKey,
          counterpartOhId: bobOH.ohId,
          counterpartOhSet: contactSet(bobOH),
          counterpartOhEndpoint: address,
          isChannelCreator: true,
        );
        bob.addChannelKeys(
          channel.id,
          channel.encryptionKey,
          isChannelCreator: false,
        );

        const content = 'self-hop hello';
        String? messageId;
        final received = DeliveryCollector(bob);
        addTearDown(received.cancel);

        for (var attempt = 0; attempt < 8; attempt++) {
          messageId = await alice.sendMessage(
            channel.id,
            MessageBody(text: content),
            messageId: messageId,
          );
          await received.waitUntil(
            (m) => m.any((x) => x.body.text == content),
            timeout: const Duration(seconds: 8),
          );
          if (received.messages.any((x) => x.body.text == content)) break;
        }

        expect(
          received.messages.map((m) => m.body.text),
          contains(content),
          reason: 'the self-hop garlic deposit must reach Bob on the one node',
        );
      },
      skip: jarAvailable ? null : 'RedPanda JAR not found',
    );
  });
}
