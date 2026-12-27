@Tags(['e2e'])
library;

import 'package:test/test.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/models/connection_status.dart';
import '../helpers/memory_crypto_store.dart';
import '../helpers/protocol24_env.dart';
import 'redpanda_node_launcher.dart';
import 'test_helpers.dart';

void main() async {
  final jarAvailable = e2eJarAvailable();

  group('E2E Real Client PING/PONG', () {
    late RedPandaNodeLauncher launcher;
    late RedPandaLightClient client;
    final int nodePort = 20003; // Different port to avoid conflicts

    setUp(() async {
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

    test('Client exchanges PING/PONG over encrypted channel', () async {
      // Every status change from here on; the seeded current value is skipped.
      final statuses = <ConnectionStatus>[];
      final statusSubscription = client.connectionStatus
          .skip(1)
          .listen(statuses.add);
      addTearDown(statusSubscription.cancel);

      final sinceConnect = Stopwatch()..start();
      await client.connect();

      expect(
        await waitForEncryption(client, maxWaitMs: 4000),
        isTrue,
        reason: "Encryption should be active",
      );

      // Fixed window on purpose: it shows a non-event, namely that the
      // connection is not dropped while PINGs flow. It covers two connection
      // checks of the client (every 3 s) and the first maintenance round of
      // the node, which comes a few seconds after its start.
      await Future.delayed(const Duration(seconds: 8) - sinceConnect.elapsed);

      // The client has answered a PING: the node sends its first one as part
      // of the handshake (its periodic PING is not checked here).
      expect(
        client.isPongSent,
        isTrue,
        reason: "Client should have responded to PING with PONG",
      );
      // The node has answered the client's PINGs. The successes of a peer are
      // its handshake plus one per measured PONG.
      final node = client.getDebugPeerStats().singleWhere(
        (p) => p.address == '127.0.0.1:$nodePort',
      );
      expect(
        node.successCount,
        // protocol 24 measures at most every 30 s
        greaterThanOrEqualTo(testProtocol24 ? 2 : 3),
        reason: "The node should have answered the PINGs of the client",
      );
      // With protocol 24 a node that has just started closes what is dialled
      // before it has made its key bundle, so only what follows the first
      // "connected" counts.
      expect(
        statuses.skipWhile((s) => s != ConnectionStatus.connected),
        isNot(contains(ConnectionStatus.disconnected)),
        reason: "The connection should survive the PING/PONG exchange",
      );
    }, skip: jarAvailable ? null : 'RedPanda JAR not found');
  });
}
