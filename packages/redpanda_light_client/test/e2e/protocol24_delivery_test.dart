/// Two clients talking over several real nodes with the protocol-24 switch on,
/// whatever `RP_PROTOCOL24` says about the run. Skipped for a JAR without the
/// switch or the mailbox formats (see `protocol24FormatsSkip`).
@Tags(['e2e'])
@Timeout(Duration(minutes: 8))
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:redpanda_light_client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/network/v24/frame_reader.dart';
import 'package:redpanda_light_client/src/network/v24/frame_type.dart';
import 'package:test/test.dart';

import '../helpers/memory_crypto_store.dart';
import '../helpers/onion_suite_policy.dart';
import '../helpers/policy_vectors.dart';
import '../helpers/socket_spy.dart';
import '../helpers/wait_for.dart';
import 'redpanda_node_launcher.dart';
import 'test_helpers.dart';

/// A connection on which the node's first answer is replaced by a plaintext
/// `Alert`, as anybody on the path could send it.
class _AlertedSocket extends SocketSpy {
  _AlertedSocket(super.socket);

  /// Whether the `Alert` has been handed to the client.
  bool injected = false;

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return super.listen(
      (data) {
        if (injected) return;
        injected = true;
        // code 1 (field 1), then three bytes as the signed policy (field 2)
        onData?.call(
          frameBytes(HandshakeType.alert, [0x08, 1, 0x12, 3, 1, 2, 3]),
        );
      },
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }
}

void main() async {
  // Five: with mailbox host and submitting entry apart, three relays remain.
  const nodePorts = [20280, 20281, 20282, 20283, 20284];
  final entries = nodePorts.take(2).map((p) => '127.0.0.1:$p').toList();
  final skip = e2eJarAvailable()
      ? await protocol24FormatsSkip(port: 20285, testRootJson: testnetRootJson)
      : 'no backend JAR';

  group('protocol 24 delivery over several nodes', () {
    final nodes = <RedPandaNodeLauncher>[];

    tearDown(() async {
      await stopNodes(nodes);
      nodes.clear();
    });

    Future<void> network(String rootJson) async {
      for (final port in nodePorts) {
        nodes.add(
          RedPandaNodeLauncher(
            port: port,
            seeds: [
              for (final earlier in nodePorts.takeWhile((p) => p != port))
                '127.0.0.1:$earlier',
            ],
            protocol24: true,
            testRootJson: rootJson,
          ),
        );
      }
      await startNodes(nodes);
      await waitForNodeMesh(nodes);
    }

    /// A client at the two entry nodes. With [alerted], the first connection to
    /// the first of them gets an `Alert` and is added there.
    Future<RedPandaLightClient> client(
      String rootJson, {
      List<_AlertedSocket>? alerted,
    }) async {
      final keys = await KeyPair.generate();
      final client = RedPandaLightClient(
        selfNodeId: NodeId.fromPublicKey(keys),
        selfKeys: keys,
        seeds: entries,
        protocol24: true,
        testRootJson: rootJson,
        socketFactory: (host, port) async {
          final socket = await Socket.connect(host, port);
          if (alerted == null || alerted.isNotEmpty || port != nodePorts[0]) {
            return socket;
          }
          final spy = _AlertedSocket(socket);
          alerted.add(spy);
          return spy;
        },
      );
      addTearDown(client.disconnect);
      await useMemoryCryptoStore(client);
      await client.connect();
      expect(await waitForEncryption(client), isTrue);
      return client;
    }

    /// Both directions, the answer over the reply block of the first message,
    /// and the routing ACK of that message.
    Future<void> converse(
      RedPandaLightClient alice,
      RedPandaLightClient bob,
    ) async {
      final channel = await Channel.generate('protocol 24 delivery');
      final bobOh = await registerConfirmed(bob, channelId: channel.id);
      final aliceOh = await registerConfirmed(alice, channelId: channel.id);
      final sinceRegistration = Stopwatch()..start();
      alice.addChannelKeys(
        channel.id,
        channel.encryptionKey,
        counterpartOhId: bobOh.ohId,
        counterpartOhEndpoint: bobOh.serverEndpoint,
        counterpartOhSet: contactSet(bobOh),
        isChannelCreator: true,
      );
      bob.addChannelKeys(
        channel.id,
        channel.encryptionKey,
        counterpartOhId: aliceOh.ohId,
        counterpartOhEndpoint: aliceOh.serverEndpoint,
        counterpartOhSet: contactSet(aliceOh),
        isChannelCreator: false,
      );
      await waitForOhAnnounce(sinceRegistration);

      final acks = <RoutingAckUpdate>[];
      final ackSub = alice.stateUpdates.of<RoutingAckUpdate>().listen(acks.add);
      addTearDown(ackSub.cancel);
      final aliceInbox = DeliveryCollector(alice);
      final bobInbox = DeliveryCollector(bob);
      addTearDown(aliceInbox.cancel);
      addTearDown(bobInbox.cancel);

      final sent = await alice.sendMessage(
        channel.id,
        const MessageBody(text: 'to bob'),
      );
      expect(alice.lastSendHopCount, RedPandaLightClient.defaultHopCount);
      expect(alice.lastSendAckRequested, isTrue);
      await bobInbox.waitForCount(1, timeout: const Duration(seconds: 30));
      expect(bobInbox.messages.map((m) => m.body.text), ['to bob']);
      await waitFor(
        () => acks.any((a) => !a.timedOut && a.messageIdHex == sent),
        timeout: const Duration(seconds: 30),
        description: 'the routing ACK',
      );
      expect(
        acks.firstWhere((a) => a.messageIdHex == sent).status,
        RoutingAck.statusStored,
      );

      await bob.sendMessage(channel.id, const MessageBody(text: 'to alice'));
      expect(bob.lastSendViaRgb, isTrue);
      await aliceInbox.waitForCount(1, timeout: const Duration(seconds: 30));
      expect(aliceInbox.messages.map((m) => m.body.text), ['to alice']);
    }

    for (final suite in onionSuites.keys) {
      test('both directions, reply block and R-ACK under $suite', () async {
        // the other suite forbidden: nodes and clients refuse a packet of it
        final rootJson = await onionSuiteRootJson(suite, forbidOther: true);
        await network(rootJson);
        final alice = await client(rootJson);
        final bob = await client(rootJson);
        for (final (who, side) in [('Alice', alice), ('Bob', bob)]) {
          await waitForHopBundles(side, nodePorts.length, who: who);
          final taken = side.bundleHopsForTesting!.selectPath()!.suite;
          expect(onionSuiteName(taken.id), suite);
        }
        await converse(alice, bob);
      });
    }

    test('an injected Alert on one link does not stop sending', () async {
      final rootJson = await onionSuiteRootJson('O-C1', forbidOther: true);
      await network(rootJson);
      final alerted = <_AlertedSocket>[];
      final alice = await client(rootJson, alerted: alerted);
      final bob = await client(rootJson);
      await waitFor(
        () => alerted.length == 1 && alerted.single.destroyed,
        timeout: const Duration(seconds: 30),
        description: 'the alerted connection to end',
      );
      expect(alerted.single.injected, isTrue);
      await waitForHopBundles(alice, nodePorts.length, who: 'Alice');
      await waitForHopBundles(bob, nodePorts.length, who: 'Bob');
      await converse(alice, bob);
    });
  }, skip: skip);
}
