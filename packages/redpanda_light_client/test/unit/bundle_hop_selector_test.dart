/// Which hops and suite a path on protocol 24 gets from verified key bundles,
/// with fake identity signatures.
library;

import 'dart:typed_data';

import 'package:hex/hex.dart';
import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/identity/identity.dart';
import 'package:redpanda_light_client/src/crypto/policy/policy_service.dart';
import 'package:redpanda_light_client/src/crypto/policy/root.dart';
import 'package:redpanda_light_client/src/crypto/proto/proto.dart';
import 'package:redpanda_light_client/src/crypto/provider/standard_crypto_provider.dart';
import 'package:redpanda_light_client/src/crypto/suite/suite.dart';
import 'package:redpanda_light_client/src/garlic/bundle_hop_selector.dart';
import 'package:redpanda_light_client/src/garlic/hop_selector.dart';
import 'package:redpanda_light_client/src/garlic/node_scorer.dart';
import 'package:redpanda_light_client/src/peer_repository.dart';
import 'package:test/test.dart';

import '../crypto_core/support/counting_provider.dart';
import '../crypto_core/support/fake_algorithms.dart';
import '../crypto_core/support/policy_fixtures.dart';

const _now = 1800000000;
const _day = 86400;
const _c1 = 0x0201;
const _c2 = 0x0202;

class _World {
  _World() {
    final fakes = <AlgId, FakeSigner>{};
    registry = SuiteRegistry.standard(
      CountingProvider(
        StandardCryptoProvider(),
        fake: (id) {
          final fake = fakes.putIfAbsent(id, () => FakeSigner(id));
          return (fake, fake);
        },
      ),
    );
    verifier = BundleVerifier(
      registry: registry,
      unixSeconds: () => now,
      acceptsSigSet: (_) => accepted,
    );
    selector = HopSelector(
      repo,
      nodeScorer: scorer,
      nodeIdAt: (address) => proven[address],
      softExclude: () => (addresses: softAddresses, nodeIds: <String>{}),
      connectedNodeIds: () => {for (final i in connected) id(i)},
    );
    hops = BundleHopSelector(
      selector,
      registry: registry,
      suiteOrder: () => order,
      bundles: () => {
        for (final f in verifier.cachedFingerprints) f: ?verifier.peek(f),
      },
      connectedNodes: () => {for (final i in connected) print(i)},
      namedBy: (f) => {
        for (final MapEntry(:key, :value) in named.entries)
          if (value.any((i) => print(i) == f)) print(key),
      },
    );
  }

  late final SuiteRegistry registry;
  late final BundleVerifier verifier;
  late final HopSelector selector;
  late final BundleHopSelector hops;
  final repo = InMemoryPeerRepository();
  final scorer = NodeScorer();
  int now = _now;
  bool accepted = true;
  List<SuiteId> order = [suiteId(_c1), suiteId(_c2)];
  final Set<int> connected = {};

  /// Which identities the peer list of a node has named.
  final Map<int, List<int>> named = {};
  final Map<String, String> proven = {};
  final Set<String> softAddresses = {};

  Uint8List _key(int identity, int alg) => Uint8List(32)
    ..[0] = identity
    ..[1] = alg & 0xff;

  Uint8List _tlv(int identity) => Uint8List.fromList([
    for (final id in registry.anchorSet('anchor-node-v1').algIds) ...[
      ...id.toBytes(),
      0,
      32,
      ..._key(identity, algIdValue(id)),
    ],
  ]);

  Fingerprint print(int identity) =>
      IdentityAnchor.decode(registry, _tlv(identity)).fingerprint;

  String id(int identity) => BundleHopSelector.nodeIdOf(print(identity));

  /// The onion key [add] puts into the bundle of [identity].
  String onionKey(int identity) => HEX.encode(_key(identity, 0x0181));

  Future<void> add(
    int identity, {
    int notAfter = _now + 20 * _day,
    List<int> suites = const [_c1, _c2],
    bool key = true,
  }) async {
    var nonce = Uint8List(8);
    for (
      var i = 0;
      !ProofOfWork.satisfies(registry, print(identity), nonce);
      i++
    ) {
      nonce = Uint8List(8)..buffer.asByteData().setUint64(0, i);
    }
    final bytes = WireKeyBundle(
      identityTlv: _tlv(identity),
      powNonce: nonce,
      seq: 1,
      notAfter: notAfter,
      sigKeys: [
        for (final id in [0x0201, 0x0203]) WireTypedKey(id, _key(identity, id)),
      ],
      kemKeys: [if (key) WireTypedKey(0x0181, _key(identity, 0x0181))],
      suites: suites,
    ).encode();
    final set = registry.anchorSet('anchor-node-v1');
    final block = await set.sign(
      {
        for (final id in set.algIds)
          id: PrivateKey(id, _key(identity, algIdValue(id))),
      },
      latin1Bytes(SignedBundle.signatureContext),
      bytes,
    );
    await verifier.verify(
      WireSignedKeyBundle(
        bundle: bytes,
        anchorSigs: wireSignatures(block),
      ).encode(),
    );
  }

  Set<String> idsOf(HopPath? path) => {
    for (final hop in path?.hops ?? const []) HEX.encode(hop.nodeId),
  };
}

void main() {
  late _World world;
  setUp(() => world = _World());

  test('the key is that of the bundle, never one of the peer table', () async {
    await world.add(1);
    final wrong = 'ee' * 32;
    world.repo.updatePeer(
      '10.0.0.1:1',
      nodeId: world.id(1),
      encryptionPublicKey: wrong,
    );
    world.repo.updatePeer(
      '10.0.0.2:1',
      nodeId: '02' * 20,
      encryptionPublicKey: wrong,
    );

    final path = world.hops.selectPath()!;

    expect(world.idsOf(path), {world.id(1)});
    expect(HEX.encode(path.hops.single.encryptionPublicKey), world.onionKey(1));
    expect(world.hops.hopFor('02' * 20), isNull);
  });

  test(
    'a node known from its bundle alone is one choice among others',
    () async {
      for (var i = 1; i <= 4; i++) {
        await world.add(i);
      }
      // the fourth has no address and no row in the peer table
      for (var i = 1; i <= 3; i++) {
        world.repo.updatePeer('10.0.0.$i:1', nodeId: world.id(i));
      }

      var taken = 0;
      for (var i = 0; i < 200; i++) {
        if (world.idsOf(world.hops.selectPath()).contains(world.id(4))) taken++;
      }

      expect(taken, greaterThan(0));
      expect(taken, lessThan(200));
    },
  );

  test('nodes preferred out do not change which others may relay', () async {
    for (var i = 1; i <= 10; i++) {
      await world.add(i);
    }
    world.connected.addAll([1, 2, 3]);
    world.named
      ..[1] = [4, 5, 6, 7, 8]
      ..[2] = [9]
      ..[3] = [10];
    final listed = {for (var i = 4; i <= 8; i++) world.id(i)};

    for (var i = 0; i < 100; i++) {
      final ids = world.idsOf(
        world.hops.selectPath(
          excludeNodeIds: {world.id(1)},
          preferWithout: {world.id(2), world.id(3)},
        ),
      );
      expect(ids, hasLength(3));
      expect(ids.intersection(listed), isEmpty);
    }
  });

  test('expired and policy-refused bundles give no hop', () async {
    await world.add(1, notAfter: _now + _day);
    await world.add(2);
    world.now = _now + 2 * _day;
    expect(world.idsOf(world.hops.selectPath()), {world.id(2)});
    expect(world.hops.hopFor(world.id(1)), isNull);

    world.accepted = false;
    expect(world.hops.selectPath(), isNull);
    expect(world.hops.hopFor(world.id(2)), isNull);
  });

  test('the first suite of the order that all hops announce', () async {
    await world.add(1);
    await world.add(2);
    await world.add(3, suites: [_c2]);

    // two share the first suite, all three the second
    final full = world.hops.selectPath()!;
    expect(full.suite.id, suiteId(_c2));
    expect(full.hops, hasLength(3));

    final two = world.hops.selectPath(count: 2)!;
    expect(two.suite.id, suiteId(_c1));
    expect(world.idsOf(two), {world.id(1), world.id(2)});
  });

  test('no suite in common with the closing node or the order', () async {
    await world.add(1, suites: [_c1]);
    await world.add(2, suites: [_c2]);
    await world.add(3, key: false);

    final closed = world.hops.selectPath(closingNodeId: world.id(2))!;
    expect(closed.suite.id, suiteId(_c2));
    expect(world.idsOf(closed), {world.id(2)});
    expect(world.hops.selectPath(closingNodeId: world.id(3)), isNull);
    expect(world.hops.hopFor(world.id(1), suite: closed.suite), isNull);

    world.order = [];
    expect(world.hops.selectPath(), isNull);
  });

  test('a SUNSET or FORBIDDEN suite of the policy is not produced', () async {
    final policies = await TestPolicies.create();
    Future<List<SuiteId>> orderOf(int c1, int c2) async {
      final rules = {...baselineRules, _c1: c1, _c2: c2};
      final service = await PolicyService.create(
        policies.registry,
        TrustedRoot(
          policies.profile(testnetProfile),
          1,
          await policies.signed(1, rules: rules),
        ),
        MemoryPolicyStore(),
      );
      return service.current.preferenceOrder(Layer.onion);
    }

    await world.add(1);
    await world.add(2, suites: [_c1]);
    // SuiteState: 4 forbidden, 3 sunset
    for (final state in [3, 4]) {
      world.order = await orderOf(state, 2);
      final path = world.hops.selectPath()!;
      expect(path.suite.id, suiteId(_c2), reason: 'state $state');
      expect(world.idsOf(path), {world.id(1)});
      expect(world.hops.hopFor(world.id(2)), isNull);
    }
  });

  test('the earliest not_after of the hops, the closing one too', () async {
    await world.add(1, notAfter: _now + 9 * _day);
    await world.add(2, notAfter: _now + 7 * _day);
    await world.add(3, notAfter: _now + 5 * _day);

    expect(world.hops.selectPath()!.notAfter, _now + 5 * _day);
    final two = world.hops.selectPath(
      closingNodeId: world.id(2),
      excludeNodeIds: {world.id(3)},
    )!;
    expect(two.notAfter, _now + 7 * _day);
    expect(HEX.encode(two.hops.last.nodeId), world.id(2));
  });

  test('exclusions by node id and by proven address', () async {
    for (var i = 1; i <= 3; i++) {
      await world.add(i);
    }
    world.proven['10.0.0.2:1'] = world.id(2);

    final path = world.hops.selectPath(
      excludeNodeIds: {world.id(1)},
      excludeAddresses: {'10.0.0.2:1'},
    );

    expect(world.idsOf(path), {world.id(3)});
  });

  test('soft exclusion goes by the proven address', () async {
    for (var i = 1; i <= 2; i++) {
      await world.add(i);
    }
    world.connected.addAll([1, 2]);
    world.proven['10.0.0.1:1'] = world.id(1);
    world.softAddresses.add('10.0.0.1:1');

    expect(world.idsOf(world.hops.selectPath(count: 1)), {world.id(2)});
  });

  test('a node the scorer avoids is left out', () async {
    for (var i = 1; i <= 4; i++) {
      await world.add(i);
    }
    for (var i = 0; i < 3; i++) {
      world.scorer.recordFailure([world.id(4)]);
    }

    for (var i = 0; i < 20; i++) {
      expect(
        world.idsOf(world.hops.selectPath()),
        isNot(contains(world.id(4))),
      );
    }
  });

  test('one hop of what only one node named, while others are left', () async {
    for (var i = 1; i <= 8; i++) {
      await world.add(i);
    }
    // 1 names 1..6; 7 and 8 are named by two
    world.connected.add(1);
    world.named[1] = [2, 3, 4, 5, 6, 7, 8];
    world.named[9] = [7, 8];
    final ofOne = {for (var i = 1; i <= 6; i++) world.id(i)};

    for (var i = 0; i < 30; i++) {
      final ids = world.idsOf(world.hops.selectPath());
      expect(ids, hasLength(3));
      expect(ids.intersection(ofOne), hasLength(1));
      // the closing node is that one
      final closed = world.hops.selectPath(
        count: 2,
        closingNodeId: world.id(1),
      );
      expect(world.idsOf(closed).intersection(ofOne), {world.id(1)});
    }
  });

  test('a single node that names all still gives a full path', () async {
    for (var i = 1; i <= 4; i++) {
      await world.add(i);
    }
    world.connected.add(1);
    world.named[1] = [2, 3, 4];

    expect(world.hops.selectPath()!.hops, hasLength(3));
  });

  test('a node with failures is not chosen while others are left', () async {
    for (var i = 1; i <= 6; i++) {
      await world.add(i);
    }
    // 6 is the only one its namer named
    world.connected.add(1);
    world.named[1] = [2, 3, 4, 5];
    world.named[9] = [6];
    for (var i = 0; i < 6; i++) {
      world.scorer.recordFailure([world.id(6)]);
    }

    for (var i = 0; i < 50; i++) {
      expect(
        world.idsOf(world.hops.selectPath()),
        isNot(contains(world.id(6))),
      );
    }
  });

  test('all usable nodes come before one with failures', () async {
    for (var i = 1; i <= 4; i++) {
      await world.add(i);
    }
    world.connected.add(1);
    world.named[1] = [2];
    world.named[8] = [3];
    world.named[9] = [4];
    for (var i = 0; i < 6; i++) {
      world.scorer.recordFailure([world.id(3)]);
      world.scorer.recordFailure([world.id(4)]);
    }

    for (var i = 0; i < 30; i++) {
      expect(
        world.idsOf(world.hops.selectPath()),
        containsAll([world.id(1), world.id(2)]),
      );
    }
  });

  test('bundles without a known namer come last', () async {
    for (var i = 1; i <= 5; i++) {
      await world.add(i);
    }
    world.connected.add(1);
    world.named[8] = [2];
    world.named[9] = [3];

    for (var i = 0; i < 30; i++) {
      expect(world.idsOf(world.hops.selectPath()), {
        world.id(1),
        world.id(2),
        world.id(3),
      });
    }
  });

  test('bundles without a known namer alone give a full path', () async {
    for (var i = 1; i <= 4; i++) {
      await world.add(i);
    }

    expect(world.hops.selectPath()!.hops, hasLength(3));
  });

  test('what only a left out connected node named comes last', () async {
    for (var i = 1; i <= 6; i++) {
      await world.add(i);
    }
    world.connected.addAll([1, 2]);
    world.named[1] = [3, 4];
    world.named[2] = [5];
    world.named[9] = [6];
    final ofLeftOut = {world.id(3), world.id(4)};

    for (var i = 0; i < 30; i++) {
      final ids = world.idsOf(
        world.hops.selectPath(count: 2, excludeNodeIds: {world.id(1)}),
      );
      expect(ids, hasLength(2));
      expect(ids.intersection(ofLeftOut), isEmpty);
    }
  });

  test('a left out only connection still leaves a full path', () async {
    for (var i = 1; i <= 4; i++) {
      await world.add(i);
    }
    world.connected.add(1);
    world.named[1] = [2, 3, 4];

    final path = world.hops.selectPath(excludeNodeIds: {world.id(1)});

    expect(world.idsOf(path), {world.id(2), world.id(3), world.id(4)});
  });

  test('a second of one namer comes before one without a namer', () async {
    for (var i = 1; i <= 7; i++) {
      await world.add(i);
    }
    world.connected.add(1);
    world.named[1] = [2, 3, 4, 5];
    final unnamed = {world.id(6), world.id(7)};

    for (var i = 0; i < 50; i++) {
      final ids = world.idsOf(world.hops.selectPath());
      expect(ids, hasLength(3));
      expect(ids.intersection(unnamed), isEmpty);
    }
  });

  test('and before one only a left out connected node named', () async {
    for (var i = 1; i <= 7; i++) {
      await world.add(i);
    }
    world.connected.addAll([1, 2]);
    world.named[1] = [3, 4];
    world.named[2] = [5, 6, 7];
    final ofLeftOut = {world.id(3), world.id(4)};

    for (var i = 0; i < 50; i++) {
      final ids = world.idsOf(
        world.hops.selectPath(excludeNodeIds: {world.id(1)}),
      );
      expect(ids, hasLength(3));
      expect(ids.intersection(ofLeftOut), isEmpty);
    }
  });
}
