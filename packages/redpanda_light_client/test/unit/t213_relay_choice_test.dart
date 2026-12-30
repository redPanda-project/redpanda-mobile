import 'dart:typed_data';

import 'package:redpanda_light_client/src/domain/message_body.dart';
import 'package:test/test.dart';
import 'package:hex/hex.dart';

import 'package:redpanda_light_client/src/crypto/ratchet.dart';
import 'package:redpanda_light_client/src/domain/oh_descriptor.dart';
import 'package:redpanda_light_client/src/domain/reverse_garlic_block.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';

import '../helpers/derived_registration.dart';
import '../helpers/scripted_node.dart';
import '../helpers/wait_for.dart';

/// The connected node, hosting the mailbox of 'chan'.
const node = 'node0:5000';

final channelKey = List<int>.filled(32, 7);

/// A connected client with [relayCount] relays of a recent round trip each.
/// The first [hosting] of them host a mailbox of another channel. 'chan' has
/// [targets] partner mailboxes on nodes outside the peer list.
Future<ScriptedNetwork> start({
  required int relayCount,
  required int hosting,
  int targets = 1,
}) async {
  final net = await ScriptedNetwork.start(relayCount: relayCount);
  addTearDown(net.client.disconnect);
  net.client.addChannelKeys(
    'chan',
    channelKey,
    counterpartOhSet: [
      for (var i = 0; i < targets; i++)
        OHDescriptor(
          serverEndpoint: 'elsewhere$i:1',
          handleId: List<int>.filled(20, 9 + i),
          authPublicKey: Uint8List(32),
        ),
    ],
    isChannelCreator: true,
  );
  await net.client.restoreOutboundHandle(
    await derivedRegistration(channelId: 'chan', serverEndpoint: node),
  );
  net.client.nodeScorerForTesting.recordSuccess([
    for (final hop in net.relays) HEX.encode(hop.nodeId),
  ], 10);
  for (var i = 0; i < relayCount; i++) {
    if (i < hosting) {
      await net.client.restoreOutboundHandle(
        await derivedRegistration(
          channelId: 'other$i',
          serverEndpoint: '10.7.0.$i:5000',
        ),
      );
    }
  }
  return net;
}

Set<String> ids(ScriptedNetwork net, int from, int to) => {
  for (final hop in net.relays.sublist(from, to)) HEX.encode(hop.nodeId),
};

void main() {
  setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
  tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

  test('forward route, return path and reply block leave own mailbox hosts '
      'out', () async {
    final net = await start(relayCount: 6, hosting: 3);
    final others = ids(net, 3, 6);

    await net.client.sendMessage('chan', const MessageBody(text: 'hello'));
    await waitFor(() => net.nodes.single.garlic.isNotEmpty);

    final sent = (await net.peeled()).single;
    expect(sent.route.toSet(), others);
    // Both ways back end at the host of the mailbox of this channel.
    final closing = HEX.encode(net.nodes.single.hop.nodeId);
    expect(sent.returnRoute.last, closing);
    expect(sent.returnRoute.toSet(), {...others, closing});

    final partner = await RatchetSession.create(
      channelKey: channelKey,
      isChannelCreator: false,
    );
    final message = await partner.decrypt(sent.payload, 'chan');
    final block = ReverseGarlicBlock.deserialize(message.replyPath!);
    expect(
      {for (final hop in block.hops) HEX.encode(hop.nodeId)},
      {...others, closing},
    );
  });

  test('a second route to the partner keeps three hops apart from the '
      'first', () async {
    final net = await start(relayCount: 7, hosting: 3, targets: 2);

    await net.client.sendMessage('chan', const MessageBody(text: 'hello'));
    await waitFor(() => net.nodes.single.garlic.length == 2);

    final routes = [for (final p in await net.peeled()) p.route.toSet()];
    final others = ids(net, 3, 7);
    final first = routes.firstWhere(others.containsAll);
    final second = routes.firstWhere((r) => r != first);
    expect(first, hasLength(3));
    expect(second, hasLength(3));
    expect(second.intersection(first), isEmpty);
  });

  /// Five connected nodes; the first of them submits, [host] is another one.
  Future<(ScriptedNetwork, ScriptedNode, List<ScriptedNode>)> five() async {
    final net = await ScriptedNetwork.start(nodeCount: 5, relayCount: 3);
    addTearDown(net.client.disconnect);
    final submit = net.client.activePeerAddresses.first;
    final rest = [
      for (final n in net.nodes)
        if (n.endpoint != submit) n,
    ];
    net.client.addChannelKeys(
      'chan',
      channelKey,
      counterpartOhSet: [
        OHDescriptor(
          serverEndpoint: 'elsewhere:1',
          handleId: List<int>.filled(20, 9),
          authPublicKey: Uint8List(32),
        ),
      ],
      isChannelCreator: true,
    );
    return (net, rest.first, rest.sublist(1));
  }

  Future<void> ownMailbox(
    ScriptedNetwork net,
    String channel,
    String at,
  ) async {
    await net.client.restoreOutboundHandle(
      await derivedRegistration(channelId: channel, serverEndpoint: at),
    );
  }

  /// The forward routes of 20 messages.
  Future<List<Set<String>>> routes(ScriptedNetwork net) async {
    for (var i = 0; i < 20; i++) {
      await net.client.sendMessage('chan', MessageBody(text: 'hello $i'));
    }
    int count() => net.nodes.fold(0, (sum, n) => sum + n.garlic.length);
    await waitFor(() => count() == 20);
    return [for (final p in await net.peeled()) p.route.toSet()];
  }

  test('connected nodes count as known to work', () async {
    final (net, host, others) = await five();
    await ownMailbox(net, 'chan', host.endpoint);
    for (var i = 0; i < 3; i++) {
      await ownMailbox(net, 'other$i', '10.7.0.$i:5000');
    }

    final expected = {for (final n in others) HEX.encode(n.hop.nodeId)};
    expect(await routes(net), everyElement(equals(expected)));
  });

  test(
    'a mailbox host is left out by the identity of its connection',
    () async {
      final (net, host, others) = await five();
      await ownMailbox(net, 'other', host.endpoint);
      // The directory lists the host's identity under a further address only.
      final entry = net.directory.getPeer(host.endpoint)!;
      net.directory.updatePeer(
        '10.7.1.1:5000',
        nodeId: entry.nodeId,
        encryptionPublicKey: entry.encryptionPublicKey,
      );
      net.directory.updatePeer(host.endpoint, nodeId: 'ee' * 20);

      final expected = {for (final n in others) HEX.encode(n.hop.nodeId)};
      expect(await routes(net), everyElement(equals(expected)));
    },
  );
}
