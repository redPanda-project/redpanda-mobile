/// One protocol-24 connection of the dialing side (`Link24`) against the small
/// node of `helpers/node24.dart`, with a fake clock.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/identity/identity.dart';
import 'package:redpanda_light_client/src/crypto/policy/policy.dart';
import 'package:redpanda_light_client/src/crypto/provider/standard_crypto_provider.dart';
import 'package:redpanda_light_client/src/crypto/suite/suite.dart';
import 'package:redpanda_light_client/src/network/v24/frame_reader.dart';
import 'package:redpanda_light_client/src/network/v24/frame_type.dart';
import 'package:redpanda_light_client/src/network/v24/handshake.dart';
import 'package:redpanda_light_client/src/network/v24/handshake_failure.dart';
import 'package:redpanda_light_client/src/network/v24/link24.dart';
import 'package:redpanda_light_client/src/network/v24/secure_channel.dart';
import 'package:test/test.dart';

import '../crypto_core/support/policy_fixtures.dart';
import '../helpers/fake_time.dart';
import '../helpers/node24.dart';
import '../helpers/node24_gate.dart';

late TestPolicies _signer;
late Node24Identity _identity;
late Uint8List _baseline;

class _Link {
  _Link._(this.node);

  final Node24 node;
  late final Link24 link;
  late final PolicyService policies;
  final FakeTime time = FakeTime(
    DateTime.fromMillisecondsSinceEpoch(node24Now * 1000),
  );

  /// What the client wrote and the node has not read.
  final List<Uint8List> written = [];
  int writes = 0;

  /// The length of the stack trace at the first write after it was set to 0.
  int? traceLength;

  /// While true, the writes are not taken before [take].
  bool stalled = false;
  final List<Completer<void>> _untaken = [];

  Future<void> _write(Uint8List frame) {
    // one at a time, as a socket needs it
    expect(_untaken, isEmpty);
    writes++;
    if (traceLength == 0) traceLength = StackTrace.current.toString().length;
    written.add(frame);
    if (!stalled) return Future.value();
    _untaken.add(Completer());
    return _untaken.single.future;
  }

  /// Takes the frame that waits.
  Future<void> take() async {
    _untaken.removeAt(0).complete();
    await settle();
  }

  /// The frame that waits could not be written.
  Future<void> fail() async {
    _untaken.removeAt(0).completeError(const SocketException('reset'));
    await settle();
  }

  /// Takes everything from here on.
  Future<void> resume() async {
    stalled = false;
    if (_untaken.isNotEmpty) await take();
  }

  /// Lets long chains of frames finish.
  Future<void> settle() async {
    for (var i = 0; i < 20; i++) {
      await pumpEventQueue(times: 500);
    }
  }

  /// [count] PINGs of the node and one command behind them, as one read.
  Future<List<int>> flood(int count) async => [
    for (var i = 0; i < count; i++) ...await node.send(Command24.ping.byte),
    ...await node.send(Command24.outboundNotify.byte, [1]),
  ];

  /// The node's answers the client has not read.
  final List<Uint8List> answers = [];

  bool connected = false;
  SecureChannel? channel;
  final List<(Command24, Uint8List)> commands = [];
  final List<int> latencies = [];
  String? closedWith;

  static Future<_Link> start({
    CryptoProvider? provider,
    void Function(_Link wire)? built,
  }) async {
    final registry = SuiteRegistry.standard(
      provider ?? StandardCryptoProvider(),
    );
    final service = await PolicyService.create(
      _signer.registry,
      TrustedRoot(_signer.profile(testnetProfile), 1, _baseline),
      MemoryPolicyStore(),
    );
    final wire = _Link._(Node24(_identity, epoch: 1, signedPolicy: _baseline));
    wire.policies = service;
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
      write: wire._write,
      onConnected: (channel) {
        wire.connected = true;
        wire.channel = channel;
      },
      onCommand: (command, body) => wire.commands.add((command, body)),
      onLatency: wire.latencies.add,
      onClosed: (reason) => wire.closedWith = reason,
      now: wire.time.clock,
      createTimer: wire.time.create,
    );
    built?.call(wire);
    wire.link.start();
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
    expect(wire.connected, isFalse);

    await wire.toClient();
    expect(wire.connected, isTrue);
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
    expect(wire.closedWith, 'protocol24_silent');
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
    expect(wire.closedWith, 'protocol24_unexpectedType');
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

  test('closes when a frame cannot be sealed', () async {
    final wire = await _Link.start();
    await wire.pump();
    wire.channel!.close();
    wire.link.send(Command24.requestPeerList);
    await pumpEventQueue();
    expect(wire.closedWith, 'protocol24_internalError');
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
    expect(wire.link.send(Command24.ping), isFalse);
    await wire.time.advance(const Duration(minutes: 1));
    expect(wire.written, isEmpty);
    expect(wire.closedWith, isNull);
  });

  test('writes nothing after dispose, at whatever microtask', () async {
    // also between a frame taken from the queue and its write
    for (var steps = 0; steps < 60; steps++) {
      late _Link wire;
      int? written;
      Future<void> disposeLater() async {
        for (var i = 0; i < steps; i++) {
          await null;
        }
        wire.link.dispose();
        written = wire.writes;
      }

      await _Link.start(
        built: (link) {
          wire = link;
          // runs once start() has returned
          scheduleMicrotask(disposeLater);
        },
      );
      await pumpEventQueue();
      expect(wire.writes, written, reason: '$steps steps after start');
    }
  });

  test('erases the traffic keys when it is disposed of', () async {
    final wire = await _Link.start();
    await wire.pump();
    expect(wire.channel!.accepts(Command24.ping.byte), isTrue);
    wire.link.dispose();
    expect(wire.channel!.accepts(Command24.ping.byte), isFalse);
  });

  group('a node that does not take what is written', () {
    // enough PONGs to fill what may wait
    const flood = 4000;

    test('is read no further, and closed after 30 s', () async {
      final wire = await _Link.start();
      await wire.pump();
      final bytes = await wire.flood(flood);
      wire.stalled = true;
      var processed = false;
      unawaited(wire.link.receive(bytes).then((_) => processed = true));
      await wire.settle();
      expect(processed, isFalse);
      expect(wire.commands, isEmpty);
      expect(wire.written, hasLength(1));

      await wire.time.advance(const Duration(seconds: 25));
      expect(wire.closedWith, isNull);
      await wire.time.advance(const Duration(seconds: 10));
      expect(wire.closedWith, 'protocol24_write_stalled');
      await wire.settle();
      expect(processed, isTrue);
      expect(wire.commands, isEmpty);
      expect(wire.written, hasLength(1));
      expect(wire.time.pending, isEmpty);
    });

    test('but slowly is not cut, and nothing is lost', () async {
      final wire = await _Link.start();
      await wire.pump();
      final bytes = await wire.flood(flood);
      wire.stalled = true;
      var processed = false;
      unawaited(wire.link.receive(bytes).then((_) => processed = true));
      await wire.settle();
      // 100 s in which no frame of it is opened
      for (var i = 0; i < 5; i++) {
        await wire.time.advance(const Duration(seconds: 20));
        await wire.take();
      }
      expect(wire.closedWith, isNull);
      expect(wire.commands, isEmpty);

      await wire.resume();
      expect(processed, isTrue);
      expect(wire.commands, hasLength(1));
      expect(wire.written, hasLength(flood));
      expect(wire.closedWith, isNull);
    });

    test('is not taken as silent while a PING is stuck behind it', () async {
      final wire = await _Link.start();
      await wire.pump();
      // a PING that stays unanswered so far
      await wire.time.advance(const Duration(seconds: 10));
      wire.stalled = true;
      wire.link.send(Command24.requestPeerList);
      await wire.time.advance(const Duration(seconds: 25));
      await wire.resume();
      await wire.time.advance(const Duration(seconds: 10));
      expect(wire.closedWith, isNull);
    });

    test('is given 30 s anew after a suspension, once', () async {
      final wire = await _Link.start();
      await wire.pump();
      wire.stalled = true;
      await wire.traffic(Command24.ping.byte);
      await wire.time.jump(const Duration(minutes: 10));
      expect(wire.closedWith, isNull);
      await wire.time.advance(const Duration(seconds: 25));
      expect(wire.closedWith, isNull);
      await wire.time.jump(const Duration(seconds: 16));
      expect(wire.closedWith, 'protocol24_write_stalled');
    });

    test('is read on as soon as enough answers are taken', () async {
      final wire = await _Link.start();
      await wire.pump();
      // the header and the tag
      final pong =
          frameHeaderLength + wire.channel!.minimumLength(Command24.pong.byte);
      // one PONG more than may wait, and one command behind them
      final bytes = await wire.flood(Link24.backpressureBytes ~/ pong + 1);
      wire.stalled = true;
      unawaited(wire.link.receive(bytes));
      await wire.settle();
      expect(wire.commands, isEmpty);

      await wire.take();
      expect(wire.commands, hasLength(1));
      // all but the one that was taken still wait
      expect(wire.written, hasLength(2));
      expect(wire.closedWith, isNull);
    });

    test('counts a delivered policy as an answer', () async {
      final wire = await _Link.start();
      await wire.pump();
      await wire.policies.accept(await _signer.signed(2));
      final pong =
          frameHeaderLength + wire.channel!.minimumLength(Command24.pong.byte);
      // as many PONGs as may wait, then a policy and one command
      final bytes = [
        ...await wire.flood(Link24.backpressureBytes ~/ pong),
        ...await wire.node.send(Command24.policyRequest.byte),
        ...await wire.node.send(Command24.outboundNotify.byte, [2]),
      ];
      wire.stalled = true;
      unawaited(wire.link.receive(bytes));
      await wire.settle();
      expect(wire.commands, hasLength(1));
    });

    test('is read on whatever the app sends on its own', () async {
      final wire = await _Link.start();
      await wire.pump();
      wire.stalled = true;
      final packet = Uint8List(30000);
      for (var i = 0; i < 10; i++) {
        wire.link.send(Command24.flaschenpostV2, packet);
      }
      var processed = false;
      unawaited(
        wire.link.receive(await wire.flood(1)).then((_) => processed = true),
      );
      await wire.settle();
      expect(processed, isTrue);
      expect(wire.commands, hasLength(1));
    });

    test('is read no longer once it is disposed of', () async {
      final wire = await _Link.start();
      await wire.pump();
      wire.stalled = true;
      // waits to be taken, and is no answer to the node
      wire.link.send(Command24.requestPeerList);
      var processed = false;
      unawaited(
        wire.link.receive(await wire.flood(4000)).then((_) => processed = true),
      );
      await wire.settle();
      expect(processed, isFalse);

      wire.link.dispose();
      await wire.settle();
      expect(processed, isTrue);
    });

    test('has a limit for what the app sends', () async {
      final wire = await _Link.start();
      await wire.pump();
      wire.stalled = true;
      final packet = Uint8List(30000);
      var sent = 0;
      while (sent <= Link24.maxUnwrittenBytes - packet.length) {
        expect(wire.link.send(Command24.flaschenpostV2, packet), isTrue);
        sent += packet.length;
      }
      await pumpEventQueue();
      expect(wire.closedWith, isNull);
      wire.link.send(Command24.flaschenpostV2, packet);
      expect(wire.link.send(Command24.flaschenpostV2, packet), isFalse);
      // not from inside the call of the sender
      expect(wire.closedWith, isNull);
      await pumpEventQueue();
      expect(wire.closedWith, 'protocol24_write_queue_full');
    });
  });

  test('has no limit for what the node takes', () async {
    final wire = await _Link.start();
    await wire.pump();
    final packet = Uint8List(30000);
    for (
      var sent = 0;
      sent <= 2 * Link24.maxUnwrittenBytes;
      sent += packet.length
    ) {
      wire.link.send(Command24.flaschenpostV2, packet);
      await pumpEventQueue();
      wire.written.clear();
    }
    expect(wire.closedWith, isNull);
  });

  test('takes no longer stack traces with more frames waiting', () async {
    // A trace that grows with them makes the work quadratic wherever one is
    // taken per step, as by the test runner and by writes that throw.
    Future<int> traceWith(int waiting) async {
      final wire = await _Link.start();
      await wire.pump();
      wire.traceLength = 0;
      for (var i = 0; i < waiting; i++) {
        wire.link.send(Command24.requestPeerList);
      }
      await pumpEventQueue();
      return wire.traceLength!;
    }

    expect(await traceWith(1000), await traceWith(10));
  });

  test('writes what is queued at any point of its last write', () async {
    final wire = await _Link.start();
    await wire.pump();
    for (var later = 0; later < 10; later++) {
      final writes = wire.writes;
      wire.stalled = true;
      wire.link.send(Command24.requestPeerList);
      await pumpEventQueue();
      // the only frame is taken, and another one comes [later] steps after
      wire.stalled = false;
      unawaited(wire.take());
      for (var i = 0; i < later; i++) {
        await null;
      }
      wire.link.send(Command24.requestPeerList);
      await pumpEventQueue();
      expect(wire.writes, writes + 2, reason: '$later steps later');
    }
  });

  test('goes on writing behind a write that has failed', () async {
    final wire = await _Link.start();
    await wire.pump();
    final writes = wire.writes;
    wire.stalled = true;
    wire.link.send(Command24.requestPeerList);
    wire.link.send(Command24.requestPeerList);
    await pumpEventQueue();
    await wire.fail();
    expect(wire.writes, writes + 2);
  });

  test('keeps measuring after a PONG nobody asked for', () async {
    final wire = await _Link.start();
    await wire.pump();
    await wire.traffic(Command24.pong.byte);
    wire.latencies.clear();
    for (var i = 0; i < 40; i++) {
      await wire.time.advance(const Duration(seconds: 2));
      await wire.traffic(Command24.outboundNotify.byte, [1]);
      await wire.pump();
    }
    expect(wire.latencies, isNotEmpty);
  });

  test('starts over after every suspension', () async {
    final wire = await _Link.start();
    await wire.pump();
    for (var i = 0; i < 2; i++) {
      // a PING that is still unanswered when the process stops
      await wire.time.advance(const Duration(seconds: 10));
      await wire.time.jump(const Duration(minutes: 10));
      expect(wire.closedWith, isNull, reason: 'suspension ${i + 1}');
      await wire.pump();
    }
  });

  test('leaves no open request behind when it is disposed of', () async {
    final wire = await _Link.start();
    await wire.pump();
    await wire.traffic(Command24.policyAnnounce.byte, const [0x08, 5]);
    wire.link.dispose();
    expect(wire.time.pending, isEmpty);
  });

  group('the round trip is not', () {
    for (final (name, moved, tickFirst, expected) in [
      ('a suspension, PONG first', const Duration(minutes: 10), false, <int>[]),
      ('a suspension, tick first', const Duration(minutes: 10), true, [0]),
      ('a clock set back', const Duration(minutes: -10), false, <int>[]),
    ]) {
      test(name, () async {
        final wire = await _Link.start();
        await wire.pump();
        await wire.time.advance(const Duration(seconds: 10));
        await wire.toNode();
        wire.latencies.clear();
        if (tickFirst) {
          await wire.time.jump(moved);
          // the old PONG is not taken for that of the new PING
          await wire.toClient();
          expect(wire.latencies, isEmpty);
        } else {
          wire.time.now = wire.time.now.add(moved);
        }
        await wire.pump();
        expect(wire.latencies, expected);
      });
    }
  });

  test('closes although every check comes late', () async {
    final wire = await _Link.start();
    await wire.pump();
    for (var i = 0; i < 4 && wire.closedWith == null; i++) {
      await wire.time.jump(const Duration(seconds: 16));
    }
    expect(wire.closedWith, 'protocol24_silent');
  });

  test('starts over when the clock is set back', () async {
    final wire = await _Link.start();
    await wire.pump();
    wire.time.now = wire.time.now.subtract(const Duration(hours: 1));
    await wire.time.fire();
    await wire.toNode();
    expect(wire.pings, 2);
  });

  test('a refused header of the handshake is named by it', () async {
    final wire = await _Link.start();
    await wire.link.receive(frameBytes(HandshakeType.finished, const []));
    expect(wire.link.failure, HandshakeFailure.unexpectedType);
    expect(wire.closedWith, 'protocol24_unexpectedType');
  });

  test('does nothing after dispose, at whatever step it comes', () async {
    final gate = Gate();
    final provider = GatedProvider(StandardCryptoProvider(), gate);
    var aborted = true;
    for (var at = 1; aborted; at++) {
      gate
        ..reset()
        ..aborted = false;
      late _Link wire;
      var after = -1;
      var connectedBefore = false;
      gate.abortAt(at, () {
        after = wire.writes;
        connectedBefore = wire.connected;
        wire.link.dispose();
      }, after: true);
      await _Link.start(provider: provider, built: (link) => wire = link);
      await wire.pump();
      // one more frame, so that opening a traffic frame is a step too
      if (!gate.aborted && wire.connected) {
        await wire.traffic(Command24.outboundNotify.byte, [1]);
        await wire.pump();
      }
      aborted = gate.aborted;
      if (!aborted) break;
      expect(wire.writes, after, reason: 'step $at');
      expect(wire.connected, connectedBefore, reason: 'step $at');
      expect(wire.closedWith, isNull, reason: 'step $at');
      expect(wire.link.failure, isNull, reason: 'step $at');
      expect(wire.time.pending, isEmpty, reason: 'step $at');
      for (final secret in gate.secrets) {
        expect(secret, everyElement(0), reason: 'step $at');
      }
    }
  });
}
