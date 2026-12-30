@Tags(['e2e'])
@Retry(2)
library;

import 'package:redpanda_light_client/src/domain/message_body.dart';
import 'dart:typed_data';

import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/domain/channel.dart';
import 'package:redpanda_light_client/src/domain/oh_descriptor.dart';
import 'package:redpanda_light_client/src/domain/oh_fetch_status.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import '../helpers/memory_crypto_store.dart';
import '../helpers/protocol24_env.dart';
import 'redpanda_node_launcher.dart';
import 'test_helpers.dart';

void main() async {
  final jarAvailable = e2eJarAvailable();

  group('E2E MS01: OH Registration on Full Node', () {
    late RedPandaNodeLauncher launcher;
    late RedPandaLightClient client;
    int nodePort = 20100;

    setUp(() async {
      nodePort++; // Use unique port per test
      launcher = RedPandaNodeLauncher(port: nodePort);
      await launcher.start();

      final keys = await KeyPair.generate();
      client = RedPandaLightClient(
        protocol24: testProtocol24,
        testRootJson: testRootJson,
        selfNodeId: NodeId.fromPublicKey(keys),
        selfKeys: keys,
        seeds: ['127.0.0.1:$nodePort'],
      );
      await useMemoryCryptoStore(client);
    });

    tearDown(() async {
      // Stop the node in `finally`: if setUp failed before the client was
      // assigned, disconnect throws and the started node would leak.
      try {
        await client.disconnect();
      } finally {
        await launcher.stop();
      }
    });

    test('Client connects, registers OH, and fetches messages', () async {
      await client.connect();

      expect(
        await waitForEncryption(client, maxWaitMs: 10000),
        isTrue,
        reason: 'Encryption should be active',
      );

      // Register outbound handle
      final oh = await registerConfirmed(client);
      expect(oh.ohId.length, 20);
      expect(oh.keypair.publicKeyBytes.length, 32); // Ed25519 verify key

      // An empty list also comes from a timeout, and the poll loop asks the
      // same mailbox. So fetch through a handle with a marker channel id and
      // require an OK answer that carries it.
      const marker = 'explicit-fetch';
      final marked = OHRegistration(
        ohId: oh.ohId,
        keypair: oh.keypair,
        expiresAtMs: oh.expiresAtMs,
        channelId: marker,
        serverEndpoint: oh.serverEndpoint,
      );
      final answers = <OhFetchStatus>[];
      final sub = client.stateUpdates.of<OhFetchStatus>().listen(answers.add);
      addTearDown(sub.cancel);
      final messages = await client.fetchMessages(marked);
      expect(messages, isEmpty);
      await Future.delayed(const Duration(milliseconds: 100));
      expect(
        answers.where((a) => a.success && a.channelId == marker),
        isNotEmpty,
        reason: 'the node must answer the fetch',
      );
    }, skip: jarAvailable ? null : 'RedPanda JAR not found');

    test(
      'Client creates v2 channel with OH descriptor after registration',
      () async {
        await client.connect();

        // Wait until the handshake is done instead of a fixed delay —
        // sendMessage requires a verified peer since MS02.
        expect(await waitForEncryption(client), isTrue);

        final oh = await registerConfirmed(client);

        // Build OHDescriptor from registration
        final descriptor = OHDescriptor(
          serverEndpoint: '127.0.0.1:$nodePort',
          handleId: oh.ohId,
          authPublicKey: oh.keypair.publicKeyBytes.toList(),
        );

        // Create channel (QR v4 carries only the channel secret)
        final channel = await Channel.generate('My Channel');

        // Serialize for QR code (v4, no OH embedded)
        final qr = channel.toJson();
        expect(qr.contains('"v":4'), isTrue);
        expect(qr.contains('"oh"'), isFalse);

        // Deserialize (async in v4)
        final restored = await Channel.fromJson(qr);
        expect(restored.id, channel.id);
        expect(restored.counterpartOhDescriptor, isNull);

        // sendMessage should work without error. Bob's OH is discovered out
        // of band (rendezvous DHT) — here passed directly.
        client.addChannelKeys(
          channel.id,
          channel.encryptionKey,
          channelSecret: channel.channelSecret,
          counterpartOhId: oh.ohId,
          counterpartOhSet: contactSet(oh),
          counterpartOhEndpoint: descriptor.serverEndpoint,
          isChannelCreator: true,
        );
        final msgId = await client.sendMessage(
          channel.id,
          const MessageBody(text: 'Test message'),
        );
        expect(msgId, isNotEmpty);
      },
      skip: jarAvailable ? null : 'RedPanda JAR not found',
    );

    test('Client registers OH and keypair can sign and verify', () async {
      await client.connect();
      expect(
        await waitForEncryption(client, maxWaitMs: 10000),
        isTrue,
        reason: 'Encryption should be active before registering',
      );

      final oh = await registerConfirmed(client);

      // Test signing
      final data = Uint8List.fromList(List.generate(64, (i) => i));
      final sig = await oh.keypair.sign(data);
      expect(sig.length, 64);
      expect(await oh.keypair.verify(data, sig), isTrue);

      // Tamper check
      final tampered = Uint8List.fromList(List.generate(64, (i) => 255 - i));
      expect(await oh.keypair.verify(tampered, sig), isFalse);
    }, skip: jarAvailable ? null : 'RedPanda JAR not found');
  });
}
