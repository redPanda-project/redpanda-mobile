// Unanswered fetches pause the asking. A lost connection to the node and
// opening the app end the pause; the counts stay, so one more unanswered
// fetch starts it again.

import 'dart:io';

import 'package:test/test.dart';

import 'package:redpanda_light_client/src/crypto/oh_id.dart';
import 'package:redpanda_light_client/src/crypto/oh_keypair.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';

import '../helpers/scripted_node.dart';
import '../helpers/wait_for.dart';

/// Far below the pause of [_pause], far above a redial and the catch-up poll.
const _soon = Duration(seconds: 30);

Future<ScriptedNetwork> _network({
  int nodes = 1,
  Future<List<InternetAddress>> Function(String host)? lookup,
}) async {
  final net = await ScriptedNetwork.start(
    nodeCount: nodes,
    fetchResponseTimeout: const Duration(milliseconds: 500),
    lookup: lookup,
  );
  addTearDown(net.client.disconnect);
  return net;
}

Future<void> _connected(ScriptedNetwork net) async {
  await waitFor(
    () => net.client.activePeerAddresses.length == net.nodes.length,
    timeout: _soon,
    description: 'connected',
  );
  // The node ids arrive right after the magic.
  await Future<void>.delayed(const Duration(milliseconds: 100));
}

/// A mailbox at [node] whose fetches went unanswered often enough for a pause
/// of a minute.
Future<OHRegistration> _pause(
  ScriptedNetwork net,
  ScriptedNode node, {
  String? endpoint,
}) async {
  final keypair = await OHKeypair.generate();
  final mailbox = OHRegistration(
    ohId: OhId.derive(keypair.publicKeyBytes),
    keypair: keypair,
    expiresAtMs: DateTime.now()
        .add(const Duration(days: 7))
        .millisecondsSinceEpoch,
    channelId: 'chan',
    serverEndpoint: endpoint ?? node.endpoint,
  );
  node.answersFetch = false;
  await net.client.restoreOutboundHandle(mailbox);
  for (var i = 0; i < 4; i++) {
    // Past the pause of the fetch before.
    net.elapsedOffset += const Duration(seconds: 301);
    await _connected(net);
    await net.client.fetchMessages(mailbox);
  }
  await _connected(net);
  return mailbox;
}

/// Asks for [mailbox] and expects the pause to keep the request back.
Future<void> _expectPaused(
  ScriptedNetwork net,
  ScriptedNode node,
  OHRegistration mailbox,
) async {
  final before = node.fetches.length;
  await net.client.fetchMessages(mailbox);
  // Also covers the catch-up poll a second after a reconnect.
  await Future<void>.delayed(const Duration(seconds: 2));
  expect(node.fetches, hasLength(before));
}

Future<void> _fetched(ScriptedNode node, int before) => waitFor(
  () => node.fetches.length > before,
  timeout: _soon,
  description: 'the mailbox is fetched again',
);

void main() {
  setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
  tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

  for (final nodes in [1, 2]) {
    test(
      'a connection the node closed ends the pause ($nodes node(s))',
      () async {
        final net = await _network(nodes: nodes);
        final node = net.nodes.first;
        final mailbox = await _pause(net, node);
        await _expectPaused(net, node, mailbox);

        final before = node.fetches.length;
        node.answersFetch = true;
        node.destroy();

        await _fetched(node, before);
      },
    );
  }

  test('opening the app ends the pause', () async {
    final net = await _network();
    final node = net.nodes.single;
    final mailbox = await _pause(net, node);
    await _expectPaused(net, node, mailbox);

    final before = node.fetches.length;
    node.answersFetch = true;
    net.client.onResume();

    await _fetched(node, before);
  });

  test('a silent node is asked once per ended pause', () async {
    final net = await _network();
    final node = net.nodes.single;
    // Our own redials did not end the pause.
    final mailbox = await _pause(net, node);
    await _expectPaused(net, node, mailbox);

    for (final end in [node.destroy, net.client.onResume]) {
      final before = node.fetches.length;
      final connections = node.connections;
      end();
      await _fetched(node, before);
      // The unanswered fetch drops the connection once more.
      await waitFor(
        () => node.connections > connections,
        timeout: _soon,
        description: 'redialed',
      );
      await _connected(net);
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(node.fetches, hasLength(before + 1));
      await _expectPaused(net, node, mailbox);
    }
  });

  test('a mailbox known by IP, its node connected under a name', () async {
    const ip = '10.9.0.1';
    final net = await _network(
      lookup: (host) async => [if (host == 'node0') InternetAddress(ip)],
    );
    final node = net.nodes.single;
    final mailbox = await _pause(net, node, endpoint: '$ip:5000');
    await _expectPaused(net, node, mailbox);

    final before = node.fetches.length;
    node.answersFetch = true;
    node.destroy();

    await _fetched(node, before);
  });

  test('losing another node does not end the pause', () async {
    final net = await _network(nodes: 2);
    final [node, other] = net.nodes;
    final mailbox = await _pause(net, node);
    await _expectPaused(net, node, mailbox);

    final fetches = node.fetches.length;
    final connections = other.connections;
    other.destroy();
    await waitFor(
      () => other.connections > connections,
      timeout: _soon,
      description: 'the other node redialed',
    );
    await _connected(net);

    await _expectPaused(net, node, mailbox);
    expect(node.fetches, hasLength(fetches));
  });
}
