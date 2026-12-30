@Tags(['e2e', 'pr'])
@Retry(2)
library;

import 'package:redpanda_light_client/src/domain/message_body.dart';
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/domain/channel.dart';
import 'package:redpanda_light_client/src/domain/oh_descriptor.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import '../helpers/memory_crypto_store.dart';
import '../helpers/protocol24_env.dart';
import 'redpanda_node_launcher.dart';
import 'test_helpers.dart';

void main() async {
  final jarAvailable = e2eJarAvailable();

  group('E2E MS01: Full exchange — Alice sends, Bob receives', () {
    late RedPandaNodeLauncher launcher;
    late RedPandaLightClient alice;
    late RedPandaLightClient bob;
    int nodePort = 20300;

    setUp(() async {
      nodePort++;
      launcher = RedPandaNodeLauncher(port: nodePort);
      await launcher.start();

      final aliceKeys = await KeyPair.generate();
      alice = RedPandaLightClient(
        protocol24: testProtocol24,
        testRootJson: testRootJson,
        selfNodeId: NodeId.fromPublicKey(aliceKeys),
        selfKeys: aliceKeys,
        seeds: ['127.0.0.1:$nodePort'],
        // This test exercises the DIRECT deposit path. Without the pin the
        // client may garlic-route over public peers learned from the node's
        // known-nodes list (MS04) and the message never reaches the local
        // mailbox. The garlic path is covered by ms04_multi_hop_garlic_test.
        hopCandidateFilter: (_) => false,
      );
      await useMemoryCryptoStore(alice);

      final bobKeys = await KeyPair.generate();
      bob = RedPandaLightClient(
        protocol24: testProtocol24,
        testRootJson: testRootJson,
        selfNodeId: NodeId.fromPublicKey(bobKeys),
        selfKeys: bobKeys,
        seeds: ['127.0.0.1:$nodePort'],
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
        await launcher.stop();
      }
    });

    test(
      'Alice sends encrypted message, Bob fetches and decrypts it',
      () async {
        // 1. Connect both clients
        await alice.connect();
        expect(
          await waitForEncryption(alice),
          isTrue,
          reason: 'Alice should have encryption active',
        );

        await bob.connect();
        expect(
          await waitForEncryption(bob),
          isTrue,
          reason: 'Bob should have encryption active',
        );

        // 2. Create shared channel
        final sharedChannel = await Channel.generate('Alice-Bob E2E');

        // 3. Bob registers OH with channelId
        final bobOH = await bob.registerOutboundHandle(
          channelId: sharedChannel.id,
        );
        expect(bobOH.ohId.length, 20);
        expect(bobOH.channelId, sharedChannel.id);

        // 4. Bob creates OH descriptor to share with Alice
        final bobDescriptor = OHDescriptor(
          serverEndpoint: '127.0.0.1:$nodePort',
          handleId: bobOH.ohId,
          authPublicKey: bobOH.keypair.publicKeyBytes.toList(),
        );

        // 5. Alice imports channel and registers keys with Bob's OH as peer
        final channelWithOH = sharedChannel.copyWith(
          counterpartOhDescriptor: bobDescriptor,
        );
        alice.addChannelKeys(
          channelWithOH.id,
          channelWithOH.encryptionKey,
          counterpartOhId: bobOH.ohId,
          counterpartOhSet: contactSet(bobOH),
          isChannelCreator: true,
        );

        // 6. Bob registers channel keys (for decryption)
        bob.addChannelKeys(
          sharedChannel.id,
          sharedChannel.encryptionKey,
          isChannelCreator: false,
        );

        // 7. Bob observes delivery on the production path (poll loop /
        // Connection-Notify auto-fetch), started before Alice sends.
        final delivery = DeliveryCollector(bob);
        addTearDown(delivery.cancel);

        // 8. Alice sends message
        final messageId = await alice.sendMessage(
          channelWithOH.id,
          const MessageBody(text: 'Hello Bob!'),
        );
        expect(messageId, isNotEmpty);

        // 9. Verify Bob received and decrypted the message
        final messages = await delivery.waitForCount(1);
        expect(messages, hasLength(1));
        expect(messages.first.body.text, equals('Hello Bob!'));
      },
      skip: jarAvailable ? null : 'RedPanda JAR not found',
    );
  });
}
