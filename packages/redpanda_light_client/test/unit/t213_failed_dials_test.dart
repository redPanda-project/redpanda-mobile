import 'dart:typed_data';

import 'package:redpanda_light_client/src/domain/message_body.dart';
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

    test('a failure counts if another connection was heard since the dial', () {
      final since = now;
      dials.heard('other');
      for (var i = 0; i < 3; i++) {
        dials.dialFailed(relay, since: since);
      }
      expect(dials.failing(relay), isTrue);
    });

    test('what was heard before the dial, or over itself, proves nothing', () {
      dials.heard('other');
      now = now.add(const Duration(seconds: 1));
      for (var i = 0; i < 3; i++) {
        dials.dialFailed(relay, since: now);
        dials.heard(relay);
      }
      expect(dials.failing(relay), isFalse);
    });

    test('an unproven failure counts once, if data arrives soon', () {
      void failThenHear(Duration later) {
        now = now.add(const Duration(seconds: 1));
        dials.dialFailed(relay, since: now);
        now = now.add(later);
        dials.heard('other');
        dials.heard('other');
      }

      // in a dead spot many dials fail; the data after it counts one
      for (var i = 0; i < 3; i++) {
        dials.dialFailed(relay, since: now);
      }
      failThenHear(FailedDials.proofWithin);
      failThenHear(FailedDials.proofWithin);
      expect(dials.failing(relay), isFalse);
      failThenHear(FailedDials.proofWithin + const Duration(seconds: 1));
      expect(dials.failing(relay), isFalse);
      failThenHear(Duration.zero);
      expect(dials.failing(relay), isTrue);
    });

    test('connecting or clearing drops an unproven failure', () {
      fail(relay, 2);
      dials.dialFailed(relay, since: now);
      dials.clear();
      dials.heard('other');
      expect(dials.failing(relay), isFalse);
      dials.dialFailed(relay, since: now.add(const Duration(seconds: 1)));
      dials.connected(relay);
      fail(relay, 2);
      dials.heard('other');
      expect(dials.failing(relay), isFalse);
    });
  });

  // Each dial waits for a tick of the connection routine (3 s in production).
  const checkInterval = Duration(milliseconds: 300);

  /// Lets the client dial [address] again until it was dialled [times] more.
  /// With [heard] the other nodes send a pong after each dial, as they do
  /// while we are online (the plaintext transport of the tests never pings).
  Future<void> redials(
    ScriptedNetwork net,
    String address,
    int times, {
    bool heard = true,
  }) async {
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
      if (heard) {
        for (final node in net.nodes) {
          if (node.endpoint != address && node.reachable) node.reply([6]);
        }
        await Future<void>.delayed(Duration.zero);
      }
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

  test('failed dials in a dead spot are not counted', () async {
    final net = await ScriptedNetwork.start(
      relayCount: 1,
      connectionCheckInterval: checkInterval,
    );
    addTearDown(net.client.disconnect);

    // the connection looks usable, and nothing arrives on it
    await redials(net, relay, 4, heard: false);

    expect(net.client.activePeerAddresses, hasLength(1));
    expect(net.client.dialFailingForTesting(relay), isFalse);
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
      await net.client.sendMessage('chan', MessageBody(text: 'hello $i'));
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
