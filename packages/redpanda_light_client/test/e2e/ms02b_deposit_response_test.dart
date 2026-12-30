@Tags(['e2e'])
@Retry(2)
library;

import 'package:redpanda_light_client/src/domain/message_body.dart';
import 'dart:async';

import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/domain/channel.dart';
import 'package:redpanda_light_client/src/domain/routing_ack.dart';
import 'package:redpanda_light_client/src/domain/send_exceptions.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import '../helpers/derived_registration.dart';
import '../helpers/memory_crypto_store.dart';
import '../helpers/protocol24_env.dart';
import '../helpers/wait_for.dart';
import 'redpanda_node_launcher.dart';
import 'test_helpers.dart';

void main() async {
  final jarAvailable = e2eJarAvailable();

  group('E2E MS02b: deposit answers against a real node', () {
    late RedPandaNodeLauncher launcher;
    late RedPandaLightClient alice;
    late RedPandaLightClient bob;
    int nodePort = 20500;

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

    Future<List<int>> setupExchange(Channel sharedChannel) async {
      await alice.connect();
      expect(await waitForEncryption(alice), isTrue);
      await bob.connect();
      expect(await waitForEncryption(bob), isTrue);

      final bobOH = await bob.registerOutboundHandle(
        channelId: sharedChannel.id,
      );
      alice.addChannelKeys(
        sharedChannel.id,
        sharedChannel.encryptionKey,
        counterpartOhId: bobOH.ohId,
        counterpartOhSet: contactSet(bobOH),
        isChannelCreator: true,
      );
      bob.addChannelKeys(
        sharedChannel.id,
        sharedChannel.encryptionKey,
        isChannelCreator: false,
      );
      return bobOH.ohId;
    }

    test(
      'a deposit through the connected node is confirmed by an R-ACK with status stored',
      () async {
        final sharedChannel = await Channel.generate('MS02b R-ACK');
        await setupExchange(sharedChannel);
        // An own mailbox on the channel is what makes the send ask for an
        // R-ACK.
        await registerConfirmed(alice, channelId: sharedChannel.id);

        final acks = <RoutingAckUpdate>[];
        final sub = alice.stateUpdates.of<RoutingAckUpdate>().listen(acks.add);
        addTearDown(sub.cancel);

        final inbox = DeliveryCollector(bob);
        addTearDown(inbox.cancel);

        final sending = Stopwatch()..start();
        final messageId = await alice.sendMessage(
          sharedChannel.id,
          const MessageBody(text: 'Hello!'),
        );

        expect(messageId, hasLength(32));
        expect(
          sending.elapsed,
          lessThan(const Duration(seconds: 5)),
          reason: 'a send waits for no answer and must not block',
        );
        expect(alice.lastSendAckRequested, isTrue);
        await waitFor(
          () => acks.any((a) => a.messageIdHex == messageId && !a.timedOut),
          timeout: const Duration(seconds: 30),
          interval: const Duration(milliseconds: 100),
          message: () => 'no R-ACK for the deposit, got: $acks',
        );
        final ack = acks.firstWhere((a) => a.messageIdHex == messageId);
        expect(ack.status, RoutingAck.statusStored);
        // "stored" is the default value of an empty R-ACK, so check the
        // mailbox too.
        await inbox.waitUntil((m) => m.any((x) => x.id == messageId));
        expect(inbox.messages.map((m) => m.id), contains(messageId));
      },
      skip: jarAvailable ? null : 'RedPanda JAR not found',
    );

    test(
      'an oversize item (> 64 KiB) is refused by the client with BAD_REQUEST',
      () async {
        final sharedChannel = await Channel.generate('MS02b Oversize');
        await setupExchange(sharedChannel);

        // 70_000 ASCII chars encrypt to > 64 KiB ciphertext.
        final oversize = 'x' * 70000;

        await expectLater(
          alice.sendMessage(sharedChannel.id, MessageBody(text: oversize)),
          throwsA(
            isA<DepositException>().having(
              (e) => e.isBadRequest,
              'isBadRequest',
              isTrue,
            ),
          ),
        );
      },
      skip: jarAvailable ? null : 'RedPanda JAR not found',
    );

    test(
      'a send to an oh_id unknown to the node returns a message id without error',
      () async {
        final sharedChannel = await Channel.generate('MS02b Unknown OH');
        await setupExchange(sharedChannel);

        // Point the channel at an oh_id not registered on this node. The
        // sender must NOT see an error for a recipient whose OH lives
        // elsewhere. Only the return value is checked, not what the node
        // does with the item.
        final bogusChannel = await Channel.generate('MS02b Bogus');
        // never registered; with its key, so that 24 takes it for a contact
        final unknown = await derivedRegistration(
          protocol24: testProtocol24,
          channelId: bogusChannel.id,
          serverEndpoint: alice.activePeerAddresses.first,
        );
        alice.addChannelKeys(
          bogusChannel.id,
          bogusChannel.encryptionKey,
          counterpartOhId: unknown.ohId,
          counterpartOhSet: contactSet(unknown),
          isChannelCreator: true,
        );

        final messageId = await alice.sendMessage(
          bogusChannel.id,
          const MessageBody(text: 'Best effort'),
        );
        expect(messageId, hasLength(32));
      },
      skip: jarAvailable ? null : 'RedPanda JAR not found',
    );

    test('excessive registrations on one connection hit RATE_LIMIT', () async {
      await bob.connect();
      expect(await waitForEncryption(bob), isTrue);

      // The node allows 5 RegisterOhRequest per minute per connection.
      Object? rateLimit;
      for (var i = 0; i < 8; i++) {
        try {
          await bob.registerOutboundHandle(channelId: 'spam-$i');
        } on RateLimitException catch (e) {
          rateLimit = e;
          break;
        }
      }

      expect(
        rateLimit,
        isA<RateLimitException>(),
        reason: 'the 6th registration within a minute must be rate-limited',
      );
    }, skip: jarAvailable ? null : 'RedPanda JAR not found');
  });
}
