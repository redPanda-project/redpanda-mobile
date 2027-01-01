/// The protocol-24 client against the small node of `helpers/node24.dart`
/// over a socket without a network: when it dials, what it holds against a
/// node, and what a policy of the node does.
library;

import 'package:redpanda_light_client/src/domain/message_body.dart';
import 'package:redpanda_light_client/src/domain/routing_ack.dart';
import 'package:redpanda_light_client/src/domain/oh_descriptor.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:hex/hex.dart';
import 'package:redpanda_light_client/src/client/isolate_client.dart';
import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/diagnostics/diag_catalogue.dart';
import 'package:redpanda_light_client/src/diagnostics/rp_diag.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/domain/channel.dart';
import 'package:redpanda_light_client/src/domain/crypto_state_update.dart';
import 'package:redpanda_light_client/src/logging/logger.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import 'package:redpanda_light_client/src/network/v24/frame_reader.dart';
import 'package:redpanda_light_client/src/network/v24/frame_type.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';
import 'package:redpanda_light_client/src/peer_repository.dart';
import 'package:test/test.dart';

import '../crypto_core/support/policy_fixtures.dart';
import '../helpers/derived_registration.dart';
import '../helpers/fake_time.dart';
import '../helpers/garlic_test_utils.dart';
import '../helpers/memory_crypto_store.dart';
import '../helpers/node24.dart';
import '../helpers/policy_vectors.dart';
import '../helpers/socket24.dart';

const _node = '10.0.0.1:1';
const _other = '10.0.0.2:2';

late List<Node24Identity> _identities;
late List<Uint8List> _rootKeys;

/// What the client reports about an address.
typedef _Report = ({String address, bool success, bool failure, String? node});

class _Repository extends InMemoryPeerRepository {
  final List<_Report> reports = [];

  @override
  void updatePeer(
    String address, {
    String? nodeId,
    String? encryptionPublicKey,
    int? latencyMs,
    bool? isSuccess,
    bool? isFailure,
  }) {
    if (isSuccess == true || isFailure == true || nodeId != null) {
      reports.add((
        address: address,
        success: isSuccess == true,
        failure: isFailure == true,
        node: nodeId,
      ));
    }
    super.updatePeer(
      address,
      nodeId: nodeId,
      encryptionPublicKey: encryptionPublicKey,
      latencyMs: latencyMs,
      isSuccess: isSuccess,
      isFailure: isFailure,
    );
  }

  /// Everything the client has stored about [address] so far.
  List<_Report> of(String address) => [
    for (final report in reports)
      if (report.address == address) report,
  ];
}

/// One client, the nodes behind the addresses it dials, and the clock.
class _World {
  final FakeTime time = FakeTime(
    DateTime.fromMillisecondsSinceEpoch(node24Now * 1000),
  );
  final _Repository repository = _Repository();

  /// Every socket the client has been given, in the order of the dials.
  final List<({String address, Socket24 socket})> dials = [];

  /// How the next socket for an address is made; a node of epoch 1 by default.
  final Map<String, Socket24 Function()> answers = {};
  late RedPandaLightClient client;

  static Node24 node({int identity = 0, String policy = 'baseline'}) => Node24(
    _identities[identity],
    epoch: policy == 'baseline' ? 1 : 2,
    signedPolicy: vectorPolicy(policy),
  );

  Future<Socket> _dial(String host, int port) async {
    final address = '$host:$port';
    final make = answers[address];
    if (make == null) throw const SocketException('unreachable in this test');
    final socket = make();
    dials.add((address: address, socket: socket));
    return socket;
  }

  Socket24 get socket => dials.last.socket;

  Future<void> build({
    List<String> seeds = const [_node],
    String seedPins = '',
    String? root,
    bool noRoot = false,
    bool Function(dynamic peer)? hops,
    bool relayHops = true,
    SocketFactory24? factory,
  }) async {
    final keys = await KeyPair.generate();
    client = RedPandaLightClient(
      selfNodeId: NodeId.fromPublicKey(keys),
      selfKeys: keys,
      seeds: seeds,
      protocol24: true,
      testRootJson: noRoot ? null : root ?? testnetRootJson,
      seedPins: seedPins,
      peerRepository: repository,
      socketFactory: factory ?? _dial,
      now: time.clock,
      createTimer: time.create,
      hopCandidateFilter: hops,
      relayHops: relayHops,
    );
    addTearDown(client.disconnect);
  }

  /// A client with a stored state that dials [_node].
  static Future<_World> connected() async {
    final world = _World();
    world.answers[_node] = () => Socket24(node());
    await world.build();
    await useMemoryCryptoStore(world.client);
    await world.settle();
    expect(world.client.peerForTesting(_node)!.canSendCommands, isTrue);
    return world;
  }

  /// Lets the loads, the handshakes and the writes finish.
  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      await pumpEventQueue(times: 200);
    }
  }

  /// The next connection check of the client, past every backoff.
  Future<void> nextCheck() async {
    time.now = time.now.add(const Duration(seconds: 31));
    await client.addPeer(_node);
    await settle();
  }

  /// The standing links ping and are answered: data arrives, which is what a
  /// failed dial needs to count.
  Future<void> pingLinks() async {
    await time.fire();
    await settle();
  }
}

typedef SocketFactory24 = Future<Socket> Function(String host, int port);

/// The info lines logged during a test.
List<String> _infoLines() {
  final lines = <String>[];
  final previous = RpLog.sink;
  RpLog.sink = (message, level) {
    if (level == LogLevel.info) lines.add(message);
  };
  addTearDown(() => RpLog.sink = previous);
  return lines;
}

/// The diagnostics events emitted during a test.
List<DiagEvent> _diagEvents() {
  final events = <DiagEvent>[];
  final previous = RpDiag.sink;
  RpDiag.sink = events.add;
  RpDiag.setEnabled(true);
  addTearDown(() {
    RpDiag.setEnabled(false);
    RpDiag.sink = previous;
  });
  return events;
}

String _nodeIdOf(int identity) =>
    HEX.encode(_identities[identity].fingerprint.bytes.sublist(0, 20));

/// An `Alert` as anybody on the path could send it.
Uint8List _alert(List<int> signedPolicy) => frameBytes(
  HandshakeType.alert,
  // code 1 (field 1), then the signed policy (field 2)
  [0x08, 1, 0x12, ..._varint(signedPolicy.length), ...signedPolicy],
);

/// The root of `TestPolicies.create()`, with [baseline] as its own.
String _rootJson(Uint8List baseline) => jsonEncode({
  'format': 'redpanda-policy-root',
  'version': 1,
  'rootProfile': testnetProfile,
  'minPolicyEpoch': 1,
  'publicKeys': [for (final key in _rootKeys) base64Encode(key)],
  'signedBaseline': base64Encode(baseline),
});

/// A protobuf varint.
List<int> _varint(int value) {
  final out = <int>[];
  while (value >= 0x80) {
    out.add((value & 0x7f) | 0x80);
    value >>= 7;
  }
  return out..add(value);
}

void main() {
  setUpAll(() async {
    _identities = [await Node24Identity.load(0), await Node24Identity.load(1)];
    final signer = await TestPolicies.create();
    final ed = await signer.provider
        .signer(ed25519Id)
        .deriveKeyPair(List.filled(32, 7), '');
    _rootKeys = [ed.publicKey.bytes, Uint8List(64)..fillRange(0, 64, 7)];
  });

  test('a send whose first copy cannot be handed over still times '
      'out', () async {
    final world = await _World.connected();
    final updates = <RoutingAckUpdate>[];
    world.client.stateUpdates.listen((u) {
      if (u is RoutingAckUpdate) updates.add(u);
    });
    final theirs = [
      for (var i = 0; i < 2; i++)
        await derivedRegistration(
          protocol24: true,
          channelId: 'theirs',
          serverEndpoint: 'elsewhere$i:1',
        ),
    ];
    world.client.addChannelKeys(
      'chan',
      List<int>.filled(32, 7),
      counterpartOhSet: [
        for (var i = 0; i < 2; i++)
          OHDescriptor(
            serverEndpoint: 'elsewhere$i:1',
            handleId: theirs[i].ohId,
            authPublicKey: theirs[i].keypair.publicKeyBytes,
          ),
      ],
      isChannelCreator: true,
    );
    await world.client.restoreOutboundHandle(
      await derivedRegistration(
        protocol24: true,
        channelId: 'chan',
        serverEndpoint: _node,
      ),
    );
    var submits = 0;
    world.client.beforeSubmitForTesting = () {
      if (submits++ == 0) throw StateError('not handed over');
    };

    final id = await world.client.sendMessage(
      'chan',
      const MessageBody(text: 'hello'),
    );
    expect(submits, 2);
    expect(world.client.lastSendAckRequested, isTrue);
    // The receipt of the second copy, and the timeout standing in for the first.
    expect(world.client.outstandingAcksForTesting, 2);

    world.client.reapExpiredAcksForTesting(
      world.time.now.add(const Duration(days: 40000)).millisecondsSinceEpoch,
    );
    await world.settle();
    expect(updates.single.messageIdHex, id);
  });

  group('dialing', () {
    test('waits for the stored crypto state', () async {
      final world = _World()..answers[_node] = () => Socket24(_World.node());
      await world.build();
      await world.client.connect();
      await world.settle();
      expect(world.dials, isEmpty);

      await useMemoryCryptoStore(world.client);
      await world.settle();
      expect(world.dials, hasLength(1));
    });

    test('never happens without a root, which is said once', () async {
      final lines = _infoLines();
      final world = _World()..answers[_node] = () => Socket24(_World.node());
      await world.build(noRoot: true);
      await useMemoryCryptoStore(world.client);
      await world.client.connect();
      await world.nextCheck();
      await world.nextCheck();
      expect(world.dials, isEmpty);
      expect(lines.where((l) => l.contains('no root to trust')), hasLength(1));
    });

    test('connects, and stores what the node has proven', () async {
      final world = await _World.connected();
      final peer = world.client.peerForTesting(_node)!;
      final nodeId = HEX.encode(
        _identities[0].fingerprint.bytes.sublist(0, 20),
      );
      expect(peer.discoveredNodeId, nodeId);
      expect(peer.discoveredEncryptionKey, isNull);
      expect(peer.identity, _identities[0].fingerprint);
      expect(peer.isPinned, isFalse);
      expect(peer.isEncryptionActive, isTrue);
      expect(peer.isHandshakeVerified, isTrue);
      expect(world.client.isEncryptionActive, isTrue);
      expect(world.repository.of(_node).map((r) => r.node), contains(nodeId));
      expect(world.repository.of(_node).where((r) => r.failure), isEmpty);
      // the first PING, the request for peers
      expect(world.socket.node.received.map((f) => f.type), [
        Command24.ping.byte,
        Command24.requestPeerList.byte,
      ]);
    });

    test('reports that a PING of the node has been answered', () async {
      final world = await _World.connected();
      expect(world.client.isPongSent, isFalse);
      await world.socket.send(Command24.ping.byte);
      await world.settle();
      expect(world.client.isPongSent, isTrue);
    });

    test('destroys a socket that comes after the shutdown', () async {
      final dialled = Completer<Socket>();
      final world = _World();
      await world.build(factory: (host, port) => dialled.future);
      await useMemoryCryptoStore(world.client);
      await world.settle();
      await world.client.disconnect();
      final socket = Socket24(_World.node());
      dialled.complete(socket);
      await world.settle();
      expect(socket.destroyed, isTrue);
      expect(socket.written, isEmpty);
    });

    test('goes by the baseline while the stored policy cannot be read, and '
        'redials when it can', () async {
      var dials = 0;
      final world = _World();
      // the first node ends every dial before it has said anything
      world.answers[_node] = () {
        final socket = Socket24(_World.node());
        if (dials++ == 0) scheduleMicrotask(socket.drop);
        return socket;
      };
      await world.build();
      world.client.stateUpdates.listen((update) {
        if (update is PolicyStoreRequest) {
          world.client.confirmPolicyPersisted(
            update.signedPolicy,
            stored: true,
          );
        }
      });
      await world.client.restoreCryptoState(
        const StoredCryptoState(policyUnreadable: true),
      );
      await world.settle();
      expect(world.dials, hasLength(1));

      await world.client.restoreCryptoState(
        StoredCryptoState(signedPolicy: vectorPolicy('switch')),
      );
      await world.settle();
      // no clock has moved: the backoff was dropped
      expect(world.dials, hasLength(2));
      expect(world.client.peerForTesting(_node)!.canSendCommands, isTrue);
    });

    test('closes a connection to a silent node after the deadline', () async {
      final world = _World()
        ..answers[_node] = () => Socket24(_World.node())..deaf = true;
      await world.build();
      await useMemoryCryptoStore(world.client);
      await world.settle();
      await world.time.advance(const Duration(seconds: 10));
      expect(world.socket.destroyed, isTrue);
      expect(world.repository.of(_node).where((r) => r.failure), hasLength(1));
    });
  });

  group('an injected plaintext Alert', () {
    for (final (name, policy) in [
      ('with the policy in force', vectorPolicy('baseline')),
      ('with bytes that are no policy', Uint8List.fromList([1, 2, 3])),
    ]) {
      test('$name changes nothing stored', () async {
        final world = _World()
          ..answers[_node] = () =>
              Socket24(_World.node())..firstAnswer = _alert(policy);
        final hop = await TestHop.generate(1);
        await world.build(hops: (peer) => true);
        world.repository.updatePeer(
          '10.9.0.1:5000',
          nodeId: HEX.encode(hop.nodeId),
          encryptionPublicKey: HEX.encode(hop.keys.publicKey),
        );
        final updates = <Object>[];
        world.client.stateUpdates.listen(updates.add);
        await useMemoryCryptoStore(world.client);
        await world.settle();

        expect(world.socket.destroyed, isTrue);
        expect(world.repository.of(_node), isEmpty);
        expect(updates.whereType<PolicyStoreRequest>(), isEmpty);

        // the next dial reaches the node, and a deposit goes out
        world.answers[_node] = () => Socket24(_World.node());
        await world.nextCheck();
        expect(world.client.peerForTesting(_node)!.canSendCommands, isTrue);
        final channel = await Channel.generate('alert');
        world.client.addChannelKeys(
          channel.id,
          channel.encryptionKey,
          counterpartOhSet: [await contact24(9)],
          isChannelCreator: true,
        );
        await world.client.sendMessage(
          channel.id,
          const MessageBody(text: 'still here'),
        );
        await world.settle();
        expect(
          world.socket.node.received.map((f) => f.type),
          contains(Command24.flaschenpostV2.byte),
        );
      });
    }
  });

  test('garlic routes know a node by the identity it has proven', () async {
    final lines = <String>[];
    final sink = RpLog.sink;
    final level = RpLog.minLevel;
    RpLog.sink = (message, _) => lines.add(message);
    RpLog.minLevel = LogLevel.debug;
    addTearDown(() {
      RpLog.sink = sink;
      RpLog.minLevel = level;
    });
    final world = _World()
      ..answers[_node] = (() => Socket24(_World.node()))
      ..answers[_other] = () => Socket24(_World.node(identity: 1));
    // the recipient's mailbox is at the other node, which is also the only
    // relay with a key bundle
    final proven = _identities[1].fingerprint.bytes.sublist(0, 20);
    // what is stored for that address is another node
    final stale = await TestHop.generate(3);
    world.repository.updatePeer(
      _other,
      nodeId: HEX.encode(stale.nodeId),
      encryptionPublicKey: HEX.encode(stale.keys.publicKey),
    );
    await world.build(seeds: [_node, _other], hops: (peer) => true);
    await useMemoryCryptoStore(world.client);
    await world.settle();
    // known from this connection, which is gone when the message is sent
    world.answers.remove(_other);
    world.dials.firstWhere((d) => d.address == _other).socket.drop();
    await world.settle();
    await world.nextCheck();

    await world.client.restoreOutboundHandle(
      await derivedRegistration(
        protocol24: true,
        channelId: 'the-routes',
        serverEndpoint: _node,
      ),
    );
    world.client.addChannelKeys(
      'the-routes',
      List.filled(32, 1),
      counterpartOhSet: [await contact24(9, endpoint: _other)],
      isChannelCreator: true,
    );
    await world.client.sendMessage(
      'the-routes',
      const MessageBody(text: 'message'),
    );

    final routes = lines.where((l) => l.contains('returnPath=ackOh=')).toList();
    expect(routes, hasLength(1));
    final name = HEX.encode(proven).substring(0, 8);
    // the depositing node does not come first on the way back
    expect(routes.single.split('returnPath=').last, isNot(contains(name)));
  });

  // E2E tests that kill a node rule out relays; without that the dead node
  // would be one.
  for (final (allowed, relays) in [(true, 2), (false, 0)]) {
    test('with relayHops $allowed a path has $relays relays', () async {
      final world = _World()
        ..answers[_node] = (() => Socket24(_World.node()))
        ..answers[_other] = () => Socket24(_World.node(identity: 1));
      await world.build(seeds: [_node, _other], relayHops: allowed);
      await useMemoryCryptoStore(world.client);
      await world.settle();

      final path = world.client.bundleHopsForTesting!.selectPath();

      expect(path?.hops.length ?? 0, relays);
    });
  }

  group('a relay that went down', () {
    Future<_World> two() async {
      final world = _World()
        ..answers[_node] = (() => Socket24(_World.node()))
        ..answers[_other] = () => Socket24(_World.node(identity: 1));
      await world.build(seeds: [_node, _other]);
      await useMemoryCryptoStore(world.client);
      await world.settle();
      expect(world.client.downNodesForTesting, isEmpty);
      world.answers.remove(_node);
      return world;
    }

    test('is noted when its connection breaks', () async {
      final world = await two();
      world.dials.firstWhere((d) => d.address == _node).socket.drop();
      // the other link pings once it has been silent
      await world.time.advance(const Duration(seconds: 14));
      await world.settle();

      expect(world.client.downNodesForTesting, {_nodeIdOf(0)});
    });

    test('is noted for a failed dial alone as well', () async {
      final world = await two();
      world.client.replacePeerForTesting(_node);
      await world.settle();
      // the other link pings once it has been silent
      await world.time.advance(const Duration(seconds: 14));
      await world.settle();

      expect(world.client.downNodesForTesting, {_nodeIdOf(0)});
    });
  });

  group('a failed handshake', () {
    Future<_World> failing(void Function(Node24 node) spoil) async {
      final world = _World();
      world.answers[_node] = () {
        final node = _World.node();
        spoil(node);
        return Socket24(node);
      };
      // another connection stands, so that a failed dial can count
      world.answers[_other] = () => Socket24(_World.node(identity: 1));
      await world.build(seeds: [_other]);
      await useMemoryCryptoStore(world.client);
      await world.settle();
      await world.client.addPeer(_node);
      await world.settle();
      await world.pingLinks();
      return world;
    }

    test('before the node has proven itself counts in memory', () async {
      final world = await failing(
        (node) => node.tamper = (type, body) => type == HandshakeType.verify
            ? (Uint8List.fromList(body)..[body.length - 1] ^= 1)
            : body,
      );
      for (var i = 0; i < 2; i++) {
        await world.nextCheck();
        await world.pingLinks();
      }
      expect(world.dials.where((d) => d.address == _node), hasLength(3));
      expect(world.repository.of(_node), isEmpty);
      expect(world.client.dialFailingForTesting(_node), isTrue);
    });

    test('at a bundle that is refused counts for backoff only', () async {
      // a bundle this side cannot accept: the ref names an older one than
      // the one it knows
      final world = await failing((node) {});
      await world.client.peerForTesting(_node)!.disconnect();
      await world.settle();
      world.answers[_node] = () => Socket24(_World.node()..refSeq = 1);
      final before = world.repository.of(_node).length;
      for (var i = 0; i < 4; i++) {
        await world.nextCheck();
        await world.pingLinks();
      }
      expect(world.dials.where((d) => d.address == _node), hasLength(5));
      expect(world.repository.of(_node), hasLength(before));
      expect(world.client.dialFailingForTesting(_node), isFalse);
    });
  });

  group('a policy of the node', () {
    test('is applied, and the connection stands', () async {
      final world = _World()
        ..answers[_node] = () => Socket24(_World.node(policy: 'switch'));
      await world.build();
      final updates = <Object>[];
      world.client.stateUpdates.listen(updates.add);
      await useMemoryCryptoStore(world.client);
      await world.settle();
      expect(updates.whereType<CryptoPolicyStatus>().last.epoch, 2);
      expect(world.client.peerForTesting(_node)!.canSendCommands, isTrue);
      expect(world.dials, hasLength(1));
    });

    test('that moved the own one on is dialled again at once, with nothing '
        'held against the node', () async {
      var dials = 0;
      final world = _World();
      world.answers[_node] = () {
        final node = _World.node(policy: 'switch');
        if (dials++ == 0) {
          node.tamper = (type, body) => type == HandshakeType.finished
              ? Uint8List.fromList(List.filled(body.length, 0))
              : body;
        }
        return Socket24(node);
      };
      await world.build();
      await useMemoryCryptoStore(world.client);
      await world.settle();
      // no clock has moved: no backoff was waited out
      expect(world.dials, hasLength(2));
      expect(world.client.peerForTesting(_node)!.canSendCommands, isTrue);
      expect(world.repository.of(_node).where((r) => r.failure), isEmpty);
    });

    test('leaves ends of connections unbooked for 5 minutes', () async {
      final world = _World()
        ..answers[_node] = () => Socket24(_World.node(policy: 'switch'));
      await world.build();
      await useMemoryCryptoStore(world.client);
      await world.settle();

      world.socket.drop();
      await world.settle();
      expect(world.repository.of(_node).where((r) => r.failure), isEmpty);

      await world.nextCheck();
      world.time.now = world.time.now.add(const Duration(minutes: 5));
      world.socket.drop();
      await world.settle();
      expect(world.repository.of(_node).where((r) => r.failure), hasLength(1));
    });

    test('is waited for 3 s when the store does not answer, and applied '
        'when it does', () async {
      final world = _World()
        ..answers[_node] = () => Socket24(_World.node(policy: 'switch'));
      await world.build();
      final asked = <Uint8List>[];
      final epochs = <int>[];
      world.client.stateUpdates.listen((update) {
        if (update is PolicyStoreRequest) asked.add(update.signedPolicy);
        if (update is CryptoPolicyStatus) epochs.add(update.epoch);
      });
      await world.client.restoreCryptoState(const StoredCryptoState());
      await world.settle();
      expect(asked, hasLength(1));
      expect(world.client.isEncryptionActive, isFalse);

      await world.time.advance(const Duration(seconds: 3));
      await world.settle();
      expect(world.client.peerForTesting(_node)!.canSendCommands, isTrue);
      expect(epochs, [1]);

      world.client.confirmPolicyPersisted(asked.single, stored: true);
      await world.settle();
      expect(epochs, [1, 2]);
    });

    test('of five connections at once, four are waited for', () async {
      final world = _World();
      final seeds = [for (var i = 1; i <= 5; i++) '10.0.1.$i:1'];
      for (final seed in seeds) {
        world.answers[seed] = () => Socket24(_World.node(policy: 'switch'));
      }
      await world.build(seeds: seeds);
      await world.client.restoreCryptoState(const StoredCryptoState());
      await world.settle();
      for (var i = 0; i < 2; i++) {
        await world.nextCheck();
      }
      expect(world.dials, hasLength(5));
      int standing() => seeds
          .where((s) => world.client.peerForTesting(s)!.canSendCommands)
          .length;
      // the one that is not waited for goes on at once
      expect(standing(), 1);
      await world.time.advance(const Duration(seconds: 3));
      await world.settle();
      expect(standing(), 5);
    });

    test('that leaves no link suite to offer ends the dialing', () async {
      final signer = await TestPolicies.create();
      overrideCryptoForTesting(CryptoRoot.fromRegistry(signer.registry));
      addTearDown(resetCryptoForTesting);
      final baseline = await signer.signed(1);
      final world = _World();
      world.answers[_node] = () =>
          Socket24(Node24(_identities[0], epoch: 1, signedPolicy: baseline));
      await world.build(root: _rootJson(baseline));
      await useMemoryCryptoStore(world.client);
      await world.settle();
      expect(world.dials, hasLength(1));

      final none = await signer.signed(2, rules: {0x0201: 2, 0x0301: 2});
      await world.client.acceptPolicy(none);
      await world.client.peerForTesting(_node)!.disconnect();
      await world.settle();
      await world.nextCheck();
      expect(world.dials, hasLength(1));
    });
  });

  group('seed pins', () {
    String pin(int identity) =>
        '$_node=${_identities[identity].fingerprint.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join()}';

    test('that name the node mark the connection', () async {
      final world = _World()..answers[_node] = () => Socket24(_World.node());
      final events = _diagEvents();
      await world.build(seedPins: pin(0));
      await useMemoryCryptoStore(world.client);
      await world.settle();
      final up = events.singleWhere((e) => e.name == DiagEvt.connUp);
      expect(up.attrs[DiagKey.pinned], isTrue);
      expect(world.client.peerForTesting(_node)!.isPinned, isTrue);
      expect(world.client.peerForTesting(_node)!.canSendCommands, isTrue);
    });

    test('that name another node end the handshake', () async {
      final lines = _infoLines();
      final world = _World()..answers[_node] = () => Socket24(_World.node());
      await world.build(seedPins: pin(1));
      await useMemoryCryptoStore(world.client);
      await world.settle();
      expect(world.socket.destroyed, isTrue);
      expect(world.client.isEncryptionActive, isFalse);
      expect(world.repository.of(_node), isEmpty);
      int said() => lines.where((l) => l.contains('pinned identity')).length;
      // a second dial within the minute, then one after it
      await world.nextCheck();
      expect(world.dials, hasLength(2));
      expect(said(), 1);
      await world.nextCheck();
      expect(said(), 2);
    });

    test('hold for the address a socket has reached', () async {
      final world = _World()
        ..answers[_other] = () =>
            Socket24(_World.node(), remote: '10.0.0.1', peerPort: 1);
      // the pinned seed cannot be dialled; another address leads to it
      await world.build(seedPins: pin(1));
      await useMemoryCryptoStore(world.client);
      await world.client.addPeer(_other);
      await world.settle();
      expect(world.socket.destroyed, isTrue);
      expect(world.client.peerForTesting(_other)?.canSendCommands, isNot(true));
    });

    test('keep the client from dialing a host name', () async {
      var asked = <String>[];
      final world = _World();
      await world.build(
        seedPins: pin(0),
        factory: (host, port) {
          asked.add(host);
          return Completer<Socket>().future;
        },
      );
      await useMemoryCryptoStore(world.client);
      await world.client.addPeer('localhost:5');
      await world.settle();
      expect(asked, ['10.0.0.1']);
    });

    test('that leave a seed unchecked are refused', () async {
      final keys = await KeyPair.generate();
      for (final (seeds, pins) in [
        ([_node, _other], pin(0)),
        (['seed.example:1'], pin(0)),
        ([_node], 'nonsense'),
        ([_node], '${pin(0)},${pin(0)}'),
      ]) {
        expect(
          () => RedPandaLightClient(
            selfNodeId: NodeId.fromPublicKey(keys),
            selfKeys: keys,
            seeds: seeds,
            protocol24: true,
            seedPins: pins,
          ),
          throwsArgumentError,
        );
        expect(
          () => RedPandaIsolateClient(
            seeds: seeds,
            protocol24: true,
            seedPins: pins,
          ),
          throwsArgumentError,
        );
      }
      // read with the switch on only
      await RedPandaLightClient(
        selfNodeId: NodeId.fromPublicKey(keys),
        selfKeys: keys,
        seeds: const [],
        seedPins: 'nonsense',
      ).disconnect();
    });
  });

  test('no hop key stored before protocol 24 is used', () async {
    final world = _World()..answers[_node] = () => Socket24(_World.node());
    final hop = await TestHop.generate(1);
    world.repository.updatePeer(
      '10.9.0.1:5000',
      nodeId: HEX.encode(hop.nodeId),
      encryptionPublicKey: HEX.encode(hop.keys.publicKey),
    );
    await world.build();
    await useMemoryCryptoStore(world.client);
    await world.settle();
    final channel = await Channel.generate('old keys');
    world.client.addChannelKeys(
      channel.id,
      channel.encryptionKey,
      counterpartOhSet: [await contact24(9)],
      isChannelCreator: true,
    );
    await world.client.sendMessage(
      channel.id,
      const MessageBody(text: 'by the node itself'),
    );
    await world.settle();
    final packets = [
      for (final frame in world.socket.node.received)
        if (frame.type == Command24.flaschenpostV2.byte) frame.body,
    ];
    // one hop, the connected node from its key bundle
    expect(packets.single.sublist(0, 3), [3, 2, 1]);
    expect(
      packets.single.sublist(7, 27),
      _identities[0].fingerprint.bytes.sublist(0, 20),
    );
  });

  test('another node behind an address is said once and marked', () async {
    final lines = _infoLines();
    final events = _diagEvents();
    final world = await _World.connected();
    for (final identity in [1, 1, 0]) {
      world.answers[_node] = () => Socket24(_World.node(identity: identity));
      world.socket.drop();
      await world.settle();
      await world.nextCheck();
    }
    expect(
      lines.where((l) => l.contains('another node identity')),
      hasLength(1),
    );
    final ups = events.where((e) => e.name == DiagEvt.connUp).toList();
    expect(ups.map((e) => e.attrs[DiagKey.identityChanged]), [
      false,
      true,
      false,
      true,
    ]);
    for (final up in ups) {
      expect(DiagCatalogue.events[DiagEvt.connUp], containsAll(up.attrs.keys));
    }
    expect(world.client.peerForTesting(_node)!.canSendCommands, isTrue);
  });

  group('the bookkeeping', () {
    /// A world in which another connection stands, so that a failed dial can
    /// count, and [_node] answers with [answer].
    Future<_World> beside(Socket24 Function() answer) async {
      final world = _World()
        ..answers[_other] = (() => Socket24(_World.node(identity: 1)))
        ..answers[_node] = answer;
      await world.build(seeds: [_other]);
      await useMemoryCryptoStore(world.client);
      await world.settle();
      await world.client.addPeer(_node);
      await world.settle();
      await world.pingLinks();
      return world;
    }

    Iterable<_Report> failures(_World world) =>
        world.repository.of(_node).where((r) => r.failure);

    test('stores nothing for an Alert with a genuine older policy, which '
        'runs into the deadline', () async {
      final world = _World()
        ..answers[_node] = () =>
            Socket24(_World.node())
              ..firstAnswer = _alert(vectorPolicy('baseline'));
      await world.build();
      world.client.stateUpdates.listen((update) {
        if (update is PolicyStoreRequest) {
          world.client.confirmPolicyPersisted(
            update.signedPolicy,
            stored: true,
          );
        }
      });
      await world.client.restoreCryptoState(
        StoredCryptoState(signedPolicy: vectorPolicy('switch')),
      );
      await world.settle();
      expect(world.socket.destroyed, isFalse);
      await world.time.advance(const Duration(seconds: 10));
      await world.settle();
      expect(world.socket.destroyed, isTrue);
      expect(world.repository.of(_node), isEmpty);
    });

    test('counts an Alert as a failure before the node is proven', () async {
      final lines = _infoLines();
      final world = await beside(
        () => Socket24(_World.node())..firstAnswer = _alert([1, 2, 3]),
      );
      int said() => lines.where((l) => l.contains('common link suite')).length;
      await world.nextCheck();
      await world.pingLinks();
      expect(said(), 1);
      await world.nextCheck();
      await world.pingLinks();
      expect(said(), 2);
      expect(world.client.dialFailingForTesting(_node), isTrue);
      expect(failures(world), isEmpty);
    });

    test('does not count a failed dial after a new policy', () async {
      final world = _World()
        ..answers[_other] = () => Socket24(_World.node(policy: 'switch'));
      await world.build(seeds: [_other]);
      await useMemoryCryptoStore(world.client);
      await world.settle();
      world.answers[_node] = () {
        final socket = Socket24(_World.node());
        scheduleMicrotask(socket.drop);
        return socket;
      };
      for (var i = 0; i < 3; i++) {
        await world.client.addPeer(_node);
        world.time.now = world.time.now.add(const Duration(seconds: 31));
        await world.settle();
      }
      expect(world.dials.where((d) => d.address == _node), isNotEmpty);
      expect(world.client.dialFailingForTesting(_node), isNot(true));
      expect(failures(world), isEmpty);
    });

    test('books the end of a standing connection as lost, whatever ended '
        'it', () async {
      final world = await _World.connected();
      // a frame of the handshake after it
      world.socket.reply(frameBytes(HandshakeType.alert, const [0]));
      await world.settle();
      expect(world.socket.destroyed, isTrue);
      expect(failures(world), hasLength(1));
    });

    test('frees the place of a judged policy', () async {
      var dials = 0;
      final world = _World();
      world.answers[_node] = () {
        // four policies that are none, then a real one
        final node = dials++ < 4
            ? Node24(
                _identities[0],
                epoch: 2,
                signedPolicy: Uint8List.fromList([1, 2, 3]),
              )
            : _World.node(policy: 'switch');
        return Socket24(node);
      };
      await world.build();
      final epochs = <int>[];
      world.client.stateUpdates.listen((update) {
        if (update is CryptoPolicyStatus) epochs.add(update.epoch);
      });
      await useMemoryCryptoStore(world.client);
      await world.settle();
      for (var i = 0; i < 4; i++) {
        await world.nextCheck();
      }
      expect(world.dials, hasLength(5));
      expect(epochs.last, 2);
    });
  });

  group('a connection', () {
    test('that is shut down leaves no timer, in the handshake and after '
        'it', () async {
      for (final deaf in [true, false]) {
        final world = _World()
          ..answers[_node] = () => Socket24(_World.node())..deaf = deaf;
        await world.build();
        await useMemoryCryptoStore(world.client);
        await world.settle();
        expect(world.time.pending, isNotEmpty);
        await world.client.disconnect();
        expect(world.time.pending, isEmpty, reason: 'deaf: $deaf');
      }
    });

    test('is not dialled when the policy is known only after the '
        'shutdown', () async {
      final world = _World()..answers[_node] = () => Socket24(_World.node());
      await world.build();
      final lines = <String>[];
      final sink = RpLog.sink;
      final level = RpLog.minLevel;
      RpLog.sink = (message, _) => lines.add(message);
      RpLog.minLevel = LogLevel.debug;
      addTearDown(() {
        RpLog.sink = sink;
        RpLog.minLevel = level;
      });
      final restored = useMemoryCryptoStore(world.client);
      await world.client.disconnect();
      await restored;
      await world.settle();
      expect(world.dials, isEmpty);
      // nothing is set up after the end
      expect(lines.where((l) => l.contains('connection check')), isEmpty);
    });

    test('reads nothing while it computes', () async {
      final world = _World()
        ..answers[_node] = () => Socket24(_World.node(policy: 'switch'));
      await world.build();
      // the store does not answer: the handshake waits
      await world.client.restoreCryptoState(const StoredCryptoState());
      await world.settle();
      expect(world.socket.paused, isTrue);
      await world.time.advance(const Duration(seconds: 3));
      await world.settle();
      expect(world.socket.paused, isFalse);
    });

    test('takes the last frame before its end', () async {
      final world = await _World.connected();
      final commands = <int>[];
      world.client.peerForTesting(_node)!.onCommandResponse = (command, _) =>
          commands.add(command);
      final socket = world.socket;
      await socket.send(Command24.outboundNotify.byte, [1]);
      socket.drop();
      await world.settle();
      expect(commands, [Command24.outboundNotify.byte]);
    });

    test('hands on what a node may answer, and sends no peer list', () async {
      final world = await _World.connected();
      final peer = world.client.peerForTesting(_node)!;
      final commands = <int>[];
      peer.onCommandResponse = (command, _) => commands.add(command);
      const answers = [
        Command24.outboundRegisterOhRes,
        Command24.outboundFetchRes,
        Command24.outboundAckFetchRes,
        Command24.outboundSubscribeRes,
        Command24.outboundNotify,
        Command24.flaschenpostPutRes,
        Command24.outboundRevokeOhRes,
      ];
      for (final command in [...answers, Command24.keyBundleAnswer]) {
        await world.socket.send(command.byte, [1]);
      }
      final written = world.socket.written.length;
      peer.sendPeerList(['10.0.0.9:1']);
      await world.settle();
      expect(commands, [for (final command in answers) command.byte]);
      expect(world.socket.written, hasLength(written));
    });

    test('that fails to write is given up', () async {
      final world = await _World.connected();
      final peer = world.client.peerForTesting(_node)!;
      world.socket.writeError.completeError(const SocketException('reset'));
      await world.settle();
      expect(peer.disconnectReason, startsWith('write_error'));
    });

    test('that floods and takes nothing is closed', () async {
      final world = await _World.connected();
      final socket = world.socket..stall = Completer();
      for (var i = 0; i < 4000; i++) {
        await socket.send(Command24.ping.byte);
      }
      await world.settle();
      expect(socket.paused, isTrue);
      for (var i = 0; i < 8; i++) {
        await world.time.advance(const Duration(seconds: 5));
      }
      expect(socket.destroyed, isTrue);
    });

    test('does not read the LINK suite of protocol 23', () async {
      final world = await _World.connected();
      final keys = await KeyPair.generate();
      final dial = world.client.peerForTesting(_node)!.dial24;
      final selfNodeId = NodeId.fromPublicKey(keys);
      overrideCryptoBuildForTesting(() => throw StateError('crypto was read'));
      addTearDown(resetCryptoForTesting);
      expect(
        () => ActivePeer(
          address: _node,
          selfNodeId: selfNodeId,
          selfKeys: keys,
          socketFactory: (_, _) => Completer<Socket>().future,
          onStatusChange: (_) {},
          onDisconnect: () {},
          dial24: dial,
        ),
        returnsNormally,
      );
    });
  });
}
