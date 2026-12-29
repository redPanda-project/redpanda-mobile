/// A crypto policy spreading between the client and a real node with the
/// protocol-24 switch on, whatever `RP_PROTOCOL24` says about the run.
/// Skipped for a JAR without the switch or the mailbox formats (see
/// `protocol24FormatsSkip`); a node with both has to spread policies over
/// standing connections.
@Tags(['e2e'])
@Timeout(Duration(minutes: 5))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:hex/hex.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/policy/policy.dart';
import 'package:redpanda_light_client/src/crypto/provider/standard_crypto_provider.dart';
import 'package:redpanda_light_client/src/crypto/suite/suite.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';
import 'package:redpanda_light_client/src/network/v24/frame_type.dart';
import 'package:test/test.dart';

import '../crypto_core/support/policy_fixtures.dart';
import '../helpers/policy_vectors.dart';
import '../helpers/socket_spy.dart';
import '../helpers/wait_for.dart';
import 'redpanda_node_launcher.dart';
import 'test_helpers.dart';

/// The testnet root with `policy` of the vectors as its own baseline: what a
/// node starts with.
String _rootWith(String policy) => testnetRootJson.replaceFirst(
  RegExp('"signedBaseline"\\s*:\\s*"[^"]*"'),
  '"signedBaseline": "${base64Encode(vectorPolicy(policy))}"',
);

/// A policy signed by the testnet root of the vectors, whose private keys are
/// derived from the public seeds of `policy.json`.
Future<Uint8List> _signed(int epoch, Map<int, int?> rules) async {
  final provider = StandardCryptoProvider();
  final registry = SuiteRegistry.standard(provider);
  final file =
      jsonDecode(
            File(
              'test/crypto_core/vectors/redpandaj/policy.json',
            ).readAsStringSync(),
          )
          as Map<String, dynamic>;
  final keys = <AlgId, PrivateKey>{};
  for (final member in (file['roots'] as List).first['members'] as List) {
    final alg = AlgId(int.parse(member['algId'] as String, radix: 16));
    final pair = await provider
        .signer(alg)
        .deriveKeyPair(HEX.decode(member['seed'] as String), '');
    keys[alg] = pair.privateKey;
  }
  final bytes = policyBytes(epoch, rules: rules);
  return PolicyEnvelope.encode(
    bytes,
    await registry
        .rootProfile(testnetProfile)!
        .sign(keys, RootPurpose.policy, bytes),
  );
}

/// A protocol-24 client with one node, which is the only one it can reach, what
/// it wrote and the policy its app has stored.
class _Client {
  _Client._(this.client, this._port);

  final RedPandaLightClient client;
  final int _port;
  final List<SocketSpy> spies = [];
  int epoch = 0;
  Uint8List? stored;

  /// [stored] is what the app has from an earlier run; [holds] is a policy
  /// taken before the first dial.
  static Future<_Client> start(
    int port, {
    Uint8List? stored,
    Uint8List? holds,
    bool connect = true,
  }) async {
    final keys = await KeyPair.generate();
    late final _Client result;
    final client = RedPandaLightClient(
      selfNodeId: NodeId.fromPublicKey(keys),
      selfKeys: keys,
      seeds: ['127.0.0.1:$port'],
      protocol24: true,
      testRootJson: testnetRootJson,
      socketFactory: (host, to) async {
        // a node's peer list names the other nodes
        if (to != port) throw const SocketException('not in this test');
        final spy = SocketSpy(await Socket.connect(host, to));
        result.spies.add(spy);
        return spy;
      },
    );
    result = _Client._(client, port)..stored = stored;
    addTearDown(client.disconnect);
    client.stateUpdates.listen((update) {
      switch (update) {
        case PolicyStoreRequest():
          result.stored = update.signedPolicy;
          client.confirmPolicyPersisted(update.signedPolicy, stored: true);
        case CryptoPolicyStatus():
          result.epoch = update.epoch;
        default:
      }
    });
    await client.restoreCryptoState(StoredCryptoState(signedPolicy: stored));
    if (holds != null) await client.acceptPolicy(holds);
    if (connect) {
      await client.connect();
      await result.connected();
    }
    return result;
  }

  ActivePeer? get peer => client.peerForTesting('127.0.0.1:$_port');

  Future<void> connected() => waitFor(
    () => peer?.canSendCommands == true,
    timeout: const Duration(seconds: 30),
    description: 'a protocol-24 connection',
  );

  bool wrote(Command24 command) =>
      spies.any((spy) => spy.types.contains(command.byte));

  /// A mailbox registered, filled by hand, and fetched: the item is past the
  /// cursor once the node has handed it out.
  Future<void> expectMailboxWorks() async {
    final channel = await Channel.generate('policy');
    client.addChannelKeys(
      channel.id,
      channel.encryptionKey,
      isChannelCreator: true,
    );
    final oh = await registerConfirmed(client, channelId: channel.id);
    final answers = <int>[];
    final connection = peer!;
    final handler = connection.onCommandResponse!;
    connection.onCommandResponse = (command, payload) {
      answers.add(command);
      handler(command, payload);
    };
    connection.sendCommand(
      Command24.flaschenpostPut.byte,
      (FlaschenpostPut()
            ..content = List.filled(100, 1)
            ..ohId = oh.ohId
            ..wantResponse = true)
          .writeToBuffer(),
    );
    await waitFor(
      () => answers.contains(Command24.flaschenpostPutRes.byte),
      description: 'the deposit',
    );
    await client.fetchMessages(oh);
    await waitFor(() => oh.lastCursor > 0, description: 'the deposited item');
  }
}

void main() async {
  const spreadPort = 20260;
  const behindPort = 20261;
  const bringPort = 20262;
  const forbidPort = 20263;
  const firstPort = 20265;
  const secondPort = 20266;
  final skip = e2eJarAvailable()
      ? await protocol24FormatsSkip(port: 20264, testRootJson: testnetRootJson)
      : 'no backend JAR';

  group('the crypto policy against a node', () {
    final nodes = <RedPandaNodeLauncher>[];

    Future<void> node(
      int port, {
      String policy = 'baseline',
      List<int> seeds = const [],
    }) async {
      final launcher = RedPandaNodeLauncher(
        port: port,
        seeds: [for (final seed in seeds) '127.0.0.1:$seed'],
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

    test('a policy the node takes reaches a connected client', () async {
      await node(spreadPort);
      final standing = await _Client.start(spreadPort);
      expect(standing.epoch, 1);
      final connection = standing.peer;
      // more than one where the node, just started, has closed the first
      final dials = standing.spies.length;
      // another client brings the policy to the node
      await _Client.start(spreadPort, holds: vectorPolicy('switch'));
      await waitFor(
        () => standing.epoch == 2,
        timeout: const Duration(seconds: 30),
        description: 'the new policy on the standing connection',
      );
      expect(standing.wrote(Command24.policyRequest), isTrue);
      // over the connection that stood before, with no further dial
      expect(standing.peer, same(connection));
      expect(standing.spies, hasLength(dials));
      expect(standing.stored, vectorPolicy('switch'));
    });

    test('a policy brought to one node reaches a client of another', () async {
      await node(firstPort);
      await node(secondPort, seeds: [firstPort]);
      final app = await _Client.start(secondPort);
      expect(app.epoch, 1);
      final connection = app.peer;
      final dials = app.spies.length;
      // this one reaches the first node only, the app the second one only
      await _Client.start(firstPort, holds: vectorPolicy('switch'));
      await waitFor(
        () => app.epoch == 2,
        timeout: const Duration(seconds: 60),
        description: 'the policy over the link between the nodes',
      );
      expect(app.wrote(Command24.policyRequest), isTrue);
      expect(app.peer, same(connection));
      expect(app.spies, hasLength(dials));
      expect(
        app.client.peerForTesting('127.0.0.1:$firstPort')?.linkSuite,
        isNull,
      );
      expect(app.stored, vectorPolicy('switch'));
    });

    test('a client two epochs behind catches up and keeps it', () async {
      await node(behindPort, policy: 'rule-order');
      final behind = await _Client.start(
        behindPort,
        stored: vectorPolicy('switch'),
      );
      await waitFor(() => behind.epoch == 4, description: 'the policy');
      expect(behind.stored, vectorPolicy('rule-order'));
      await behind.connected();
      await behind.expectMailboxWorks();
      await behind.client.disconnect();

      final restarted = await _Client.start(
        behindPort,
        stored: behind.stored,
        connect: false,
      );
      await restarted.client.cryptoReady;
      await waitFor(() => restarted.epoch == 4);
    });

    test('a client with a newer policy brings it to the node', () async {
      await node(bringPort);
      final first = await _Client.start(bringPort);
      await first.client.acceptPolicy(vectorPolicy('switch'));
      await waitFor(
        () => first.wrote(Command24.policyAnswer),
        description: 'the node asking for the announced policy',
      );
      final second = await _Client.start(bringPort);
      await waitFor(
        () => second.epoch == 2,
        description: 'the policy the node has taken',
      );
    });

    test('a forbidden suite is left for the other one', () async {
      await node(forbidPort);
      final client = await _Client.start(forbidPort);
      final before = client.peer!;
      expect(before.linkSuite, 'L-H1');
      await client.client.acceptPolicy(
        await _signed(2, {0x0112: 1, 0x0201: 2, 0x0202: 1, 0x0301: 2}),
      );
      await waitFor(() => client.epoch == 2, description: 'the new policy');
      final sinceApplied = Stopwatch()..start();
      await waitFor(
        () => before.isDisconnected,
        timeout: const Duration(seconds: 30),
        description: 'the end of the forbidden connection',
      );
      // Both sides draw 5 to 20 s, the node from when it has the policy, which
      // is after the client: whoever is first, not before 5 s, and the client
      // by 20 s. The margins are for a loaded machine.
      expect(sinceApplied.elapsed, greaterThan(const Duration(seconds: 4)));
      expect(sinceApplied.elapsed, lessThan(const Duration(seconds: 22)));
      // "local" is the client, anything else the node
      print(
        'the forbidden connection ended after '
        '${sinceApplied.elapsed.inMilliseconds} ms: '
        '${before.disconnectReason}',
      );
      await waitFor(
        () =>
            client.peer != null &&
            !identical(client.peer, before) &&
            client.peer!.canSendCommands,
        timeout: const Duration(seconds: 30),
        description: 'the new connection',
      );
      expect(client.peer!.linkSuite, 'L-H2');
      await client.expectMailboxWorks();
    });
  }, skip: skip);
}
