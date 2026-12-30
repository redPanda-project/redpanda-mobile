@Tags(['e2e'])
@Retry(1)
@Timeout(Duration(minutes: 5))
library;

import 'package:redpanda_light_client/src/domain/message_body.dart';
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

/// A message sent again later: it names the time it names the first time, and
/// the receiver confirms the second copy as well. Two real clients, one node.
void main() {
  final jarAvailable = e2eJarAvailable();
  const port = 20680;
  const address = '127.0.0.1:$port';

  group('E2E: sending an old message later', () {
    final launchers = <RedPandaNodeLauncher>[];
    final clients = <RedPandaLightClient>[];

    setUp(() async {
      launchers.add(RedPandaNodeLauncher(port: port, seeds: []));
      await startNodes(launchers);
    });

    tearDown(() async {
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

    Future<RedPandaLightClient> connect() async {
      final keys = await KeyPair.generate();
      final client = RedPandaLightClient(
        protocol24: testProtocol24,
        testRootJson: testRootJson,
        selfNodeId: NodeId.fromPublicKey(keys),
        selfKeys: keys,
        seeds: [address],
      );
      clients.add(client);
      await useMemoryCryptoStore(client);
      await client.connect();
      expect(await waitForEncryption(client), isTrue);
      return client;
    }

    test('the late copy carries the old time and is confirmed again', () async {
      final alice = await connect();
      final bob = await connect();
      final channel = await Channel.generate('Resend');
      final bobOH = await bob.registerOutboundHandle(channelId: channel.id);
      final aliceOH = await alice.registerOutboundHandle(channelId: channel.id);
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
        counterpartOhId: aliceOH.ohId,
        counterpartOhSet: contactSet(aliceOH),
        counterpartOhEndpoint: address,
        isChannelCreator: false,
      );
      final inbox = DeliveryCollector(bob);
      addTearDown(inbox.cancel);
      final confirmed = <String>[];
      final acks = alice.stateUpdates.of<ChannelAckUpdate>().listen(
        (a) => confirmed.add(a.messageIdHex),
      );
      addTearDown(acks.cancel);

      final sentAtMs = DateTime.now()
          .subtract(const Duration(days: 5))
          .millisecondsSinceEpoch;
      String? id;
      for (var copy = 1; copy <= 2; copy++) {
        id = await alice.sendMessage(
          channel.id,
          const MessageBody(text: 'from last week'),
          messageId: id,
          sentAtMs: sentAtMs,
        );
        await inbox.waitUntil(
          (m) => m.length >= copy,
          timeout: const Duration(seconds: 60),
        );
        final end = DateTime.now().add(const Duration(seconds: 60));
        while (confirmed.length < copy && DateTime.now().isBefore(end)) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        expect(confirmed, List.filled(copy, id));
      }

      expect(inbox.messages.map((m) => m.id), [id, id]);
      expect(inbox.messages.map((m) => m.sentAtMs), [sentAtMs, sentAtMs]);
    }, skip: jarAvailable ? null : 'RedPanda JAR not found');
  });
}
