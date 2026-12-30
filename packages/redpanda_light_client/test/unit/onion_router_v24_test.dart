/// The protocol-24 packets of [OnionRouter24], opened hop by hop, over key
/// bundles with fake identity signatures and real onion keys.
library;

import 'dart:typed_data';

import 'package:hex/hex.dart';
import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/identity/identity.dart';
import 'package:redpanda_light_client/src/crypto/picture_pieces.dart';
import 'package:redpanda_light_client/src/crypto/policy/policy_view.dart';
import 'package:redpanda_light_client/src/crypto/proto/proto.dart';
import 'package:redpanda_light_client/src/crypto/provider/standard_crypto_provider.dart';
import 'package:redpanda_light_client/src/crypto/suite/suite.dart';
import 'package:redpanda_light_client/src/domain/reverse_garlic_block.dart';
import 'package:redpanda_light_client/src/garlic/bundle_hop_selector.dart';
import 'package:redpanda_light_client/src/garlic/garlic_builder.dart';
import 'package:redpanda_light_client/src/garlic/hop_selector.dart';
import 'package:redpanda_light_client/src/garlic/onion_open_v24.dart';
import 'package:redpanda_light_client/src/garlic/onion_packet_v24.dart';
import 'package:redpanda_light_client/src/garlic/onion_router.dart';
import 'package:redpanda_light_client/src/garlic/onion_router_v23.dart';
import 'package:redpanda_light_client/src/garlic/onion_router_v24.dart';
import 'package:redpanda_light_client/src/garlic/picture_piece_size.dart';
import 'package:redpanda_light_client/src/garlic/return_path24.dart';
import 'package:redpanda_light_client/src/peer_repository.dart';
import 'package:test/test.dart';

import '../crypto_core/support/counting_provider.dart';
import '../crypto_core/support/fake_algorithms.dart';

const _now = 1800000000;
const _day = 86400;
const _c1 = 0x0201;
const _c2 = 0x0202;
final _signerId = List.filled(32, 5);

class _Policy implements PolicyView {
  List<SuiteId> order = [suiteId(_c1), suiteId(_c2)];

  @override
  List<SuiteId> preferenceOrder(Layer layer) => order;

  List<SuiteId> sunset = [];

  @override
  bool accepts(SuiteId suite) =>
      order.contains(suite) || sunset.contains(suite);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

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
      unixSeconds: () => _now,
      acceptsSigSet: (_) => true,
    );
    hops = BundleHopSelector(
      HopSelector(InMemoryPeerRepository()),
      registry: registry,
      suiteOrder: () => policy.order,
      bundles: () => {
        for (final f in verifier.cachedFingerprints) f: ?verifier.peek(f),
      },
      connectedNodes: () => {},
      namedBy: (f) => {f},
    );
    router = OnionRouter24(
      hops: () => hops,
      policy: () => policy,
      now: () => DateTime.fromMillisecondsSinceEpoch(_now * 1000),
    );
  }

  final policy = _Policy();
  late final SuiteRegistry registry;
  late final BundleVerifier verifier;
  late final BundleHopSelector hops;
  late final OnionRouter24 router;

  /// The onion key of each node, by node id.
  final Map<String, PrivateKey> keys = {};

  OnionSuite suite(int id) => registry.findOnion(suiteId(id))!;

  Uint8List _key(int identity, int alg) => Uint8List(32)
    ..[0] = identity
    ..[1] = alg & 0xff;

  /// Adds a node and returns its node id; [unusable] gives it a key without a
  /// shared secret.
  Future<String> add(
    int identity, {
    int notAfter = _now + 20 * _day,
    List<int> suites = const [_c1, _c2],
    bool unusable = false,
  }) async {
    final onion = await suite(_c1).dh.generateKeyPair();
    final tlv = Uint8List.fromList([
      for (final id in registry.anchorSet('anchor-node-v1').algIds) ...[
        ...id.toBytes(),
        0,
        32,
        ..._key(identity, algIdValue(id)),
      ],
    ]);
    final print = IdentityAnchor.decode(registry, tlv).fingerprint;
    var nonce = Uint8List(8);
    for (var i = 0; !ProofOfWork.satisfies(registry, print, nonce); i++) {
      nonce = Uint8List(8)..buffer.asByteData().setUint64(0, i);
    }
    final bytes = WireKeyBundle(
      identityTlv: tlv,
      powNonce: nonce,
      seq: 1,
      notAfter: notAfter,
      sigKeys: [
        for (final id in [0x0201, 0x0203]) WireTypedKey(id, _key(identity, id)),
      ],
      kemKeys: [
        WireTypedKey(0x0181, unusable ? Uint8List(32) : onion.publicKey.bytes),
      ],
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
    final nodeId = BundleHopSelector.nodeIdOf(print);
    keys[nodeId] = onion.privateKey;
    return nodeId;
  }

  /// Opens [packet] hop by hop along [path] down to the innermost command.
  Future<Uint8List> open(Uint8List packet, OnionPath path) async {
    var current = packet;
    for (var i = 0; ; i++) {
      final hop = HEX.encode(path.hops[i].nodeId);
      expect(current[0], OnionPacketV24.version);
      expect(SuiteId.readFrom(current, 1), path.suite!.id);
      expect(HEX.encode(current.sublist(7, 27)), hop);
      final plain = await openOnionLayerV24(
        current,
        keys[hop]!,
        registry.findOnion,
      );
      if (i == path.length - 1) return plain;
      expect(plain[0], GarlicBuilder.cmdForward);
      current = OnionPacketV24.buildPacket(
        path.suite!,
        plain.sublist(1, 21),
        plain.sublist(21),
      );
    }
  }
}

final _ohId = List.filled(20, 4);
final _tag = List.filled(16, 5);

void main() {
  late _World world;
  setUp(() {
    world = _World();
    overrideCryptoForTesting(CryptoRoot.fromRegistry(world.registry));
  });
  tearDown(resetCryptoForTesting);

  Future<OnionPath> threeHops() async {
    for (var i = 1; i <= 3; i++) {
      await world.add(i);
    }
    return world.router.selectPath(count: 3);
  }

  for (final id in [_c1, _c2]) {
    test('a full picture piece fits 3 and 4 hops of suite $id', () async {
      world.policy.order = [suiteId(id)];
      for (var i = 1; i <= 4; i++) {
        await world.add(i);
      }
      // sealed, see PicturePieces
      final item = Uint8List(picturePieceSize() + PicturePieces.overhead);
      for (final count in [3, 4]) {
        final path = world.router.selectPath(count: count);
        expect(path.length, count);
        await world.open(
          await world.router.deliver(path: path, ohId: _ohId, payload: item),
          path,
        );
      }
    });
  }

  test('a path keeps its suite and takes the earliest end', () {
    final hop = GarlicHop(nodeId: _ohId, encryptionPublicKey: Uint8List(32));
    final c1 = world.suite(_c1);
    final a = OnionPath([hop], suite: c1, notAfter: 20);
    final b = OnionPath([hop, hop], notAfter: 10);
    expect(a.followedBy(b).suite, c1);
    expect(b.followedBy(a).suite, c1);
    expect(a.followedBy(b).notAfter, 10);
    expect(b.followedBy(a).notAfter, 10);
    expect(a.followedBy(OnionPath.empty).notAfter, 20);
    expect(a.followedBy(b).length, 3);
    final other = a.withHops([hop, hop]);
    expect((other.length, other.suite, other.notAfter), (2, c1, 20));
    expect(
      () => a.followedBy(OnionPath([hop], suite: world.suite(_c2))),
      throwsA(isA<AssertionError>()),
    );
  });

  test('each router takes only the blocks of its protocol', () {
    ReverseGarlicBlock block(int? suite) => ReverseGarlicBlock(
      version: suite == null ? 1 : ReverseGarlicBlock.suiteVersion,
      suite: suite == null ? null : suiteId(suite),
      expiryTs: _now * 1000 + 1000,
      sessionTag: _tag,
      ohId: _ohId,
      hops: [GarlicHop(nodeId: _ohId, encryptionPublicKey: Uint8List(32))],
    );
    final old = OnionRouter23(HopSelector(InMemoryPeerRepository()));
    expect(old.blockPath(block(null))?.length, 1);
    expect(old.blockPath(block(_c1)), isNull);
    expect(world.router.blockPath(block(null)), isNull);
    expect(world.router.blockPath(block(_c1))?.suite?.id, suiteId(_c1));
  });

  test('each kind of packet opens hop by hop', () async {
    final path = await threeHops();
    expect(path.suite!.id, suiteId(_c1));
    final router = world.router;
    final back = router.returnPath(
      ackOhId: _ohId,
      ackSessionTag: _tag,
      path: path,
    );

    final deliver = await world.open(
      await router.deliver(path: path, ohId: _ohId, payload: [1, 2, 3]),
      path,
    );
    expect(deliver.first, GarlicBuilder.cmdDeliver);
    final acked = await world.open(
      await router.deliver(
        path: path,
        ohId: _ohId,
        payload: [1],
        sessionTag: _tag,
        returnPath: back,
      ),
      path,
    );
    expect(acked.first, GarlicBuilder.cmdDeliverAcked);
    // command, oh id, tag length, tag, then the return path
    final block = ReturnPath24.deserialize(
      acked.sublist(
        38,
        38 + ReturnPath24.serializedLength(world.suite(_c1), 3),
      ),
      world.registry.findOnion,
    );
    expect(block.suite.id, suiteId(_c1));
    expect(block.expiresAt, _now + _day);
    expect(block.hops.length, 3);
    final store = await world.open(
      await router.recordStore(path: path, kademliaStore: [7]),
      path,
    );
    expect(store, [GarlicBuilder.cmdRecordStore, 0, 0, 0, 1, 7]);
    final lookup = await world.open(
      await router.recordLookup(
        path: path,
        recordKey: _ohId,
        signerId: _signerId,
        returnPath: back,
      ),
      path,
    );
    expect(lookup.first, GarlicBuilder.cmdRecordLookup);
    expect(lookup.sublist(21, 53), _signerId);
  });

  test('a lookup without a signer id is refused', () async {
    final path = await threeHops();
    final back = world.router.returnPath(
      ackOhId: _ohId,
      ackSessionTag: _tag,
      path: path,
    );
    await expectLater(
      world.router.recordLookup(
        path: path,
        recordKey: _ohId,
        signerId: const [],
        returnPath: back,
      ),
      throwsArgumentError,
    );
  });

  test(
    'a return path ends a day after its first bundle at the latest',
    () async {
      await world.add(1, notAfter: _now + 60);
      final path = world.router.selectPath(count: 1);
      expect(path.notAfter, _now + 60);
      final back = world.router.returnPath(
        ackOhId: _ohId,
        ackSessionTag: _tag,
        path: OnionPath(path.hops, suite: path.suite, notAfter: _now - 60),
      );
      final plain = await world.open(
        await world.router.recordLookup(
          path: path,
          recordKey: _ohId,
          signerId: _signerId,
          returnPath: back,
        ),
        path,
      );
      final block = ReturnPath24.deserialize(
        plain.sublist(53),
        world.registry.findOnion,
      );
      expect(block.expiresAt, _now - 60 + _day);
    },
  );

  test('a forbidden suite is neither chosen nor built', () async {
    final path = await threeHops();
    final block = ReverseGarlicBlock(
      version: ReverseGarlicBlock.suiteVersion,
      suite: suiteId(_c1),
      expiryTs: _now * 1000 + 1000,
      sessionTag: _tag,
      ohId: _ohId,
      hops: path.hops,
    );
    expect(world.router.blockPath(block), isNotNull);
    world.policy.order = [suiteId(_c2)];
    expect(world.router.selectPath(count: 3).suite!.id, suiteId(_c2));
    expect(world.router.blockPath(block), isNull);
    await expectLater(
      world.router.deliver(path: path, ohId: _ohId, payload: [1]),
      throwsStateError,
    );
  });

  test('a closing node decides about the suite with the relays', () async {
    final host = await world.add(9, suites: [_c2]);
    for (var i = 1; i <= 3; i++) {
      await world.add(i);
    }
    final path = world.router.selectPath(count: 3, closingNodeId: host);
    expect(path.suite!.id, suiteId(_c2));
    expect(path.length, 3);
    expect(path.hops.map((h) => HEX.encode(h.nodeId)), isNot(contains(host)));
    final closing = world.router.hopOf(
      nodeId: host,
      handshakeKey: null,
      along: path,
    )!;
    expect(closing.suite!.id, suiteId(_c2));
    // an unknown closing node leaves the path open
    final open = world.router.selectPath(count: 3, closingNodeId: 'ab' * 20);
    expect(open.length, 3);
  });

  test('without bundles there is no path; with them there is', () async {
    expect(world.router.selectPath(count: 3).isEmpty, isTrue);
    final node = 'ab' * 20;
    expect(world.router.hopOf(nodeId: node, handshakeKey: null), isNull);
    final added = await world.add(1);
    expect(world.router.selectPath(count: 3).length, 1);
    expect(world.router.hopOf(nodeId: added, handshakeKey: null), isNotNull);
  });

  test('a node whose key cannot be used is never a hop', () async {
    await world.add(1);
    final bad = await world.add(2, unusable: true);
    expect(world.router.selectPath(count: 3).length, 1);
    expect(world.router.hopOf(nodeId: bad, handshakeKey: null), isNull);
    expect(world.hops.hasRelay(), isTrue);
  });

  test('every value left out gives no shared secret', () async {
    final dh = world.suite(_c1).dh;
    final own = await dh.generateKeyPair();
    for (final value in [
      '00' * 32,
      '01${'00' * 31}',
      'e0eb7a7c3b41b8ae1656e3faf19fc46ada098deb9c32b1fd866205165f49b800',
      '5f9c95bca3508c24b1d0b1559c83ef5b04445cc4581c8e86d8224eddd09f1157',
      'ec${'ff' * 30}7f',
      'ed${'ff' * 30}7f',
      'ee${'ff' * 30}7f',
    ]) {
      for (final top in [0, 0x80]) {
        final bytes = HEX.decode(value)..[31] |= top;
        final shared = await dh.agree(
          own.privateKey,
          dh.publicKeyFromBytes(bytes),
        );
        expect(OnionPacketV24.isDegenerate(shared), isTrue, reason: value);
      }
    }
  });

  test('a closing node that leaves no relay leaves the path open', () async {
    final host = await world.add(9, suites: [_c2]);
    await world.add(1, suites: [_c1]);
    final path = world.router.selectPath(count: 3, closingNodeId: host);
    expect(path.length, 1);
    expect(path.suite!.id, suiteId(_c1));
  });

  test('a suite no longer produced is not built with', () async {
    final path = await threeHops();
    final back = world.router.returnPath(
      ackOhId: _ohId,
      ackSessionTag: _tag,
      path: path,
    );
    final block = world.router.blockPath(
      ReverseGarlicBlock(
        version: ReverseGarlicBlock.suiteVersion,
        suite: suiteId(_c1),
        expiryTs: _now * 1000 + 1000,
        sessionTag: _tag,
        ohId: _ohId,
        hops: path.hops,
      ),
    )!;
    // still accepted, no longer offered
    world.policy
      ..order = [suiteId(_c2)]
      ..sunset = [suiteId(_c1)];
    Future<Uint8List> send(OnionPath over, [OnionReturnPath? returnPath]) =>
        world.router.deliver(
          path: over,
          ohId: _ohId,
          payload: [1],
          returnPath: returnPath,
        );
    await expectLater(send(path), throwsStateError);
    await expectLater(send(block, back), throwsStateError);
    await world.open(await send(block), block);
  });

  test('a bad key in a block ends that block, not the node', () async {
    final node = await world.add(1);
    final path = world.router.selectPath(count: 1);
    final block = ReverseGarlicBlock(
      version: ReverseGarlicBlock.suiteVersion,
      suite: suiteId(_c1),
      expiryTs: _now * 1000 + 1000,
      sessionTag: _tag,
      ohId: _ohId,
      hops: [
        GarlicHop(
          nodeId: path.hops.single.nodeId,
          encryptionPublicKey: Uint8List(32),
        ),
      ],
    );
    await expectLater(
      world.router.deliver(
        path: world.router.blockPath(block)!,
        ohId: _ohId,
        payload: [1],
      ),
      throwsStateError,
    );
    expect(world.router.blockPath(block), isNull);
    expect(world.router.hopOf(nodeId: node, handshakeKey: null), isNotNull);
  });

  for (final id in [_c1, _c2]) {
    test('the budgets of suite $id are the limits of the builder', () async {
      world.policy.order = [suiteId(id)];
      final path = await threeHops();
      final router = world.router;
      final back = router.returnPath(
        ackOhId: _ohId,
        ackSessionTag: _tag,
        path: path,
      );
      final plain = router.maxPayload(3, suite: path.suite);
      final acked = router.maxAckedPayload(
        3,
        tagged: false,
        returnHopCount: 3,
        suite: path.suite,
        returnSuite: path.suite,
      );
      expect(router.maxPayload(3), plain);
      expect(const OnionBudgets24().maxPayload(3), lessThanOrEqualTo(plain));
      for (final (limit, returnPath) in [(plain, null), (acked, back)]) {
        Future<Uint8List> send(int length) => router.deliver(
          path: path,
          ohId: _ohId,
          payload: Uint8List(length),
          returnPath: returnPath,
        );
        await world.open(await send(limit), path);
        await expectLater(send(limit + 1), throwsStateError);
      }
    });
  }
}
