/// Reply blocks on protocol 24: what a block has to be to be taken, kept and
/// used, and how the own one is built, against the node of `helpers/node24.dart`.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart';
import 'package:hex/hex.dart';
import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/channel_message.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/ratchet.dart';
import 'package:redpanda_light_client/src/domain/crypto_state_update.dart';
import 'package:redpanda_light_client/src/domain/garlic_session_update.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:redpanda_light_client/src/domain/reverse_garlic_block.dart';
import 'package:redpanda_light_client/src/garlic/bundle_hop_selector.dart';
import 'package:redpanda_light_client/src/garlic/garlic_builder.dart';
import 'package:redpanda_light_client/src/garlic/hop_selector.dart';
import 'package:redpanda_light_client/src/garlic/rgb_builder.dart';
import 'package:redpanda_light_client/src/generated/client/reverse_garlic_block.pb.dart'
    as pb;
import 'package:redpanda_light_client/src/generated/outbound.pb.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import 'package:redpanda_light_client/src/network/v24/frame_type.dart';
import 'package:redpanda_light_client/src/peer_repository.dart';
import 'package:test/test.dart';

import '../crypto_core/support/policy_fixtures.dart';
import '../helpers/derived_registration.dart';
import '../helpers/fake_time.dart';
import '../helpers/memory_crypto_store.dart';
import '../helpers/node24.dart';
import '../helpers/socket24.dart';
import '../helpers/wait_for.dart';

const _node = '10.0.0.1:1';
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
  ohId: List.filled(20, 4),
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
  late final Socket24 socket;
  late final OHRegistration oh;

  static Future<_World> connect({
    int policy = 1,
    String? stored,
    int? storedPolicy,
  }) async {
    final world = _World();
    final start = world.time.now;
    world.socket = Socket24(
      Node24(_identity, epoch: policy, signedPolicy: _signed[policy]!),
    );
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
      peerRepository: InMemoryPeerRepository(),
      socketFactory: (host, port) async => '$host:$port' == _node
          ? world.socket
          : throw const SocketException('unreachable in this test'),
      now: world.time.clock,
      elapsed: () => world.time.now.difference(start),
      createTimer: world.time.create,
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
      channelId: _channel,
      serverEndpoint: _node,
    );
    await client.restoreOutboundHandle(world.oh);
    await pumpEventQueue(times: 50);
    return world;
  }

  void register(String? pendingRgbHex) => client.addChannelKeys(
    _channel,
    _key,
    isChannelCreator: false,
    counterpartOhId: List.filled(20, 4),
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
    return [for (final message in messages) message.content];
  }

  /// The pending block as last published for persistence.
  String? get persisted => updates.last.pendingRgbHex;

  /// Sends a message; the forward path of this small network may fail.
  Future<void> send() async {
    try {
      await client.sendMessage(_channel, 'answer');
    } catch (_) {}
    await pumpEventQueue(times: 50);
  }
}

Future<List<Uint8List>> _rootKeys() async {
  final ed = await _signer.provider
      .signer(ed25519Id)
      .deriveKeyPair(List.filled(32, 7), '');
  return [ed.publicKey.bytes, Uint8List(64)..fillRange(0, 64, 7)];
}

void main() {
  setUpAll(() async {
    _identity = await Node24Identity.load();
    _signer = await TestPolicies.create(verifyReal: true);
    _signed = {
      1: await _signer.signed(1),
      2: await _signer.signed(
        2,
        rules: {0x0111: 2, 0x0112: 1, 0x0201: 4, 0x0202: 2, 0x0301: 2},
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
          builder.build24(ohId: List.filled(20, 4), path: path, nowMs: _nowMs);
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
    test('a usable block is kept and not sent over', () async {
      final world = await _World.connect();
      await world.receive(_block());
      final published = world.updates.length;
      await world.send();
      expect(world.client.lastSendViaRgb, isFalse);
      expect(
        world.updates.skip(published).map((u) => u.pendingRgbHex),
        everyElement(_hex(_block())),
      );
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
