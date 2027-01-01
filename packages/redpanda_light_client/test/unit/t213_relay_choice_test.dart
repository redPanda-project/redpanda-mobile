import 'dart:typed_data';

import 'package:redpanda_light_client/src/domain/message_body.dart';
import 'package:test/test.dart';
import 'package:hex/hex.dart';

import 'package:redpanda_light_client/src/crypto/ratchet.dart';
import 'package:redpanda_light_client/src/diagnostics/diag_catalogue.dart';
import 'package:redpanda_light_client/src/diagnostics/rp_diag.dart';
import 'package:redpanda_light_client/src/domain/oh_descriptor.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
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

  group('an entry of its own for each copy', copyEntries);
}

/// Three connected nodes by default, the first being the usual entry. 'chan'
/// has three partner mailboxes, at [hosts] where given. The own mailbox is on a
/// node which is not connected.
Future<ScriptedNetwork> copies({
  int nodeCount = 3,
  int relayCount = 9,
  List<String> Function(ScriptedNetwork net)? hosts,
}) async {
  final net = await ScriptedNetwork.start(
    nodeCount: nodeCount,
    relayCount: relayCount,
  );
  addTearDown(net.client.disconnect);
  final at = hosts?.call(net) ?? const <String>[];
  net.client.addChannelKeys(
    'chan',
    channelKey,
    counterpartOhSet: [
      // ids of the current form, whose routes do not have to end at the host
      for (var i = 0; i < 3; i++)
        OHDescriptor(
          serverEndpoint: i < at.length ? at[i] : 'elsewhere$i:1',
          handleId: mailboxOfCopy(i),
          authPublicKey: List<int>.filled(32, 9 + i),
        ),
    ],
    isChannelCreator: true,
  );
  await net.client.restoreOutboundHandle(
    await derivedRegistration(channelId: 'chan', serverEndpoint: 'mine:1'),
  );
  return net;
}

/// The mailbox of the contact which copy [i] goes to.
List<int> mailboxOfCopy(int i) =>
    OHRegistration.idFor(List<int>.filled(32, 9 + i), protocol24: false);

bool isFirstCopy(PeeledPacket packet) =>
    HEX.encode(packet.ohId) == HEX.encode(mailboxOfCopy(0));

/// The connected nodes of [net], the usual entry first.
List<ScriptedNode> inOrder(ScriptedNetwork net) => [
  for (final address in net.client.activePeerAddresses)
    net.nodes.firstWhere((n) => n.endpoint == address),
];

List<int> handed(ScriptedNetwork net) => [
  for (final node in inOrder(net)) node.garlic.length,
];

Future<void> send(ScriptedNetwork net, int packets) async {
  await net.client.sendMessage('chan', const MessageBody(text: 'hello'));
  await waitFor(() => handed(net).fold(0, (a, b) => a + b) == packets);
}

void copyEntries() {
  test('an entry which swallows all it is given costs one copy only', () async {
    final events = <DiagEvent>[];
    final previous = RpDiag.sink;
    RpDiag.sink = events.add;
    RpDiag.setEnabled(true);
    addTearDown(() {
      RpDiag.setEnabled(false);
      RpDiag.sink = previous;
    });
    final net = await copies();

    await send(net, 3);

    // The usual entry passes nothing on; no time passes for an R-ACK.
    final others = inOrder(net).sublist(1);
    final keyring = [...net.relays, for (final n in net.nodes) n.hop];
    final arriving = [
      for (final node in others)
        for (final packet in node.garlic) await peel(packet, keyring),
    ];
    expect(arriving, hasLength(2));
    final partner = await RatchetSession.create(
      channelKey: channelKey,
      isChannelCreator: false,
    );
    final message = await partner.decrypt(arriving.first.payload, 'chan');
    expect(message.content, 'hello');
    // The diagnostics name the entry of each copy.
    expect(
      {
        for (final e in events)
          if (e.name == DiagEvt.sendAttempt) e.attrs[DiagKey.submit],
      },
      {for (final n in net.nodes) n.endpoint},
    );
  });

  test('with enough relays no entry is a hop of any copy', () async {
    final net = await copies();
    for (var i = 0; i < 10; i++) {
      await send(net, 3 * (i + 1));
    }

    final entries = {for (final n in net.nodes) HEX.encode(n.hop.nodeId)};
    for (final packet in await net.peeled()) {
      expect(packet.route, hasLength(3));
      expect(packet.route.toSet().intersection(entries), isEmpty);
      expect(packet.returnRoute.toSet().intersection(entries), isEmpty);
    }
  });

  test('with an own mailbox host connected, entries relay while too few '
      'others are proven', () async {
    final net = await copies(nodeCount: 5);
    final nodes = inOrder(net);
    await net.client.restoreOutboundHandle(
      await derivedRegistration(
        channelId: 'other',
        serverEndpoint: nodes[4].endpoint,
      ),
    );

    await send(net, 3);

    // The other two entries and the one further node: the connected ones are
    // all that is proven.
    final first = (await net.peeled()).singleWhere(isFirstCopy);
    expect(first.route.toSet(), {
      for (final node in nodes.sublist(1, 4)) HEX.encode(node.hop.nodeId),
    });
  });

  test('relays known to be bad do not move up for the entries', () async {
    final net = await copies(relayCount: 3);
    final bad = ids(net, 1, 3);
    for (var i = 0; i < 20; i++) {
      net.client.nodeScorerForTesting.recordFailure(bad.toList());
    }

    for (var i = 0; i < 20; i++) {
      await send(net, 3 * (i + 1));
    }

    final first = (await net.peeled()).where(isFirstCopy);
    expect(first, hasLength(20));
    for (final packet in first) {
      expect(packet.route, hasLength(3));
      expect(packet.route.toSet().intersection(bad), isEmpty);
      expect(packet.returnRoute.toSet().intersection(bad), isEmpty);
    }
  });

  test('a node of the contact known by another address takes no further '
      'copy', () async {
    late final String alias;
    final net = await copies(
      hosts: (net) {
        final host = inOrder(net)[1];
        alias = 'alias:1';
        net.directory.updatePeer(
          alias,
          nodeId: HEX.encode(host.hop.nodeId),
          encryptionPublicKey: HEX.encode(host.hop.keys.publicKey),
        );
        return ['elsewhere0:1', alias];
      },
    );

    await send(net, 3);

    expect(handed(net), [2, 0, 1]);
  });

  test('a further entry with nothing to relay through is not used', () async {
    final net = await copies(
      nodeCount: 2,
      relayCount: 0,
      hosts: (net) => ['elsewhere0:1', inOrder(net)[0].endpoint],
    );

    await send(net, 3);

    expect(handed(net), [3, 0]);
  });

  test('without enough relays the paths keep their length', () async {
    final net = await copies(relayCount: 0);

    await send(net, 3);

    final packets = await net.peeled();
    // The other two nodes are all there is to relay through.
    expect(packets.map((p) => p.route.length), [2, 2, 2]);
    expect(packets.map((p) => p.returnRoute.length), [2, 2, 2]);
  });

  test('fewer nodes than copies: the rest go to the usual entry', () async {
    final two = await copies(nodeCount: 2);
    await send(two, 3);
    expect(handed(two), [2, 1]);

    final one = await copies(nodeCount: 1);
    await send(one, 3);
    expect(handed(one), [3]);
  });

  test('a node hosting a mailbox of the contact takes no further '
      'copy', () async {
    final net = await copies(
      hosts: (net) => ['elsewhere0:1', inOrder(net)[1].endpoint],
    );

    await send(net, 3);

    expect(handed(net), [2, 0, 1]);
  });

  test('a reply over the reply path goes to the usual entry', () async {
    final net = await copies();
    final block = ReverseGarlicBlock(
      expiryTs: DateTime.now()
          .add(const Duration(hours: 1))
          .millisecondsSinceEpoch,
      sessionTag: List<int>.filled(16, 5),
      ohId: List<int>.filled(20, 30),
      hops: [for (final hop in net.relays.take(3)) hop.asGarlicHop],
    );
    net.client.addChannelKeys(
      'reply',
      channelKey,
      isChannelCreator: false,
      pendingRgbHex: HEX.encode(block.serialize()),
    );

    await net.client.sendMessage('reply', const MessageBody(text: 'back'));
    await waitFor(() => handed(net).any((n) => n > 0));

    expect(net.client.lastSendViaRgb, isTrue);
    expect(handed(net), [1, 0, 0]);
  });

  test('a picture piece goes to the usual entry', () async {
    final net = await copies();

    for (var turn = 0; turn < 3; turn++) {
      await net.client.sendPicturePiece(
        'chan',
        Uint8List(100)..[0] = 0x07,
        turn: turn,
      );
    }
    await waitFor(() => handed(net).fold(0, (a, b) => a + b) == 3);

    expect(handed(net), [3, 0, 0]);
  });
}
