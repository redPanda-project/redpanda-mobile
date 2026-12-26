import 'dart:typed_data';

import 'package:hex/hex.dart';
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/failed_dials.dart';
import 'package:redpanda_light_client/src/domain/oh_descriptor.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';

import '../helpers/scripted_node.dart';
import '../helpers/wait_for.dart';

/// A relay of the scripted network, known and never reachable.
const relay = '10.7.0.0:5000';

void main() {
  setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
  tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

  group('record', () {
    var now = DateTime(2026);
    late FailedDials dials;

    setUp(() => dials = FailedDials(() => now));

    void fail(String address, int times) {
      for (var i = 0; i < times; i++) {
        dials.failed(address);
      }
    }

    test('three failures mark an address until it connects', () {
      fail(relay, 2);
      expect(dials.failing(relay), isFalse);
      fail(relay, 1);
      expect(dials.failing(relay), isTrue);
      dials.connected(relay);
      expect(dials.failing(relay), isFalse);
    });

    test('failures are forgotten one hour after the last one', () {
      fail(relay, 3);
      now = now.add(const Duration(minutes: 59));
      expect(dials.failing(relay), isTrue);
      now = now.add(const Duration(minutes: 1));
      expect(dials.failing(relay), isFalse);
      fail(relay, 1);
      expect(dials.failing(relay), isFalse);
    });

    test('an address the client cannot dial is not judged', () {
      for (final address in [
        '[2001:db8::1]:5000',
        '2001:db8::1:5000',
        'fe80::1',
        'name',
      ]) {
        fail(address, 3);
        expect(dials.failing(address), isNull, reason: address);
      }
    });
  });

  // Each dial waits for a tick of the connection routine (3 s in production).
  const checkInterval = Duration(milliseconds: 300);

  /// Lets the client dial [address] again until it was dialled [times] more.
  Future<void> redials(ScriptedNetwork net, String address, int times) async {
    int count() => net.dialled.where((a) => a == address).length;
    final target = count() + times;
    while (count() < target) {
      final before = count();
      net.clockOffset += const Duration(minutes: 1);
      await waitFor(
        () => count() > before,
        timeout: const Duration(seconds: 20),
        description: 'another dial',
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }

  test('failed dials count while another connection is up', () async {
    final net = await ScriptedNetwork.start(
      relayCount: 1,
      connectionCheckInterval: checkInterval,
    );
    addTearDown(net.client.disconnect);

    await redials(net, relay, 3);

    expect(net.client.dialFailingForTesting(relay), isTrue);
  });

  test('failed dials without any connection are not counted', () async {
    final net = await ScriptedNetwork.start(
      relayCount: 1,
      connectionCheckInterval: checkInterval,
    );
    addTearDown(net.client.disconnect);
    net.nodes.single
      ..reachable = false
      ..destroy();

    await redials(net, relay, 4);

    expect(net.client.dialFailingForTesting(relay), isFalse);
  });

  test('a relay whose dials keep failing is left out of a route', () async {
    // Three connected nodes besides the submitting one, and one relay.
    final net = await ScriptedNetwork.start(
      nodeCount: 4,
      relayCount: 1,
      connectionCheckInterval: checkInterval,
    );
    addTearDown(net.client.disconnect);
    net.client.addChannelKeys(
      'chan',
      List<int>.filled(32, 7),
      counterpartOhSet: [
        OHDescriptor(
          serverEndpoint: 'elsewhere:1',
          handleId: List<int>.filled(20, 9),
          authPublicKey: Uint8List(32),
        ),
      ],
      isChannelCreator: true,
    );

    await redials(net, relay, 3);
    for (var i = 0; i < 20; i++) {
      await net.client.sendMessage('chan', 'hello $i');
    }
    int count() => net.nodes.fold(0, (sum, n) => sum + n.garlic.length);
    await waitFor(() => count() == 20);

    final gone = HEX.encode(net.relays.single.nodeId);
    for (final packet in await net.peeled()) {
      expect(packet.route, isNot(contains(gone)));
    }
  });

  test('a dropped connection is not a failed dial', () async {
    final net = await ScriptedNetwork.start(
      nodeCount: 2,
      relayCount: 0,
      connectionCheckInterval: checkInterval,
    );
    addTearDown(net.client.disconnect);
    final dropped = net.nodes.last;
    dropped
      ..reachable = false
      ..destroy();

    await redials(net, dropped.endpoint, 2);
    expect(net.client.dialFailingForTesting(dropped.endpoint), isFalse);
    await redials(net, dropped.endpoint, 1);
    expect(net.client.dialFailingForTesting(dropped.endpoint), isTrue);
  });
}
