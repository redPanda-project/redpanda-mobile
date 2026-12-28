/// The protocol-24 handshake of the client against a real node with the switch
/// on, whatever `RP_PROTOCOL24` says about the run. Skipped for a JAR without
/// the switch (see `protocol24Skip`).
@Tags(['e2e'])
@Timeout(Duration(minutes: 5))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:redpanda_light_client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';
import 'package:redpanda_light_client/src/network/v24/frame_type.dart';
import 'package:test/test.dart';

import '../helpers/memory_crypto_store.dart';
import '../helpers/policy_vectors.dart';
import '../helpers/socket_spy.dart';
import '../helpers/wait_for.dart';
import 'redpanda_node_launcher.dart';

/// The testnet root with `policy` of the vectors as its own baseline: what a
/// node starts with.
String _rootWith(String policy) => testnetRootJson.replaceFirst(
  RegExp('"signedBaseline"\\s*:\\s*"[^"]*"'),
  '"signedBaseline": "${base64Encode(vectorPolicy(policy))}"',
);

/// A protocol-24 client with one node, and what it wrote to it.
class _Client {
  _Client._(this.client, this.spies, this.updates);

  final RedPandaLightClient client;
  final List<SocketSpy> spies;
  final List<StateUpdate> updates;

  static Future<_Client> start(
    int port, {
    String seedPins = '',
    Map<String, StoredBundle>? bundles,
    String? holds,
  }) async {
    final keys = await KeyPair.generate();
    final spies = <SocketSpy>[];
    final client = RedPandaLightClient(
      selfNodeId: NodeId.fromPublicKey(keys),
      selfKeys: keys,
      seeds: ['127.0.0.1:$port'],
      protocol24: true,
      testRootJson: testnetRootJson,
      seedPins: seedPins,
      socketFactory: (host, port) async {
        final spy = SocketSpy(await Socket.connect(host, port));
        spies.add(spy);
        return spy;
      },
    );
    addTearDown(client.disconnect);
    final updates = <StateUpdate>[];
    client.stateUpdates.listen(updates.add);
    await useMemoryCryptoStore(client, bundles: bundles);
    if (holds != null) {
      await client.acceptPolicy(vectorPolicy(holds));
    }
    await client.connect();
    return _Client._(client, spies, updates);
  }

  ActivePeer peer(int port) => client.peerForTesting('127.0.0.1:$port')!;

  Future<ActivePeer> connected(int port) async {
    await waitFor(
      () => client.isEncryptionActive,
      timeout: const Duration(seconds: 30),
      description: 'a protocol-24 connection',
    );
    return peer(port);
  }

  int get epoch => updates.whereType<CryptoPolicyStatus>().last.epoch;

  /// The frame types written on the last connection, in order. A node that has
  /// just started may refuse the first ones.
  List<int> get types => spies.last.types;
}

void main() async {
  const baselinePort = 20240;
  const switchPort = 20241;
  const offerPort = 20242;
  const workerPort = 20244;
  final skip = e2eJarAvailable()
      ? await protocol24Skip(port: 20243, testRootJson: testnetRootJson)
      : 'no backend JAR';

  group('protocol 24 against a node', () {
    final nodes = <RedPandaNodeLauncher>[];

    Future<void> node(int port, {String policy = 'baseline'}) async {
      final launcher = RedPandaNodeLauncher(
        port: port,
        protocol24: true,
        testRootJson: _rootWith(policy),
      );
      nodes.add(launcher);
      await launcher.start();
    }

    tearDown(() async {
      await stopNodes(nodes);
      nodes.clear();
    });

    test('L-H1: the bundle once, then from the store; the pin', () async {
      await node(baselinePort);
      final bundles = <String, StoredBundle>{};
      final first = await _Client.start(baselinePort, bundles: bundles);
      final peer = await first.connected(baselinePort);
      expect(peer.linkSuite, 'L-H1');
      expect(peer.isPinned, isFalse);
      expect(first.types, contains(HandshakeType.needBundle));
      final identity = peer.identity!;
      expect(bundles, isNotEmpty);
      await first.client.disconnect();

      // known now: no NeedBundle, and the pin that names the node holds
      final pin = '127.0.0.1:$baselinePort=${_hex(identity.bytes)}';
      final second = await _Client.start(
        baselinePort,
        bundles: bundles,
        seedPins: pin,
      );
      final pinned = await second.connected(baselinePort);
      expect(second.types, isNot(contains(HandshakeType.needBundle)));
      expect(pinned.isPinned, isTrue);
      expect(pinned.identity, identity);
      await second.client.disconnect();

      final wrong = Uint8List.fromList(identity.bytes)..[0] ^= 1;
      final third = await _Client.start(
        baselinePort,
        bundles: bundles,
        seedPins: '127.0.0.1:$baselinePort=${_hex(wrong)}',
      );
      await waitFor(
        () => third.spies.isNotEmpty && third.spies.last.destroyed,
        timeout: const Duration(seconds: 30),
        description: 'the refusal of another identity',
      );
      expect(third.client.isEncryptionActive, isFalse);
      expect(third.types, isNot(contains(HandshakeType.finished)));
    }, tags: 'pr');

    test('L-H2 after a retry, and the policy of the node', () async {
      await node(switchPort, policy: 'switch');
      final client = await _Client.start(switchPort);
      final peer = await client.connected(switchPort);
      expect(peer.linkSuite, 'L-H2');
      expect(
        client.types.where((t) => t == HandshakeType.clientHello),
        hasLength(2),
      );
      await waitFor(() => client.epoch == 2);
    });

    test('a newer policy of the client reaches the node', () async {
      await node(offerPort);
      final first = await _Client.start(offerPort, holds: 'switch');
      await first.connected(offerPort);
      expect(first.types, contains(HandshakeType.policyOffer));

      final second = await _Client.start(offerPort);
      await second.connected(offerPort);
      await waitFor(
        () => second.epoch == 2,
        description: 'the policy the node has taken from the first client',
      );
    });

    test('the client in its worker isolate: connects, and hands over the '
        'policy of the node and its bundle', () async {
      await node(workerPort, policy: 'switch');
      final client = RedPandaIsolateClient(
        seeds: ['127.0.0.1:$workerPort'],
        protocol24: true,
        testRootJson: testnetRootJson,
      );
      addTearDown(() async {
        await client.disconnect();
        client.dispose();
      });
      final policies = <List<int>>[];
      client.stateUpdates.listen((update) {
        if (update is PolicyStoreRequest) policies.add(update.signedPolicy);
      });
      var connected = false;
      client.connectionStatus.listen((status) {
        if (status == ConnectionStatus.connected) connected = true;
      });
      final bundles = await useMemoryCryptoStore(client);
      await client.connect();
      await waitFor(
        () => connected && policies.isNotEmpty && bundles.isNotEmpty,
        timeout: const Duration(seconds: 30),
        description: 'a connection, the policy and the bundle of the node',
      );
      expect(policies.last, vectorPolicy('switch'));
    });

    test('an idle connection stays up for 75 s', () async {
      await node(baselinePort);
      final client = await _Client.start(baselinePort);
      final peer = await client.connected(baselinePort);
      final dials = client.spies.length;
      // Fixed window on purpose: it shows a non-event.
      await Future<void>.delayed(const Duration(seconds: 75));
      expect(client.peer(baselinePort), same(peer));
      expect(peer.canSendCommands, isTrue);
      expect(client.spies, hasLength(dials));
      expect(peer.averageLatencyMs, lessThan(9999));
    });
  }, skip: skip);
}

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
