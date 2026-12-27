/// One protocol-24 connection of the dialing side (`Link24`) against the small
/// node of `helpers/node24.dart`, with a fake clock.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/identity/identity.dart';
import 'package:redpanda_light_client/src/crypto/policy/policy.dart';
import 'package:redpanda_light_client/src/crypto/provider/standard_crypto_provider.dart';
import 'package:redpanda_light_client/src/crypto/suite/suite.dart';
import 'package:redpanda_light_client/src/network/v24/frame_reader.dart';
import 'package:redpanda_light_client/src/network/v24/frame_type.dart';
import 'package:redpanda_light_client/src/network/v24/handshake.dart';
import 'package:redpanda_light_client/src/network/v24/handshake_failure.dart';
import 'package:redpanda_light_client/src/network/v24/link24.dart';
import 'package:test/test.dart';

import '../crypto_core/support/policy_fixtures.dart';
import '../helpers/fake_time.dart';
import '../helpers/node24.dart';

late TestPolicies _signer;
late Node24Identity _identity;
late Uint8List _baseline;

class _Link {
  _Link._(this.node);

  final Node24 node;
  late final Link24 link;
  final FakeTime time = FakeTime(
    DateTime.fromMillisecondsSinceEpoch(node24Now * 1000),
  );

  /// What the client wrote and the node has not read.
  final List<Uint8List> written = [];

  /// The node's answers the client has not read.
  final List<Uint8List> answers = [];

  bool connected = false;
  final List<(Command24, Uint8List)> commands = [];
  final List<int> latencies = [];
  String? closedWith;

  static Future<_Link> start() async {
    final registry = SuiteRegistry.standard(StandardCryptoProvider());
    final service = await PolicyService.create(
      _signer.registry,
      TrustedRoot(_signer.profile(testnetProfile), 1, _baseline),
      MemoryPolicyStore(),
    );
    final wire = _Link._(Node24(_identity, epoch: 1, signedPolicy: _baseline));
    wire.link = Link24(
      environment: HandshakeEnvironment(
        registry: registry,
        currentPolicy: () => service.current,
        acceptPolicy: service.accept,
        bundles: BundleVerifier(
          registry: registry,
          unixSeconds: () => node24Now,
          acceptsSigSet: (ids) => service.current.acceptsSigSet(ids),
        ),
        random: StandardCryptoProvider().random,
      ),
      write: wire.written.add,
      onConnected: (_) => wire.connected = true,
      onCommand: (command, body) => wire.commands.add((command, body)),
      onLatency: wire.latencies.add,
      onClosed: (reason) => wire.closedWith = reason,
      now: wire.time.clock,
      createTimer: wire.time.create,
    )..start();
    await pumpEventQueue();
    return wire;
  }

  /// Takes what the client wrote to the node.
  Future<void> toNode() async {
    await pumpEventQueue();
    while (written.isNotEmpty) {
      final answer = await node.receive(written.removeAt(0));
      if (answer.isNotEmpty) answers.add(answer);
      await pumpEventQueue();
    }
  }

  /// Takes the node's answers to the client.
  Future<void> toClient() async {
    while (answers.isNotEmpty) {
      await link.receive(answers.removeAt(0));
    }
    await pumpEventQueue();
  }

  /// Runs both ways until it is quiet.
  Future<void> pump() async {
    await pumpEventQueue();
    while (written.isNotEmpty || answers.isNotEmpty) {
      await toNode();
      await toClient();
    }
  }

  Future<void> traffic(int type, [List<int> body = const []]) async {
    await link.receive(await node.send(type, body));
    await pumpEventQueue();
  }

  int get pings =>
      node.received.where((f) => f.type == Command24.ping.byte).length;
}

void main() {
  setUpAll(() async {
    _signer = await TestPolicies.create();
    _identity = await Node24Identity.load();
    _baseline = await _signer.signed(1);
  });

  test('is connected only with the first traffic frame of the node', () async {
    final wire = await _Link.start();
    while (!wire.node.done) {
      await wire.toClient();
      await wire.toNode();
    }
    // the node has accepted the client and answered its first PING
    expect(wire.node.done, isTrue);
    expect(wire.pings, 1);
    expect(wire.link.isConnected, isFalse);
    expect(wire.connected, isFalse);

    await wire.toClient();
    expect(wire.connected, isTrue);
    expect(wire.link.isConnected, isTrue);
    expect(wire.latencies, hasLength(1));
  });

  test('takes the bytes in any pieces', () async {
    final wire = await _Link.start();
    while (!wire.connected) {
      await wire.toNode();
      expect(wire.answers, isNotEmpty);
      for (final byte in [for (final answer in wire.answers) ...answer]) {
        unawaited(wire.link.receive([byte]));
      }
      wire.answers.clear();
      await wire.link.receive(const []);
      await pumpEventQueue();
    }
    expect(wire.closedWith, isNull);
  });

  test('gives the handshake 10 seconds', () async {
    final wire = await _Link.start();
    await wire.time.advance(const Duration(seconds: 9));
    expect(wire.closedWith, isNull);
    await wire.time.advance(const Duration(seconds: 1));
    expect(wire.closedWith, 'handshake_timeout');
    expect(wire.link.failure, isNull);
  });

  test('gives no deadline to a connection that stands', () async {
    final wire = await _Link.start();
    await wire.pump();
    await wire.time.advance(const Duration(seconds: 9));
    await wire.pump();
    await wire.time.advance(const Duration(seconds: 2));
    expect(wire.closedWith, isNull);
  });

  test('pings after 10 s of silence and closes 30 s later', () async {
    final wire = await _Link.start();
    await wire.pump();
    expect(wire.pings, 1);
    await wire.time.advance(const Duration(seconds: 9));
    await wire.toNode();
    expect(wire.pings, 1);
    await wire.time.advance(const Duration(seconds: 1));
    await wire.toNode();
    expect(wire.pings, 2);
    // the answer never arrives
    await wire.time.advance(const Duration(seconds: 29));
    expect(wire.closedWith, isNull);
    await wire.time.advance(const Duration(seconds: 1));
    expect(wire.closedWith, 'protocol24: silent');
    expect(wire.link.isConnected, isFalse);
  });

  test('takes every frame as a sign of life', () async {
    final wire = await _Link.start();
    await wire.pump();
    for (var i = 0; i < 30; i++) {
      await wire.time.advance(const Duration(seconds: 5));
      // never a PONG: a command of the node will do
      wire.written.clear();
      wire.answers.clear();
      await wire.traffic(Command24.outboundNotify.byte, [1]);
    }
    expect(wire.closedWith, isNull);
    expect(wire.commands, hasLength(30));
  });

  test('measures the round trip at most every 30 s', () async {
    final wire = await _Link.start();
    await wire.pump();
    for (var i = 0; i < 60; i++) {
      await wire.time.advance(const Duration(seconds: 2));
      await wire.traffic(Command24.outboundNotify.byte, [1]);
      await wire.pump();
    }
    // the one of the start, then one per 30 s in 120 s
    expect(wire.pings, inInclusiveRange(4, 5));
    expect(wire.latencies.length, wire.pings);
    expect(wire.closedWith, isNull);
  });

  test('starts over after the process was suspended', () async {
    final wire = await _Link.start();
    await wire.pump();
    await wire.time.advance(const Duration(seconds: 10));
    await wire.toNode();
    expect(wire.answers, isNotEmpty, reason: 'a PONG is waiting');

    await wire.time.jump(const Duration(minutes: 10));
    expect(wire.closedWith, isNull);
    await wire.pump();
    await wire.time.advance(const Duration(seconds: 5));
    await wire.pump();
    expect(wire.closedWith, isNull);
    expect(wire.link.isConnected, isTrue);
  });

  test('answers every PING with a PONG', () async {
    final wire = await _Link.start();
    await wire.pump();
    await wire.traffic(Command24.ping.byte);
    await wire.traffic(Command24.ping.byte);
    await wire.toNode();
    expect(
      wire.node.received.where((f) => f.type == Command24.pong.byte),
      hasLength(2),
    );
  });

  test('closes at a frame of the handshake after it', () async {
    final wire = await _Link.start();
    await wire.pump();
    await wire.link.receive(frameBytes(HandshakeType.alert, const [0]));
    expect(wire.closedWith, 'protocol24: unexpectedType');
    expect(wire.link.failure, HandshakeFailure.unexpectedType);
  });

  test('refuses what the app must not send, and stays open', () async {
    final wire = await _Link.start();
    await wire.pump();
    expect(() => wire.link.send(Command24.sendPeerList), throwsStateError);
    expect(
      () => wire.link.send(Command24.ping, Uint8List(100)),
      throwsStateError,
    );
    expect(wire.closedWith, isNull);
  });

  test('writes and reports nothing once it is disposed of', () async {
    final wire = await _Link.start();
    await wire.toNode();
    final received = wire.link.receive(wire.answers.removeAt(0));
    wire.link.dispose();
    await received;
    await pumpEventQueue();
    expect(wire.written, isEmpty);
    expect(wire.closedWith, isNull);
    wire.link.send(Command24.ping);
    await wire.time.advance(const Duration(minutes: 1));
    expect(wire.written, isEmpty);
    expect(wire.closedWith, isNull);
  });
}
