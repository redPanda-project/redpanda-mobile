/// Relays that went down after the client was connected to them.
library;

import 'package:redpanda_light_client/src/domain/message_body.dart';
import 'package:hex/hex.dart';
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/failed_dials.dart';
import 'package:redpanda_light_client/src/domain/oh_descriptor.dart';
import 'package:redpanda_light_client/src/garlic/hop_selector.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';
import 'package:redpanda_light_client/src/peer_repository.dart';

import '../helpers/scripted_node.dart';
import '../helpers/wait_for.dart';

const _a = '10.0.0.1:1';
const _b = '10.0.0.2:1';

void main() {
  group('record', () {
    var now = DateTime(2026);
    late FailedDials dials;

    setUp(() {
      dials = FailedDials(() => now);
      dials.connected(_a, nodeId: 'a');
      dials.connected(_b, nodeId: 'b');
    });

    Set<String> down({bool failed = false}) =>
        dials.downNodes(failedDialsToo: failed);

    void later(Duration time) => now = now.add(time);

    test('a broken connection counts once another one delivers data', () {
      dials.lost(_a);
      expect(down(), isEmpty);
      later(const Duration(seconds: 1));
      dials.heard(_b);
      expect(down(), {'a'});
    });

    test('the own dead spot marks nobody', () {
      dials.lost(_a);
      dials.lost(_b);
      later(FailedDials.proofWithin + const Duration(seconds: 1));
      dials.heard(_a);
      dials.heard(_b);
      expect(down(), isEmpty);
      // neither do dials that fail meanwhile
      dials.dialFailed(_a, since: now.add(const Duration(seconds: 1)));
      expect(down(failed: true), isEmpty);
    });

    test('a later proven failed dial confirms a broken connection', () {
      dials.lost(_a);
      later(const Duration(minutes: 1));
      dials.dialFailed(_a, since: now);
      expect(down(), isEmpty);
      dials.heard(_b);
      expect(down(), {'a'});
    });

    /// A dial to [address] that fails while another connection stays up.
    void missed(String address) {
      dials.dialFailed(address, since: now);
      later(const Duration(seconds: 1));
      dials.heard(address == _b ? _a : _b);
    }

    test('failed dials alone count only when asked for', () {
      missed(_a);
      expect(down(), isEmpty);
      expect(down(failed: true), {'a'});
    });

    test('a node is back as soon as it connects', () {
      missed(_a);
      dials.lost(_a);
      dials.heard(_b);
      dials.connected(_a, nodeId: 'a');
      expect(down(failed: true), isEmpty);
    });

    test('an address without a connection of ours says nothing', () {
      missed('10.9.9.9:1');
      dials.lost('10.9.9.8:1');
      dials.heard(_b);
      expect(down(failed: true), isEmpty);
    });

    test('a node with another address left alone is not down', () {
      dials.connected('10.0.0.3:1', nodeId: 'a');
      dials.lost(_a);
      dials.heard(_b);
      expect(down(), isEmpty);
    });

    test('a broken connection is forgotten like a failed dial', () {
      dials.lost(_a);
      dials.heard(_b);
      later(FailedDials.memory);
      expect(down(), isEmpty);
    });

    const all = [_a, _b, '10.0.0.3:1', '10.0.0.4:1'];

    /// Connects all four and lets each connection break.
    void allLost() {
      for (final address in all) {
        dials.connected(address, nodeId: address);
      }
      later(const Duration(minutes: 1));
      all.forEach(dials.lost);
    }

    test('the first node back after an outage marks nobody', () {
      allLost();
      later(const Duration(seconds: 2));
      dials.connected(_a, nodeId: _a);
      dials.heard(_a);
      expect(down(), isEmpty);
    });

    test('nor do the dials that failed during the outage', () {
      allLost();
      for (final address in all) {
        dials.dialFailed(address, since: now);
      }
      later(const Duration(seconds: 2));
      dials.connected(_a, nodeId: _a);
      dials.heard(_a);
      expect(down(failed: true), isEmpty);
      // a dial that begins with that connection up does count
      missed(_b);
      expect(down(failed: true), {_b});
    });

    test('a connection that came up during a dial proves nothing', () {
      dials.closed(_b);
      dials.dialFailed(_a, since: now);
      later(const Duration(seconds: 1));
      dials.connected(_b, nodeId: 'b');
      dials.heard(_b);
      expect(down(failed: true), isEmpty);
    });

    test('one dead relay of four is marked while the others stay up', () {
      for (final address in all) {
        dials.connected(address, nodeId: address);
      }
      later(const Duration(minutes: 1));
      dials.lost(all.last);
      later(const Duration(seconds: 1));
      dials.heard(_b);
      expect(down(), {all.last});
    });
  });

  group('choice', () {
    List<String> choose(int nodes, Set<String> down) => HopSelector(
      InMemoryPeerRepository(),
      downNodes: () => down,
    ).choose([for (var i = 0; i < nodes; i++) '0$i'], count: 3);

    test('a down node is left out while the others fill a path', () {
      for (var i = 0; i < 50; i++) {
        expect(choose(4, {'00'}), isNot(contains('00')));
      }
    });

    test('never fewer hops because of it', () {
      expect(choose(3, {'00'}), hasLength(3));
      expect(choose(4, {'00', '01'}), hasLength(3));
    });
  });

  group('client', () {
    setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
    tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

    /// Five connected nodes; the victim is one the client does not submit
    /// through, so four relays are left to choose from.
    Future<(ScriptedNetwork, ScriptedNode, ScriptedNode)> start() async {
      final net = await ScriptedNetwork.start(nodeCount: 5, relayCount: 0);
      addTearDown(net.client.disconnect);
      net.client.addChannelKeys(
        'chan',
        List<int>.filled(32, 7),
        counterpartOhSet: [
          OHDescriptor(
            serverEndpoint: 'elsewhere:1',
            handleId: List<int>.filled(20, 9),
            authPublicKey: net.nodes.first.hop.keys.publicKey,
          ),
        ],
        isChannelCreator: true,
      );
      await net.client.sendMessage('chan', const MessageBody(text: 'first'));
      await waitFor(() => net.nodes.any((n) => n.garlic.isNotEmpty));
      final submit = net.nodes.firstWhere((n) => n.garlic.isNotEmpty);
      for (final node in net.nodes) {
        node.garlic.clear();
      }
      final others = [
        for (final node in net.nodes)
          if (node != submit) node,
      ];
      return (net, others.first, others.last);
    }

    /// The share of 40 sends whose path goes through [victim].
    Future<double> share(ScriptedNetwork net, ScriptedNode victim) async {
      for (final node in net.nodes) {
        node.garlic.clear();
      }
      for (var i = 0; i < 40; i++) {
        await net.client.sendMessage('chan', MessageBody(text: 'hello $i'));
      }
      int count() => net.nodes.fold(0, (sum, n) => sum + n.garlic.length);
      await waitFor(() => count() == 40);
      final id = HEX.encode(victim.hop.nodeId);
      final packets = await net.peeled();
      return packets.where((p) => p.route.contains(id)).length / packets.length;
    }

    Future<void> gone(ScriptedNetwork net, ScriptedNode node) => waitFor(
      () => !net.client.activePeerAddresses.contains(node.endpoint),
      description: 'the connection to be gone',
    );

    test('a relay that dies is left out until it is back', () async {
      final (net, victim, other) = await start();
      victim.reachable = false;
      victim.destroy();
      await gone(net, victim);
      other.sendNotify(List<int>.filled(20, 1));
      await pumpEventQueue();

      final after = await share(net, victim);
      printOnFailure('share through the dead relay: $after');
      expect(after, 0);

      victim.reachable = true;
      await waitFor(
        () => net.client.activePeerAddresses.contains(victim.endpoint),
        timeout: const Duration(seconds: 20),
        description: 'the redial',
      );
      expect(await share(net, victim), greaterThan(0.4));
    });

    // On protocol 23 failed dials alone do not count, so nothing does here.
    test('a connection the client ends itself marks nobody', () async {
      final (net, victim, other) = await start();
      victim.reachable = false;
      net.client.replacePeerForTesting(victim.endpoint);
      await gone(net, victim);
      final dials = net.dialled.length;
      await waitFor(
        () => net.dialled.skip(dials).contains(victim.endpoint),
        description: 'the redial',
      );
      other.sendNotify(List<int>.filled(20, 1));
      await pumpEventQueue();

      expect(net.client.downNodesForTesting, isEmpty);
    });
  });
}
