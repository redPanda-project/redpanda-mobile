/// The dialing side of the protocol-24 handshake and the channel after it,
/// against the small node of `helpers/node24.dart`.
library;

import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/identity/identity.dart';
import 'package:redpanda_light_client/src/crypto/policy/policy.dart';
import 'package:redpanda_light_client/src/crypto/proto/proto.dart';
import 'package:redpanda_light_client/src/crypto/provider/standard_crypto_provider.dart';
import 'package:redpanda_light_client/src/crypto/suite/suite.dart';
import 'package:redpanda_light_client/src/network/v24/frame_reader.dart';
import 'package:redpanda_light_client/src/network/v24/frame_type.dart';
import 'package:redpanda_light_client/src/network/v24/handshake.dart';
import 'package:redpanda_light_client/src/network/v24/handshake_failure.dart';
import 'package:redpanda_light_client/src/network/v24/secure_channel.dart';
import 'package:test/test.dart';

import '../crypto_core/support/counting_provider.dart';
import '../crypto_core/support/policy_fixtures.dart';
import '../helpers/node24.dart';
import '../helpers/node24_gate.dart';

/// Rules under which 0x0111 is forbidden.
const _onlyH2 = {0x0112: 2, 0x0201: 2, 0x0301: 2};

late TestPolicies _signer;
late Node24Identity _identity;
late Uint8List _baseline;

Matcher _fails(HandshakeFailure failure) => throwsA(
  isA<HandshakeException>().having((e) => e.failure, 'failure', failure),
);

/// One client with its policy and bundles, and a node to dial.
class _World {
  _World._(this.gate, this.provider, this.registry, this.service);

  final Gate gate;
  final CountingProvider provider;
  final SuiteRegistry registry;
  final PolicyService service;
  late final BundleVerifier verifier;
  late HandshakeEnvironment environment;
  late Node24 node;
  late Handshake handshake;
  int now = node24Now;

  /// Frames of the node not yet taken.
  final List<Uint8List> fromNode = [];

  static Future<_World> create({
    Uint8List? held,
    bool knowsBundle = false,
    int nodeEpoch = 1,
    Uint8List? nodePolicy,
    List<int> nodeSuites = const [0x0111, 0x0112],
    Fingerprint? expected,
  }) async {
    final gate = Gate();
    final provider = CountingProvider(StandardCryptoProvider());
    final registry = SuiteRegistry.standard(GatedProvider(provider, gate));
    final service = await PolicyService.create(
      _signer.registry,
      TrustedRoot(_signer.profile(testnetProfile), 1, _baseline),
      MemoryPolicyStore(),
    );
    if (held != null) {
      expect((await service.accept(held)).decision, PolicyDecision.applied);
    }
    final world = _World._(gate, provider, registry, service);
    world.verifier = BundleVerifier(
      registry: registry,
      unixSeconds: () => world.now,
      acceptsSigSet: (ids) {
        gate.point();
        return service.current.acceptsSigSet(ids);
      },
    );
    if (knowsBundle) {
      await world.verifier.verify(_identity.signedBundle);
      provider.verified.clear();
    }
    world.environment = HandshakeEnvironment(
      registry: registry,
      currentPolicy: () {
        gate.point();
        return service.current;
      },
      acceptPolicy: (bytes) => gate.run(() => service.accept(bytes)),
      bundles: world.verifier,
      random: StandardCryptoProvider().random,
    );
    world.node = Node24(
      _identity,
      epoch: nodeEpoch,
      signedPolicy: nodePolicy ?? _baseline,
      suites: nodeSuites,
    );
    world.handshake = Handshake(
      world.environment,
      expectedFingerprint: expected,
    );
    return world;
  }

  SecureChannel get channel => handshake.established!;

  Future<void> toNode(Uint8List bytes) async =>
      fromNode.addAll(split(await node.receive(bytes)));

  Future<void> start() async => toNode(await handshake.start());

  /// Gives the client the next frame of the node.
  Future<void> step() async {
    final frame = _cut(fromNode.removeAt(0));
    for (final reply in await handshake.receive(frame)) {
      await toNode(reply);
    }
  }

  /// Runs until the node has nothing more to say or the client is done.
  Future<void> connect() async {
    await start();
    while (fromNode.isNotEmpty && handshake.established == null) {
      await step();
    }
  }

  static List<Uint8List> split(Uint8List bytes) {
    final frames = <Uint8List>[];
    var at = 0;
    while (at < bytes.length) {
      final length = ByteData.sublistView(bytes).getUint32(at + 1);
      final end = at + frameHeaderLength + length;
      frames.add(Uint8List.sublistView(bytes, at, end));
      at = end;
    }
    return frames;
  }

  static Frame _cut(Uint8List wire) =>
      (type: wire[0], body: wire.sublist(frameHeaderLength));
}

Set<int> _accepted(bool Function(int type) accepts) => {
  for (var type = 0; type < 256; type++)
    if (accepts(type)) type,
};

/// Every secret the handshake has had is overwritten.
void _expectErased(_World world) {
  final handshake = world.handshake;
  expect(handshake.holdsEphemeralKey, isFalse);
  final schedule = handshake.schedule;
  final secrets = [
    ...world.gate.secrets,
    if (schedule != null) ...[
      schedule.handshakeSecret,
      schedule.master,
      schedule.serverFinishedKey,
      schedule.clientFinishedKey,
      schedule.serverHandshake.key,
      schedule.serverHandshake.iv,
      schedule.clientHandshake.key,
      schedule.clientHandshake.iv,
    ],
  ];
  for (final secret in secrets) {
    expect(secret, everyElement(0));
  }
}

void main() {
  setUpAll(() async {
    _signer = await TestPolicies.create();
    _identity = await Node24Identity.load();
    _baseline = await _signer.signed(1);
  });

  group('a connection', () {
    for (final (order, suite, name) in [
      ([0x0111, 0x0112], 0x0111, 'L-H1'),
      ([0x0112, 0x0111], 0x0112, 'L-H2 after a retry'),
    ]) {
      test('over $name carries traffic both ways', () async {
        final world = await _World.create(nodeSuites: order);
        await world.connect();
        expect(world.handshake.failure, isNull);
        expect(world.node.done, isTrue);
        expect(world.node.bundleRequested, isTrue);
        final channel = world.channel;
        expect(channel.suite, suite);
        expect(channel.suiteName, suite == 0x0111 ? 'L-H1' : 'L-H2');
        expect(channel.fingerprint, _identity.fingerprint);
        expect(channel.bundle.signedBundle, _identity.signedBundle);
        expect(world.handshake.peerEpoch, 1);
        expect(world.handshake.ownEpoch, 1);
        expect(world.handshake.peerSuites, order);
        expect(world.handshake.appliedPolicy, isFalse);

        await world.toNode(await channel.seal(Command24.ping));
        final pong = await channel.open(_World._cut(world.fromNode.single));
        expect(pong!.command, Command24.pong);
        expect(world.node.received.single.type, Command24.ping.byte);
      });
    }

    test('to a node whose bundle is known asks for none', () async {
      final world = await _World.create(
        knowsBundle: true,
        expected: _identity.fingerprint,
      );
      await world.connect();
      expect(world.channel.fingerprint, _identity.fingerprint);
      expect(world.node.bundleRequested, isFalse);
    });

    test('applies the newer policy of the node', () async {
      final newer = await _signer.signed(2);
      final world = await _World.create(nodeEpoch: 2, nodePolicy: newer);
      await world.connect();
      expect(world.handshake.established, isNotNull);
      expect(world.handshake.appliedPolicy, isTrue);
      expect(world.service.current.epoch, 2);
      expect(world.node.offeredPolicy, isNull);
    });

    test('sends the own newer policy', () async {
      final newer = await _signer.signed(2);
      final world = await _World.create(held: newer);
      await world.connect();
      expect(world.handshake.established, isNotNull);
      expect(world.node.offeredPolicy, newer);
      expect(world.handshake.appliedPolicy, isFalse);
    });

    test('with a node that is behind gets the own policy', () async {
      final own = await _signer.signed(2, rules: _onlyH2);
      final world = await _World.create(held: own, nodeSuites: [0x0111]);
      await world.connect();
      expect(world.node.offeredPolicy, own);
      expect(world.handshake.alerted, isTrue);
      expect(world.handshake.failure, isNull);
      expect(world.handshake.established, isNull);
      expect(_accepted(world.handshake.accepts), isEmpty);
      expect(world.handshake.holdsEphemeralKey, isFalse);
      await expectLater(
        world.handshake.receive((
          type: HandshakeType.serverHello,
          body: Uint8List(0),
        )),
        _fails(HandshakeFailure.unexpectedType),
      );
    });

    test('takes the policy of an alert and ends', () async {
      final newer = await _signer.signed(2);
      final world = await _World.create(
        nodeEpoch: 2,
        nodePolicy: newer,
        nodeSuites: [0x0199],
      );
      await world.start();
      await expectLater(world.step(), _fails(HandshakeFailure.noCommonSuite));
      expect(world.handshake.alerted, isTrue);
      expect(world.handshake.appliedPolicy, isTrue);
      expect(world.service.current.epoch, 2);
      expect(world.node.offeredPolicy, isNull);
    });

    test('refuses another alert code and leaves the policy', () async {
      final world = await _World.create(
        nodeEpoch: 2,
        nodePolicy: await _signer.signed(2),
        nodeSuites: [0x0199],
      );
      world.node.tamper = (type, body) => Uint8List.fromList(body)..[1] = 2;
      await world.start();
      await expectLater(world.step(), _fails(HandshakeFailure.badAlert));
      expect(world.service.current.epoch, 1);
    });
  });

  group('is refused', () {
    test('at the ref of another node than the expected one, before any '
        'signature is verified', () async {
      final world = await _World.create(
        expected: Fingerprint(Uint8List(32)..[0] = 1),
      );
      await world.start();
      await world.step();
      await expectLater(
        world.step(),
        throwsA(
          isA<HandshakeException>()
              .having((e) => e.failure, 'failure', HandshakeFailure.pinMismatch)
              .having((e) => e.found, 'found', _identity.fingerprint),
        ),
      );
      expect(world.provider.verified, isEmpty);
      expect(world.fromNode, hasLength(2));
      _expectErased(world);
    });

    test('at a retry to a suite this side has not offered', () async {
      final own = await _signer.signed(
        2,
        rules: const {0x0111: 2, 0x0201: 2, 0x0301: 2},
      );
      final world = await _World.create(held: own);
      final hello = await world.handshake.start();
      await expectLater(
        world.handshake.receive((
          type: HandshakeType.serverHello,
          body: _retryTo(0x0112),
        )),
        _fails(HandshakeFailure.badSelectedSuite),
      );
      expect(hello, isNotEmpty);
      _expectErased(world);
    });

    test('at a ref with a lower seq than the known one', () async {
      final world = await _World.create(knowsBundle: true);
      world.node.refSeq = _identity.seq - 1;
      await world.start();
      await world.step();
      await expectLater(world.step(), _fails(HandshakeFailure.refOutdated));
    });

    test('with a known bundle that is valid too far ahead', () async {
      final world = await _World.create(knowsBundle: true);
      world.now = node24Now - 40 * 24 * 60 * 60;
      await world.start();
      await world.step();
      await expectLater(
        world.step(),
        _fails(HandshakeFailure.bundleUnacceptable),
      );
    });

    test('with a delivered bundle that has expired', () async {
      final world = await _World.create();
      world.now = node24Now + 40 * 24 * 60 * 60;
      await expectLater(
        world.connect(),
        _fails(HandshakeFailure.bundleUnacceptable),
      );
    });

    for (final knows in [true, false]) {
      final bundle = knows ? 'a known bundle' : 'a delivered bundle';
      test('by a policy taken meanwhile that forbids the suite, with '
          '$bundle', () async {
        final world = await _World.create(
          knowsBundle: knows,
          nodeEpoch: 2,
          nodePolicy: await _signer.signed(2, rules: _onlyH2),
        );
        await expectLater(
          world.connect(),
          _fails(HandshakeFailure.suiteNotAccepted),
        );
        expect(world.node.done, isFalse);
        expect(world.handshake.appliedPolicy, isTrue);
        _expectErased(world);
      });

      test('by a policy taken meanwhile that forbids the signature set, with '
          '$bundle', () async {
        final world = await _World.create(
          knowsBundle: knows,
          nodeEpoch: 2,
          nodePolicy: await _signer.signed(
            2,
            sigSets: const [
              [0x0201, 0x0210],
            ],
          ),
        );
        await expectLater(
          world.connect(),
          _fails(HandshakeFailure.bundleUnacceptable),
        );
        expect(world.node.done, isFalse);
      });
    }

    test('when a newer bundle of the node is known before the end', () async {
      final world = await _World.create(knowsBundle: true);
      await world.start();
      await world.step(); // ServerHello
      await world.step(); // Identity
      world.verifier.restore([
        BundleCacheEntry(
          fingerprint: _identity.fingerprint.bytes,
          seq: _identity.seq + 1,
          bundleHash: Uint8List(
            world.registry
                .fixedPurposeDigest(FixedPurpose.negativeCache)
                .length,
          ),
          keepUntil: node24Now + 1000,
        ),
      ]);
      await world.step(); // Verify
      await expectLater(world.step(), _fails(HandshakeFailure.refOutdated));
      expect(world.node.done, isFalse);
    });
  });

  group('the state machine', () {
    test('accepts exactly the types of its state', () async {
      final newer = await _signer.signed(2);
      final world = await _World.create(nodeEpoch: 2, nodePolicy: newer);
      final handshake = world.handshake;
      void expectTypes(Set<int> types) =>
          expect(_accepted(handshake.accepts), types);

      expectTypes({});
      await world.start();
      expectTypes({HandshakeType.serverHello, HandshakeType.alert});
      await world.step(); // ServerHello
      expectTypes({HandshakeType.identity, HandshakeType.policyOffer});
      await world.step(); // PolicyOffer
      expectTypes({HandshakeType.identity});
      await world.step(); // Identity
      expectTypes({HandshakeType.verify});
      await world.step(); // Verify
      expectTypes({HandshakeType.finished});
      await world.step(); // Finished
      expectTypes({HandshakeType.identity});
      await world.step(); // Identity with the bundle
      expectTypes({});
      expect(
        () => handshake.receive((
          type: HandshakeType.finished,
          body: Uint8List(0),
        )),
        throwsStateError,
      );
      final channel = world.channel;
      expect(_accepted(channel.accepts), {
        for (var type = 0; type < 256; type++)
          if (type < HandshakeType.clientHello || type > HandshakeType.alert)
            type,
      });
    });

    test('takes a PolicyOffer in every state before the Finished of the node '
        'if one is due', () async {
      final newer = await _signer.signed(2);
      for (var steps = 1; steps <= 3; steps++) {
        final world = await _World.create(nodeEpoch: 2, nodePolicy: newer);
        await world.start();
        final offer = world.fromNode.removeAt(1);
        for (var i = 0; i < steps; i++) {
          await world.step();
        }
        world.fromNode.insert(0, offer);
        await world.step();
        while (world.handshake.established == null) {
          await world.step();
        }
        expect(world.service.current.epoch, 2);
      }
    });

    test('is dead after a failure and repeats it', () async {
      final world = await _World.create();
      await world.start();
      final wrong = (type: HandshakeType.verify, body: Uint8List(0));
      await expectLater(
        world.handshake.receive(wrong),
        _fails(HandshakeFailure.unexpectedType),
      );
      await expectLater(world.step(), _fails(HandshakeFailure.unexpectedType));
      expect(world.handshake.failure, HandshakeFailure.unexpectedType);
      expect(_accepted(world.handshake.accepts), isEmpty);
    });

    test('starts once, not after abort, and keeps the channel after it is '
        'done', () async {
      final aborted = (await _World.create()).handshake..abort();
      await expectLater(aborted.start(), _fails(HandshakeFailure.aborted));
      final world = await _World.create();
      await world.connect();
      expect(world.handshake.start, throwsStateError);
      world.handshake.abort();
      await world.toNode(await world.channel.seal(Command24.ping));
      expect(world.node.received, hasLength(1));
    });

    test('seals no two frames under one key and counter', () async {
      final world = await _World.create(nodeSuites: [0x0112, 0x0111]);
      await world.connect();
      for (var i = 0; i < 3; i++) {
        await world.channel.seal(Command24.ping);
      }
      expect(world.gate.sealed, hasLength(5));
      expect(world.gate.sealed.toSet(), hasLength(5));
    });
  });

  group('abort', () {
    /// A retry, the policy of the node, and its bundle delivered.
    Future<_World> long() async => _World.create(
      nodeSuites: [0x0112, 0x0111],
      nodeEpoch: 2,
      nodePolicy: await _signer.signed(2),
    );
    Future<_World> known() => _World.create(knowsBundle: true);
    Future<_World> behind() async => _World.create(
      held: await _signer.signed(2, rules: _onlyH2),
      nodeSuites: [0x0111],
    );

    for (final (name, create) in [
      ('a retry, a policy and a delivered bundle', long),
      ('a known bundle', known),
      ('an alert', behind),
    ]) {
      test('at every step of $name leaves nothing behind', () async {
        final clean = await create();
        clean.gate.reset();
        await clean.connect();
        final points = clean.gate.count;
        expect(points, greaterThan(name == 'an alert' ? 3 : 20));

        for (var at = 1; at <= points; at++) {
          for (final after in [false, true]) {
            final world = await create();
            world.gate
              ..reset()
              ..abortAt(at, after: after, world.handshake.abort);
            final reason = 'point $at, after: $after';
            await expectLater(
              world.connect(),
              _fails(HandshakeFailure.aborted),
              reason: reason,
            );
            expect(world.gate.aborted, isTrue, reason: reason);
            expect(world.handshake.failure, isNull, reason: reason);
            expect(world.handshake.established, isNull, reason: reason);
            expect(_accepted(world.handshake.accepts), isEmpty);
            _expectErased(world);
          }
        }
      });
    }
  });

  group('fuzzing', () {
    Uint8List mutated(Random random, Uint8List body) {
      final out = body.toList();
      switch (random.nextInt(5)) {
        case 0 when out.isNotEmpty:
          out[random.nextInt(out.length)] ^= 1 << random.nextInt(8);
        case 1 when out.isNotEmpty:
          out[random.nextInt(min(out.length, 8))] = random.nextInt(256);
        case 2:
          out.length = random.nextInt(out.length + 1);
        case 3:
          out.insertAll(random.nextInt(out.length + 1), [
            for (var i = random.nextInt(12); i >= 0; i--) random.nextInt(256),
          ]);
        default:
          out
            ..clear()
            ..addAll([
              for (var i = random.nextInt(64); i > 0; i--) random.nextInt(256),
            ]);
      }
      return Uint8List.fromList(out);
    }

    /// Nothing but a failure of the protocol comes out.
    Future<void> run(_World world, String reason) async {
      try {
        await world.connect();
      } on HandshakeException catch (e) {
        expect(
          e.failure,
          isNot(HandshakeFailure.internalError),
          reason: reason,
        );
        _expectErased(world);
      }
    }

    for (final (name, type, alerting) in [
      ('ServerHello', HandshakeType.serverHello, false),
      ('Identity', HandshakeType.identity, false),
      ('Verify', HandshakeType.verify, false),
      ('Finished', HandshakeType.finished, false),
      ('Alert', HandshakeType.alert, true),
    ]) {
      test('a mutated $name', () async {
        final random = Random(type);
        for (var i = 0; i < 40; i++) {
          final world = await _World.create(
            knowsBundle: i.isEven,
            nodeSuites: alerting ? [0x0199] : const [0x0111, 0x0112],
          );
          world.node.tamper = (sent, body) =>
              sent == type ? mutated(random, body) : body;
          await run(world, '$name $i');
        }
      });
    }

    test('random frames in every state', () async {
      final random = Random(1);
      for (var steps = 0; steps <= 4; steps++) {
        for (var i = 0; i < 12; i++) {
          final world = await _World.create();
          await world.start();
          for (var step = 0; step < steps; step++) {
            await world.step();
          }
          final types = _accepted(world.handshake.accepts).toList();
          final type = i.isEven && types.isNotEmpty
              ? types[random.nextInt(types.length)]
              : random.nextInt(256);
          final next = world.fromNode.isEmpty
              ? Uint8List(32)
              : world.fromNode.first.sublist(frameHeaderLength);
          try {
            await world.handshake.receive((
              type: type,
              body: mutated(random, next),
            ));
          } on HandshakeException catch (e) {
            expect(e.failure, isNot(HandshakeFailure.internalError));
          }
        }
      }
    });
  });

  group('the channel', () {
    Future<_World> connected() async {
      final world = await _World.create(knowsBundle: true);
      await world.connect();
      return world;
    }

    Future<Received?> open(_World world, int type, [List<int>? body]) async =>
        world.channel.open(
          _World._cut(await world.node.send(type, body ?? const [])),
        );

    test('skips and counts what the app does not take', () async {
      final world = await connected();
      expect(await open(world, 0xfe, [1, 2]), isNull);
      expect(await open(world, Command24.kademliaStore.byte, [1]), isNull);
      expect(world.channel.skipped, 2);
      final answer = await open(world, Command24.sendPeerList.byte, [3]);
      expect(answer!.command, Command24.sendPeerList);
      expect(answer.body, [3]);
    });

    for (final (name, type, body, failure) in [
      ('a PING with a body', 5, [0], HandshakeFailure.bodyNotEmpty),
      ('a PONG with a body', 6, [0], HandshakeFailure.bodyNotEmpty),
      ('a handshake type', 0x26, <int>[], HandshakeFailure.unexpectedType),
    ]) {
      test('is closed by $name', () async {
        final world = await connected();
        await expectLater(open(world, type, body), _fails(failure));
        expect(world.channel.isClosed, isTrue);
        expect(_accepted(world.channel.accepts), isEmpty);
        await expectLater(world.channel.seal(Command24.ping), throwsStateError);
      });
    }

    test('is closed by a frame that does not open', () async {
      final world = await connected();
      final wire = await world.node.send(Command24.ping.byte);
      wire[wire.length - 1] ^= 1;
      await expectLater(
        world.channel.open(_World._cut(wire)),
        _fails(HandshakeFailure.recordFailed),
      );
      expect(world.channel.isClosed, isTrue);
    });

    test('seals what the app sends, up to the limit', () async {
      final world = await connected();
      for (final command in Command24.values) {
        if (!command.fromClient) {
          await expectLater(world.channel.seal(command), throwsStateError);
          continue;
        }
        final largest = Uint8List(command.limit - 16);
        await world.toNode(await world.channel.seal(command, largest));
        await expectLater(
          world.channel.seal(command, Uint8List(largest.length + 1)),
          throwsStateError,
        );
      }
      expect(world.node.received.map((frame) => frame.type), [
        for (final command in Command24.values)
          if (command.fromClient) command.byte,
      ]);
      expect(world.channel.isClosed, isFalse);
    });
  });
}

/// A retry `ServerHello` asking for [suite].
Uint8List _retryTo(int suite) => WireServerHello(
  selectedSuite: suite,
  suites: [suite],
  policyEpoch: 2,
  nonce: Uint8List(32),
  retry: true,
).encode();
