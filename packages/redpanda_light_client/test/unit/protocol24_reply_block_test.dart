/// Reply blocks on protocol 24: what a block has to be to be taken, kept and
/// used, and how the own one is built, against the node of `helpers/node24.dart`.
library;

import 'package:redpanda_light_client/src/domain/message_body.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart';
import 'package:hex/hex.dart';
import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/client/rendezvous_timing.dart';
import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/channel_message.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/group_crypto.dart';
import 'package:redpanda_light_client/src/crypto/ratchet.dart';
import 'package:redpanda_light_client/src/domain/crypto_state_update.dart';
import 'package:redpanda_light_client/src/domain/garlic_session_update.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:redpanda_light_client/src/domain/reverse_garlic_block.dart';
import 'package:redpanda_light_client/src/domain/send_exceptions.dart';
import 'package:redpanda_light_client/src/garlic/bundle_hop_selector.dart';
import 'package:redpanda_light_client/src/garlic/garlic_builder.dart';
import 'package:redpanda_light_client/src/garlic/hop_selector.dart';
import 'package:redpanda_light_client/src/garlic/onion_open_v24.dart';
import 'package:redpanda_light_client/src/garlic/onion_packet_v24.dart';
import 'package:redpanda_light_client/src/garlic/return_path24.dart';
import 'package:redpanda_light_client/src/garlic/rgb_builder.dart';
import 'package:redpanda_light_client/src/generated/client/reverse_garlic_block.pb.dart'
    as pb;
import 'package:redpanda_light_client/src/generated/commands.pb.dart';
import 'package:redpanda_light_client/src/generated/crypto.pb.dart';
import 'package:redpanda_light_client/src/generated/outbound.pb.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import 'package:redpanda_light_client/src/network/v24/frame_type.dart';
import 'package:redpanda_light_client/src/peer_repository.dart';
import 'package:redpanda_light_client/src/domain/oh_descriptor.dart';
import 'package:test/test.dart';

import '../crypto_core/support/policy_fixtures.dart';
import '../helpers/derived_registration.dart';
import '../helpers/fake_time.dart';
import '../helpers/memory_crypto_store.dart';
import '../helpers/node24.dart';
import '../helpers/socket24.dart';
import '../helpers/wait_for.dart';

const _node = '10.0.0.1:1';
late final OHDescriptor _partner;
const _channel = 'channel';
const _nowMs = node24Now * 1000;
const _day = Duration.millisecondsPerDay;
const _minute = Duration.millisecondsPerMinute;
final _key = List.filled(32, 1);

late Node24Identity _identity;
late TestPolicies _signer;

/// 1 is the baseline, 2 forbids the onion suite O-C1.
late Map<int, Uint8List> _signed;

ReverseGarlicBlock _block({
  int? suite = 0x0201,
  int expiryTs = _nowMs + _day,
  int hops = 2,
}) => ReverseGarlicBlock(
  version: suite == null ? 1 : 2,
  suite: suite == null ? null : SuiteId(suite),
  expiryTs: expiryTs,
  sessionTag: List.filled(16, 3),
  ohId: _partner.handleId,
  hops: [
    for (var i = 0; i < hops; i++)
      GarlicHop(
        nodeId: List.filled(20, 10 + i),
        encryptionPublicKey: List.filled(32, 9),
      ),
  ],
);

String _hex(ReverseGarlicBlock block) => HEX.encode(block.serialize());

/// What protocol 24 does not take, whatever the policy.
final Map<String, ReverseGarlicBlock> _unusable = {
  'a block without a suite': _block(suite: null, expiryTs: _nowMs + _minute),
  'an expired block': _block(expiryTs: _nowMs),
  'a block too far ahead': _block(expiryTs: _nowMs + _day + 11 * _minute),
  'a suite that is not shipped': _block(suite: 0x02ff),
  'a suite of another layer': _block(suite: 0x0111),
  'too many hops': _block(hops: 5),
};

/// A client on protocol 24 with one node and a mailbox there.
class _World {
  final FakeTime time = FakeTime(DateTime.fromMillisecondsSinceEpoch(_nowMs));
  final List<GarlicSessionUpdate> updates = [];
  late final RedPandaLightClient client;

  /// The connection of the latest dial.
  late Socket24 socket;
  late final OHRegistration oh;

  /// Every address the client has dialled, and what it has stored of nodes.
  final Set<String> dialled = {};
  final peers = InMemoryPeerRepository();

  static Future<_World> connect({
    int policy = 1,
    String? stored,
    int? storedPolicy,
    bool counterpart = true,
  }) async {
    final world = _World().._counterpart = counterpart;
    final start = world.time.now;
    var dials = 0;
    Socket24 dial() => Socket24(
      Node24(_identity, epoch: policy, signedPolicy: _signed[policy]!),
    );
    world.socket = dial();
    final keys = await KeyPair.generate();
    final client = world.client = RedPandaLightClient(
      selfNodeId: NodeId.fromPublicKey(keys),
      selfKeys: keys,
      seeds: [_node],
      protocol24: true,
      testRootJson: jsonEncode({
        'format': 'redpanda-policy-root',
        'version': 1,
        'rootProfile': testnetProfile,
        'minPolicyEpoch': 1,
        'publicKeys': [for (final key in await _rootKeys()) base64Encode(key)],
        'signedBaseline': base64Encode(_signed[1]!),
      }),
      peerRepository: world.peers,
      socketFactory: (host, port) async {
        world.dialled.add('$host:$port');
        if ('$host:$port' != _node) {
          throw const SocketException('unreachable in this test');
        }
        return dials++ == 0 ? world.socket : world.socket = dial();
      },
      now: world.time.clock,
      elapsed: () => world.time.now.difference(start),
      createTimer: world.time.create,
      rendezvousTiming: RendezvousTiming(
        prePublishHoldMax: const Duration(milliseconds: 100),
      ),
    );
    addTearDown(client.disconnect);
    client.stateUpdates.listen((update) {
      if (update is GarlicSessionUpdate) world.updates.add(update);
      if (update is PolicyStoreRequest) {
        client.confirmPolicyPersisted(update.signedPolicy, stored: true);
      }
    });
    // registered before there is a policy in effect, as at a start of the app
    if (stored != null) world.register(stored);
    if (storedPolicy == null) {
      await useMemoryCryptoStore(client);
    } else {
      await client.restoreCryptoState(
        StoredCryptoState(signedPolicy: _signed[storedPolicy]),
      );
    }
    await waitFor(() => client.peerForTesting(_node)?.canSendCommands == true);
    if (stored == null) world.register(null);
    world.oh = await derivedRegistration(
      protocol24: true,
      channelId: _channel,
      serverEndpoint: _node,
    );
    await client.restoreOutboundHandle(world.oh);
    await pumpEventQueue(times: 50);
    return world;
  }

  bool _counterpart = true;

  /// The packets the node has got.
  List<Uint8List> get packets => [
    for (final frame in socket.node.received)
      if (frame.type == Command24.flaschenpostV2.byte) frame.body,
  ];

  void register(String? pendingRgbHex) => client.addChannelKeys(
    _channel,
    _key,
    isChannelCreator: false,
    counterpartOhSet: _counterpart ? [_partner] : null,
    // without a known mailbox of the partner, the rendezvous is under test
    channelSecret: _counterpart ? null : List.filled(32, 2),
    sessionTags: {'05' * 16: _nowMs},
    pendingRgbHex: pendingRgbHex,
  );

  /// Delivers a message of the partner with [reply] through the mailbox and
  /// returns the contents the client hands on.
  Future<List<String>> receive(ReverseGarlicBlock reply) async {
    List<Uint8List> asked() => [
      for (final frame in socket.node.received)
        if (frame.type == Command24.outboundFetchReq.byte) frame.body,
    ];
    final before = asked().length;
    final done = client.fetchMessages(oh);
    await waitFor(() => asked().length > before);
    final partner = await RatchetSession.create(
      channelKey: _key,
      isChannelCreator: true,
    );
    final payload = await partner.encrypt(
      ChannelMessage(
        messageId: Uint8List(16),
        timestampMs: _nowMs,
        content: 'hello',
        replyPath: reply.serialize(),
      ),
      _channel,
    );
    await socket.send(
      Command24.outboundFetchRes.byte,
      (FetchResponse()
            ..status = Status.OK
            ..nextCursor = Int64(before + 1)
            ..items.add(MailItem()..payload = payload))
          .writeToBuffer(),
    );
    final messages = await done;
    await pumpEventQueue(times: 50);
    return [for (final message in messages) message.body.text];
  }

  /// The pending block as last published for persistence.
  String? get persisted => updates.last.pendingRgbHex;

  /// Sends a message; the forward path of this small network may fail.
  Future<void> send() async {
    try {
      await client.sendMessage(_channel, const MessageBody(text: 'answer'));
    } catch (_) {}
    await pumpEventQueue(times: 50);
  }
}

/// Registers a group of the own side and two members with their mailboxes at
/// an unknown host; returns its id.
Future<String> _group(_World world) async {
  final id = '0a' * 32;
  final sign = await crypto.signatures.signer.generateKeyPair();
  final dh = await crypto.e2e.dh.generateKeyPair();
  final members = [
    for (var i = 0; i < 3; i++)
      GroupMemberInfo(
        memberIdHex: i == 0 ? HEX.encode(sign.publicKey.bytes) : '0$i' * 32,
        displayName: 'member $i',
        ohId: List.filled(20, 40 + i),
        x25519PubHex: HEX.encode(dh.publicKey.bytes),
        role: i == 0 ? GroupMemberInfo.roleAdmin : GroupMemberInfo.roleMember,
      ),
  ];
  await world.client.restoreOutboundHandle(
    await derivedRegistration(
      protocol24: true,
      channelId: id,
      serverEndpoint: _node,
    ),
  );
  final session = GroupCryptoSession.empty(id);
  await session.installEpoch(1, crypto.random.bytes(32), [
    for (final member in members) member.memberIdHex,
  ]);
  world.client.registerGroup(
    GroupRegistration(
      groupId: id,
      label: 'group',
      isAdmin: true,
      myMemberIdHex: members.first.memberIdHex,
      mySignSeed: sign.privateKey.bytes,
      myX25519Priv: dh.privateKey.bytes,
      keyEpoch: 1,
      members: members,
      cryptoStateJson: session.toJson(),
    ),
  );
  await pumpEventQueue(times: 50);
  return id;
}

/// The two identities of the vectors with their onion keys: 0 is the node, 1
/// another one, learnt from its bundle.
class _Hops {
  _Hops(this.hops, this.keys);

  final List<GarlicHop> hops;
  final List<PrivateKey> keys;

  GarlicHop hop(int index) => hops[index];

  static Future<_Hops> learn(_World world) async {
    final file =
        jsonDecode(
              File(
                'test/crypto_core/vectors/redpandaj/key-bundle.json',
              ).readAsStringSync(),
            )
            as Map<String, dynamic>;
    await world.client.bundleVerifier!.verify(
      (await Node24Identity.load(1)).signedBundle,
    );
    final kem = [
      for (final bundle in file['bundles'] as List)
        (bundle as Map)['kemKeys'][0] as Map,
    ];
    return _Hops(
      [
        for (var i = 0; i < 2; i++)
          GarlicHop(
            nodeId: (await Node24Identity.load(
              i,
            )).fingerprint.bytes.sublist(0, GarlicHop.nodeIdLength),
            encryptionPublicKey: HEX.decode(kem[i]['publicKey'] as String),
          ),
      ],
      [
        for (var i = 0; i < 2; i++)
          PrivateKey(
            const AlgId(0x0181),
            Uint8List.fromList(HEX.decode(kem[i]['seed'] as String)),
          ),
      ],
    );
  }

  /// Opens [packet] at the identities [route] in turn.
  Future<Uint8List> open(Uint8List packet, List<int> route) async {
    final suite = _signer.registry.findOnion(const SuiteId(0x0201))!;
    var current = packet;
    for (var i = 0; ; i++) {
      expect(current.first, OnionPacketV24.version);
      expect(current.sublist(7, 27), hops[route[i]].nodeId);
      final plain = await openOnionLayerV24(
        current,
        keys[route[i]],
        _signer.registry.findOnion,
      );
      if (i == route.length - 1) return plain;
      expect(plain.first, GarlicBuilder.cmdForward);
      current = OnionPacketV24.buildPacket(
        suite,
        plain.sublist(1, 21),
        plain.sublist(21),
      );
    }
  }
}

Future<List<Uint8List>> _rootKeys() async {
  final ed = await _signer.provider
      .signer(ed25519Id)
      .deriveKeyPair(List.filled(32, 7), '');
  return [ed.publicKey.bytes, Uint8List(64)..fillRange(0, 64, 7)];
}

Future<void> main() async {
  // the blocks below name it, so it is there before they are declared
  _partner = await contact24(4);

  setUpAll(() async {
    _identity = await Node24Identity.load();
    _signer = await TestPolicies.create(verifyReal: true);
    _signed = {
      1: await _signer.signed(1),
      2: await _signer.signed(
        2,
        rules: {0x0111: 2, 0x0112: 1, 0x0201: 4, 0x0202: 2, 0x0301: 2},
      ),
      // 3 phases O-C1 out
      3: await _signer.signed(
        3,
        rules: {0x0111: 2, 0x0112: 1, 0x0201: 3, 0x0202: 2, 0x0301: 2},
      ),
    };
  });
  setUp(
    () => overrideCryptoForTesting(CryptoRoot.fromRegistry(_signer.registry)),
  );
  tearDown(resetCryptoForTesting);

  group('encoding', () {
    test('both versions round trip', () {
      for (final suite in [null, 0x0201, 0x0202]) {
        final decoded = ReverseGarlicBlock.deserialize(
          _block(suite: suite).serialize(),
        );
        expect(decoded.suite, suite == null ? null : SuiteId(suite));
        expect(decoded.version, suite == null ? 1 : 2);
      }
    });

    test('version and suite that do not go together are unreadable', () {
      for (final (version, suite) in [(1, 0x0201), (2, null), (3, 0x0201)]) {
        final bytes = pb.ReverseGarlicBlock.fromBuffer(_block().serialize())
          ..version = version;
        if (suite == null) bytes.clearSuiteId();
        expect(
          () => ReverseGarlicBlock.deserialize(bytes.writeToBuffer()),
          throwsFormatException,
          reason: 'version $version, suite $suite',
        );
      }
      final wide = pb.ReverseGarlicBlock.fromBuffer(_block().serialize())
        ..suiteId = 0x10201;
      expect(
        () => ReverseGarlicBlock.deserialize(wide.writeToBuffer()),
        throwsFormatException,
      );
    });

    test('a deployed app, which takes version 1 only, refuses a suite', () {
      expect(
        pb.ReverseGarlicBlock.fromBuffer(_block().serialize()).version,
        isNot(ReverseGarlicBlock.currentVersion),
      );
    });

    test('a block expires no later than a day after the first bundle', () {
      final path = (
        suite: _signer.registry.findOnion(const SuiteId(0x0202))!,
        hops: _block().hops,
        notAfter: node24Now - 60,
      );
      final builder = RgbBuilder(HopSelector(InMemoryPeerRepository()));
      ReverseGarlicBlock build(HopPath path) =>
          builder.build24(ohId: _partner.handleId, path: path, nowMs: _nowMs);
      expect(build(path).expiryTs, _nowMs - _minute + _day);
      expect(build(path).suite, const SuiteId(0x0202));
      final later = (
        suite: path.suite,
        hops: path.hops,
        notAfter: node24Now + 60,
      );
      expect(build(later).expiryTs, _nowMs + _day);
    });
  });

  group('on receipt', () {
    test('a block with a suite of the policy is kept', () async {
      final world = await _World.connect();
      // the edge of what another clock may be ahead
      final block = _block(expiryTs: _nowMs + _day + 10 * _minute);
      expect(await world.receive(block), ['hello']);
      expect(world.persisted, _hex(block));
    });

    for (final MapEntry(key: name, value: block) in _unusable.entries) {
      test('$name is dropped, its message delivered', () async {
        final world = await _World.connect();
        expect(await world.receive(block), ['hello']);
        expect(world.updates, isEmpty);
      });
    }

    test('a forbidden suite is dropped, its message delivered', () async {
      final world = await _World.connect(policy: 2);
      await world.client.acceptPolicy(_signed[2]!);
      expect(await world.receive(_block()), ['hello']);
      expect(world.updates, isEmpty);
    });
  });

  group('on restore', () {
    test('a usable block stays', () async {
      final world = await _World.connect(stored: _hex(_block()));
      expect(world.updates, isEmpty);
    });

    for (final MapEntry(key: name, value: block) in _unusable.entries) {
      test('$name is removed from persistence, the tags stay', () async {
        final world = await _World.connect(stored: _hex(block));
        expect(world.persisted, isNull);
        expect(world.updates.last.sessionTags.keys, ['05' * 16]);
      });
    }

    test(
      'a suite the policy forbids is removed once it is in effect',
      () async {
        final world = await _World.connect(
          policy: 2,
          storedPolicy: 2,
          stored: _hex(_block()),
        );
        expect(world.persisted, isNull);
      },
    );
  });

  group('before use', () {
    test('a usable block is sent over, once', () async {
      final world = await _World.connect();
      await world.receive(_block());
      await world.send();
      expect(world.client.lastSendViaRgb, isTrue);
      expect(world.persisted, isNull);
    });

    test('a SUNSET block gives way to the forward path', () async {
      final world = await _World.connect(policy: 3);
      await world.client.acceptPolicy(_signed[3]!);
      await world.receive(_block());
      expect(world.persisted, _hex(_block()));
      await world.send();
      expect(world.client.lastSendViaRgb, isFalse);
      expect(world.persisted, isNull);
    });

    test('a SUNSET block is used without a forward path', () async {
      final world = await _World.connect(policy: 3, counterpart: false);
      await world.client.acceptPolicy(_signed[3]!);
      await world.receive(_block());
      await world.send();
      expect(world.client.lastSendViaRgb, isTrue);
    });

    test('a block that has expired meanwhile is dropped', () async {
      final world = await _World.connect();
      await world.receive(_block(expiryTs: _nowMs + _minute));
      await world.time.advance(const Duration(minutes: 1));
      await waitFor(
        () => world.client.peerForTesting(_node)?.canSendCommands == true,
      );
      await world.send();
      expect(world.persisted, isNull);
    });

    test('a suite forbidden meanwhile is dropped', () async {
      final world = await _World.connect();
      await world.receive(_block());
      await world.client.acceptPolicy(_signed[2]!);
      await waitFor(
        () => world.client.peerForTesting(_node)?.canSendCommands == true,
      );
      await world.send();
      expect(world.persisted, isNull);
    });
  });

  group('sending', () {
    test('a message asks the mailbox for an R-ACK', () async {
      final world = await _World.connect();
      final hops = await _Hops.learn(world);
      final before = world.packets.length;
      await world.send();
      final packet = world.packets.skip(before).single;
      // the node itself is the submit node, so the other one is the relay
      final inner = await hops.open(packet, [1]);
      expect(inner.first, GarlicBuilder.cmdDeliverAcked);
      expect(inner.sublist(1, 21), _partner.handleId);
      expect(world.client.lastSendAckRequested, isTrue);
    });

    test('a reply goes over the block, with a return path', () async {
      final world = await _World.connect();
      final hops = await _Hops.learn(world);
      await world.receive(
        ReverseGarlicBlock(
          version: ReverseGarlicBlock.suiteVersion,
          suite: const SuiteId(0x0201),
          expiryTs: _nowMs + _day,
          sessionTag: List.filled(16, 3),
          ohId: _partner.handleId,
          hops: [hops.hop(1), hops.hop(0)],
        ),
      );
      final before = world.packets.length;
      await world.send();
      final inner = await hops.open(world.packets.skip(before).single, [1, 0]);
      expect(inner.first, GarlicBuilder.cmdDeliverAcked);
      expect(inner.sublist(22, 38), List.filled(16, 3));
      final back = inner.sublist(38);
      expect(back.first, ReturnPath24.version);
      expect(SuiteId.readFrom(back, 1), const SuiteId(0x0201));
    });

    test('every packet, state sends included, names a suite', () async {
      final world = await _World.connect();
      await _Hops.learn(world);
      Future<void> sends(Future<void> Function() send) async {
        final before = world.packets.length;
        await send();
        await waitFor(() => world.packets.length > before);
      }

      await sends(() => world.client.sendGroupHandshake(_channel, [1, 2, 3]));
      await sends(world.send);
      // a received message is answered with a channel ack
      await sends(() => world.receive(_block()));
      // and this message goes over its block
      await sends(world.send);
      expect(world.client.lastSendViaRgb, isTrue);
      final group = await _group(world);
      await sends(
        () =>
            world.client.sendMessage(group, const MessageBody(text: 'to all')),
      );
      for (final packet in world.packets) {
        expect(packet.first, OnionPacketV24.version);
      }
    });

    for (final (name, block) in [
      ('a message', false),
      ('a reply over a block', true),
    ]) {
      test('$name whose connection retires leaves no ack tag', () async {
        final world = await _World.connect();
        await _Hops.learn(world);
        if (block) await world.receive(_block());
        final peer = world.client.peerForTesting(_node)!;
        final before = world.packets.length;
        final tags = world.client.outstandingAcksForTesting;
        world.client.beforeSubmitForTesting = () => peer.retiring = true;
        await expectLater(
          world.client.sendMessage(_channel, const MessageBody(text: 'lost')),
          throwsA(anything),
        );
        expect(world.client.outstandingAcksForTesting, tags);
        await pumpEventQueue(times: 50);
        expect(world.packets.length, before);
      });
    }

    test('a failing group copy leaves only the tag of the other', () async {
      final world = await _World.connect();
      await _Hops.learn(world);
      final group = await _group(world);
      var copies = 0;
      world.client.beforeSubmitForTesting = () {
        if (++copies == 2) throw StateError('lost');
      };
      await expectLater(
        world.client.sendMessage(group, const MessageBody(text: 'to all')),
        throwsA(isA<GroupSendException>()),
      );
      expect(world.client.outstandingAcksForTesting, 1);
    });

    /// Fills the write queue of the connection, which then takes no more.
    void fill(_World world) {
      final peer = world.client.peerForTesting(_node)!;
      final packet = Uint8List(30000);
      while (peer.sendCommand(Command24.flaschenpostV2.byte, packet)) {}
    }

    Future<void> reconnected(_World world, Socket24 first) async {
      for (var i = 0; i < 60 && identical(world.socket, first); i++) {
        await world.time.advance(const Duration(seconds: 3));
        await pumpEventQueue(times: 50);
      }
      await waitFor(
        () => world.client.peerForTesting(_node)?.canSendCommands == true,
      );
    }

    test('a message at a full queue fails and goes out once later', () async {
      final world = await _World.connect();
      await _Hops.learn(world);
      final tags = world.client.outstandingAcksForTesting;
      final first = world.socket;
      world.client.beforeSubmitForTesting = () => fill(world);
      await expectLater(
        world.client.sendMessage(_channel, const MessageBody(text: 'late')),
        throwsA(isA<DepositException>()),
      );
      expect(world.client.outstandingAcksForTesting, tags);
      world.client.beforeSubmitForTesting = null;
      await reconnected(world, first);
      final before = world.packets.length;
      await world.client.sendMessage(_channel, const MessageBody(text: 'late'));
      await waitFor(() => world.packets.length > before);
      await pumpEventQueue(times: 50);
      expect(world.packets.length, before + 1);
      expect(world.client.outstandingAcksForTesting, tags + 1);
    });

    test('a group message at a full queue leaves no tag', () async {
      final world = await _World.connect();
      await _Hops.learn(world);
      final group = await _group(world);
      world.client.beforeSubmitForTesting = () => fill(world);
      await expectLater(
        world.client.sendMessage(group, const MessageBody(text: 'to all')),
        throwsA(isA<GroupSendException>()),
      );
      expect(world.client.outstandingAcksForTesting, 0);
    });

    test('a lookup at a full queue leaves no tag', () async {
      final world = await _World.connect(counterpart: false);
      var tried = 0;
      world.client.beforeSubmitForTesting = () {
        tried++;
        fill(world);
      };
      await _Hops.learn(world);
      await world.send();
      await waitFor(() => tried > 0);
      await pumpEventQueue(times: 50);
      expect(world.client.outstandingLookupsForTesting, 0);
    });

    test('rendezvous starts once a relay is known from its bundle', () async {
      final world = await _World.connect(counterpart: false);
      await pumpEventQueue(times: 50);
      expect(world.packets, isEmpty);
      final hops = await _Hops.learn(world);
      Future<Set<int>> commands() async => {
        for (final packet in world.packets)
          (await hops.open(packet, [1])).first,
      };
      var seen = <int>{};
      var answered = 0;
      for (var i = 0; i < 200 && seen.length < 2; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        // the mailbox is empty; the poll cycle goes on to the rendezvous
        final asked = world.socket.node.received
            .where((frame) => frame.type == Command24.outboundFetchReq.byte)
            .length;
        for (; answered < asked; answered++) {
          await world.socket.send(
            Command24.outboundFetchRes.byte,
            (FetchResponse()..status = Status.OK).writeToBuffer(),
          );
        }
        seen = await commands();
      }
      expect(seen, {
        GarlicBuilder.cmdRecordLookup,
        GarlicBuilder.cmdRecordStore,
      });
    });

    test('a lookup that is not sent leaves no tag', () async {
      final world = await _World.connect(counterpart: false);
      var tried = 0;
      world.client.beforeSubmitForTesting = () {
        tried++;
        throw StateError('lost');
      };
      await _Hops.learn(world);
      // no mailbox of the partner is known: the send looks it up
      await world.send();
      await waitFor(() => tried > 0);
      await pumpEventQueue(times: 50);
      expect(world.client.outstandingLookupsForTesting, 0);
    });

    test('a packet for a renewed connection takes its successor', () async {
      final world = await _World.connect();
      final old = world.client.peerForTesting(_node)!;
      final first = world.socket;
      first.drop();
      for (var i = 0; i < 60 && identical(world.socket, first); i++) {
        await world.time.advance(const Duration(seconds: 3));
        await pumpEventQueue(times: 50);
      }
      await waitFor(
        () => world.client.peerForTesting(_node)?.canSendCommands == true,
      );
      final packet = Uint8List.fromList([3, 2, 1]);
      world.client.submitForTesting(old, packet);
      await waitFor(() => world.packets.isNotEmpty);
      expect(world.packets.last, packet);
    });

    test('a packet for a connection without a successor is refused', () async {
      final world = await _World.connect();
      final peer = world.client.peerForTesting(_node)!..retiring = true;
      expect(
        () => world.client.submitForTesting(peer, Uint8List(1)),
        throwsStateError,
      );
    });
  });

  group('a node a peer list names without an address', () {
    test('relays once its bundle is fetched, and is never dialled', () async {
      final world = await _World.connect();
      final hidden = await Node24Identity.load(1);
      List<Uint8List> requests() => [
        for (final frame in world.socket.node.received)
          if (frame.type == Command24.keyBundleRequest.byte) frame.body,
      ];
      expect(world.client.buildOwnRgbForTesting(_channel), isNull);

      await world.socket.send(
        Command24.sendPeerList.byte,
        (SendPeerList()
              ..peers.add(
                PeerInfoProto()
                  ..fingerprint = hidden.fingerprint.bytes
                  ..bundleSeq = Int64(hidden.seq),
              ))
            .writeToBuffer(),
      );
      await pumpEventQueue();
      await world.time.advance(const Duration(seconds: 2));
      await waitFor(() => requests().isNotEmpty);
      await world.socket.send(
        Command24.keyBundleAnswer.byte,
        KeyBundleAnswer(
          fingerprint: hidden.fingerprint.bytes,
          signedKeyBundle: hidden.signedBundle,
        ).writeToBuffer(),
      );
      await waitFor(
        () => world.client.hopBundles.containsKey(hidden.fingerprint),
      );

      final hiddenId = BundleHopSelector.nodeIdOf(hidden.fingerprint);
      final hostId = BundleHopSelector.nodeIdOf(_identity.fingerprint);
      // the own block passes it and ends at the host of the mailbox
      final block = world.client.buildOwnRgbForTesting(_channel)!;
      expect(block.hops.map((hop) => HEX.encode(hop.nodeId)), [
        hiddenId,
        hostId,
      ]);
      // a message to the partner goes through it, in a packet it can open
      await world.send();
      final hops = await _Hops.learn(world);
      final inner = await hops.open(world.packets.single, [1]);
      expect(inner.first, GarlicBuilder.cmdDeliverAcked);

      // runs a connection check, which dials what is stored
      world.client.onResume();
      await pumpEventQueue(times: 50);
      expect(world.dialled, {_node});
      expect(world.peers.knownAddresses.toSet(), {_node});
    });
  });

  group('the own block', () {
    Future<void> learnRelay(_World world) async {
      final other = await Node24Identity.load(1);
      await world.client.bundleVerifier!.verify(other.signedBundle);
    }

    test('takes every hop from its bundle; without a relay none', () async {
      final world = await _World.connect();
      // the only bundle known is that of the mailbox host
      expect(world.client.buildOwnRgbForTesting(_channel), isNull);
      await learnRelay(world);
      final block = world.client.buildOwnRgbForTesting(_channel)!;
      expect(block.version, 2);
      expect(block.suite, const SuiteId(0x0201));
      expect(block.expiryTs, _nowMs + _day);
      expect(block.hops.map((hop) => HEX.encode(hop.nodeId)), [
        BundleHopSelector.nodeIdOf((await Node24Identity.load(1)).fingerprint),
        BundleHopSelector.nodeIdOf(_identity.fingerprint),
      ]);
      await world.send();
      expect(world.client.lastOwnRgbShape, OwnReplyPathShape.hostClosed);
    });

    test('stays open at a host without a usable bundle', () async {
      final world = await _World.connect();
      final hops = world.client.bundleHopsForTesting!;
      final host = hops.hopFor(
        BundleHopSelector.nodeIdOf(_identity.fingerprint),
      )!;
      hops.unusableKeys.add(HEX.encode(host.hops.single.encryptionPublicKey));
      // no relay, no block
      expect(world.client.buildOwnRgbForTesting(_channel), isNull);
      await learnRelay(world);
      final block = world.client.buildOwnRgbForTesting(_channel)!;
      expect(block.hops.map((hop) => HEX.encode(hop.nodeId)), [
        BundleHopSelector.nodeIdOf((await Node24Identity.load(1)).fingerprint),
      ]);
      await world.send();
      expect(world.client.lastOwnRgbShape, OwnReplyPathShape.open);
    });

    test('is under a suite the policy still allows', () async {
      final world = await _World.connect();
      await learnRelay(world);
      await world.client.acceptPolicy(_signed[2]!);
      await waitFor(
        () => world.client.peerForTesting(_node)?.canSendCommands == true,
      );
      expect(
        world.client.buildOwnRgbForTesting(_channel)!.suite,
        const SuiteId(0x0202),
      );
    });
  });
}
