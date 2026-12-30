import 'package:hex/hex.dart';
import 'package:redpanda_light_client/src/domain/message_body.dart';
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/rendezvous_timing.dart';
import 'package:redpanda_light_client/src/garlic/garlic_builder.dart';
import 'package:redpanda_light_client/src/garlic/return_path.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';

import '../helpers/derived_registration.dart';
import '../helpers/garlic_test_utils.dart';
import '../helpers/scripted_node.dart';

/// T239: the node that sends the answer to a request is not the first hop of
/// the request's return path.
void main() {
  setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
  tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

  final key = List<int>.generate(32, (i) => i + 1);

  Future<void> until(Future<bool> Function() done, String what) async {
    final deadline = DateTime.now().add(const Duration(seconds: 30));
    while (!await done()) {
      if (DateTime.now().isAfter(deadline)) fail('timed out: $what');
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  /// Node 0 is the submit node and hosts our own mailbox.
  Future<ScriptedNetwork> network({int nodes = 1, required int relays}) async {
    final net = await ScriptedNetwork.start(
      nodeCount: nodes,
      relayCount: relays,
      // Lookups are asked again soon.
      rendezvousTiming: RendezvousTiming(
        prePublishHoldMax: const Duration(milliseconds: 400),
        pairingLookupDelays: List.filled(8, const Duration(milliseconds: 250)),
        jitter: 0,
        firstRetryFloor: Duration.zero,
        yesterdayOffsetMin: const Duration(milliseconds: 40),
        yesterdayOffsetMax: const Duration(milliseconds: 40),
      ),
    );
    addTearDown(net.client.disconnect);
    return net;
  }

  Future<void> ownMailbox(ScriptedNetwork net) async =>
      net.client.restoreOutboundHandle(
        await derivedRegistration(
          channelId: 'chan',
          serverEndpoint: net.nodes[0].endpoint,
        ),
      );

  /// The executing node and the return path of every lookup sent so far.
  Future<List<({String exit, List<String> back})>> lookups(
    ScriptedNetwork net,
  ) async {
    final keyring = [...net.relays, for (final node in net.nodes) node.hop];
    final out = <({String exit, List<String> back})>[];
    for (final packet in List.of(net.nodes[0].garlic)) {
      final peeled = await peelGarlicToExit(packet, keyring);
      if (peeled.inner[0] != GarlicBuilder.cmdRecordLookup) continue;
      final path = ReturnPathBlock.deserialize(peeled.inner.sublist(21));
      out.add((
        exit: peeled.exitNodeIdHex,
        back: [for (final hop in path.hops) HEX.encode(hop.nodeId)],
      ));
    }
    return out;
  }

  Future<ScriptedNetwork> lookingUp({required int relays}) async {
    final net = await network(relays: relays);
    await ownMailbox(net);
    net.client.addChannelKeys(
      'chan',
      key,
      channelSecret: List<int>.generate(32, (i) => 200 - i),
      isChannelCreator: false,
    );
    return net;
  }

  test('lookup: the only relay executes it, so the answer goes to the mailbox '
      'host directly', () async {
    final net = await lookingUp(relays: 1);
    await until(() async => (await lookups(net)).isNotEmpty, 'a lookup');
    final sent = (await lookups(net)).first;
    expect(sent.exit, HEX.encode(net.relays.single.nodeId));
    expect(sent.back, [HEX.encode(net.nodes[0].hop.nodeId)]);
  });

  test(
    'lookup: another relay takes the first place of the return path',
    () async {
      final net = await lookingUp(relays: 2);
      await until(() async => (await lookups(net)).length >= 6, 'six lookups');
      for (final sent in await lookups(net)) {
        expect(sent.back, hasLength(3));
        expect(sent.back.first, isNot(sent.exit));
        expect(sent.back.last, HEX.encode(net.nodes[0].hop.nodeId));
      }
    },
  );

  /// One send to a counterpart mailbox at [host] (null: address unknown);
  /// returns the delivery and our relays' and nodes' ids.
  Future<(PeeledPacket, ScriptedNetwork)> send({
    int nodes = 1,
    int? host,
  }) async {
    final net = await network(nodes: nodes, relays: 1);
    await ownMailbox(net);
    net.client.addChannelKeys(
      'chan',
      key,
      counterpartOhId: List<int>.generate(20, (i) => 100 + i),
      counterpartOhEndpoint: host == null ? null : net.nodes[host].endpoint,
      isChannelCreator: true,
    );
    await net.client.sendMessage('chan', const MessageBody(text: 'hello'));
    PeeledPacket? deliver;
    await until(() async {
      deliver = (await net.peeled())
          .where((p) => p.cmd == GarlicBuilder.cmdDeliverAcked)
          .firstOrNull;
      return deliver != null;
    }, 'an acked delivery');
    return (deliver!, net);
  }

  test('delivery: the only relay forwards to the mailbox host, which answers '
      'over our own host', () async {
    final (sent, net) = await send(nodes: 2, host: 1);
    expect(sent.route, [HEX.encode(net.relays.single.nodeId)]);
    expect(sent.returnRoute, [HEX.encode(net.nodes[0].hop.nodeId)]);
  });

  test('delivery: our own host answers, so the relay stays first', () async {
    final (sent, net) = await send(host: 0);
    expect(sent.returnRoute, [
      HEX.encode(net.relays.single.nodeId),
      HEX.encode(net.nodes[0].hop.nodeId),
    ]);
  });

  test('delivery: with the answering host unknown and no other relay, the '
      'return path is empty', () async {
    final (sent, _) = await send();
    expect(sent.returnRoute, isEmpty);
  });

  test('delivery: a host known only from the peer list does not start the '
      'return path', () async {
    final net = await network(relays: 2);
    await ownMailbox(net);
    net.client.addChannelKeys(
      'chan',
      key,
      counterpartOhId: List<int>.generate(20, (i) => 100 + i),
      counterpartOhEndpoint: '10.7.0.1:5000', // the second relay
      isChannelCreator: true,
    );
    await net.client.sendMessage('chan', const MessageBody(text: 'hello'));
    PeeledPacket? sent;
    await until(() async {
      sent = (await net.peeled())
          .where((p) => p.cmd == GarlicBuilder.cmdDeliverAcked)
          .firstOrNull;
      return sent != null;
    }, 'an acked delivery');
    expect(sent!.route, [HEX.encode(net.relays[0].nodeId)]);
    expect(sent!.returnRoute, [HEX.encode(net.nodes[0].hop.nodeId)]);
  });
}
