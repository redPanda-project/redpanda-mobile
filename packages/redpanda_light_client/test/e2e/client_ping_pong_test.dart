@Tags(['e2e'])
library;

import 'package:test/test.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import '../helpers/wait_for.dart';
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
        selfNodeId: NodeId.fromPublicKey(keys),
        selfKeys: keys,
        seeds: ['127.0.0.1:$nodePort'],
      );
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
      await client.connect();

      expect(
        await waitForEncryption(client, maxWaitMs: 10000),
        isTrue,
        reason: "Encryption should be active",
      );

      // Both directions. The client has answered a PING of the node, and the
      // node has answered one of the client: only the PONG to a measured PING
      // gives the node a latency. The node pings a few seconds after the
      // handshake, the client on its 3 s connection check.
      bool nodeAnsweredPing() => client.getDebugPeerStats().any(
        (p) => p.address == '127.0.0.1:$nodePort' && p.averageLatencyMs < 9999,
      );
      await waitFor(
        () => client.isPongSent && nodeAnsweredPing(),
        timeout: const Duration(seconds: 15),
        interval: const Duration(milliseconds: 50),
        message: () =>
            'no PING/PONG exchange within 15s: client answered the node: '
            '${client.isPongSent}, node answered the client: '
            '${nodeAnsweredPing()}',
      );
      expect(
        client.isEncryptionActive,
        isTrue,
        reason: "The connection should survive the PING/PONG exchange",
      );
    }, skip: jarAvailable ? null : 'RedPanda JAR not found');
  });
}
