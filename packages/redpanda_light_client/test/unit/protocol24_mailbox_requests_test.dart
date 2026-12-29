/// The mailbox requests on protocol 24, verified by the node of
/// `helpers/node24.dart`, and the mailboxes of the other protocol.
library;

import 'dart:io';

import 'package:hex/hex.dart';
import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/crypto/oh_keypair.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';
import 'package:redpanda_light_client/src/network/v24/frame_type.dart';
import 'package:redpanda_light_client/src/peer_repository.dart';
import 'package:test/test.dart';

import '../helpers/derived_registration.dart';
import '../helpers/fake_time.dart';
import '../helpers/memory_crypto_store.dart';
import '../helpers/node24.dart';
import '../helpers/node24_mailbox.dart';
import '../helpers/policy_vectors.dart';
import '../helpers/socket24.dart';
import '../helpers/t234_mailboxes.dart';
import '../helpers/wait_for.dart';

const _node = '10.0.0.1:1';

/// A connected client; each new connection reaches the node [identity] then.
class _World {
  _World(this.identity);

  Node24Identity identity;
  late final FakeTime time;
  late Socket24 socket;
  late Node24Mailboxes mailboxes;
  late final RedPandaLightClient client;

  /// The mailboxes of the own set, as last told to the app.
  List<OHRegistration> ownSet = [];
  final List<String> removed = [];

  static Future<_World> connect(Node24Identity identity) async {
    final world = _World(identity);
    final time = world.time = FakeTime(
      DateTime.fromMillisecondsSinceEpoch(node24Now * 1000),
    );
    final start = time.now;
    final keys = await KeyPair.generate();
    final client = world.client = RedPandaLightClient(
      selfNodeId: NodeId.fromPublicKey(keys),
      selfKeys: keys,
      seeds: [_node],
      protocol24: true,
      testRootJson: testnetRootJson,
      peerRepository: InMemoryPeerRepository(),
      socketFactory: (host, port) async {
        if ('$host:$port' != _node) {
          throw const SocketException('unreachable in this test');
        }
        final node = Node24(
          world.identity,
          epoch: 1,
          signedPolicy: vectorPolicy('baseline'),
        );
        world.mailboxes = Node24Mailboxes(node);
        return world.socket = Socket24(node);
      },
      now: time.clock,
      elapsed: () => time.now.difference(start),
      createTimer: time.create,
    );
    addTearDown(client.disconnect);
    final sets = client.stateUpdates.listen((update) {
      if (update is OwnOhSetUpdate) world.ownSet = update.handles;
      if (update is OwnOhRemovedUpdate) {
        world.removed.add(HEX.encode(update.ohId));
      }
    });
    addTearDown(sets.cancel);
    await useMemoryCryptoStore(client);
    await world.connected();
    return world;
  }

  Future<void> connected() => waitFor(
    () => client.peerForTesting(_node)?.canSendCommands == true,
    description: 'connected',
  );

  /// Waits until the node has accepted [command] for [oh].
  Future<void> accepted(Command24 command, OHRegistration oh) => waitFor(
    () => mailboxes.accepted(command).contains(HEX.encode(oh.ohId)),
    description: '${command.name} accepted: ${mailboxes.requests}',
  );

  Future<OHRegistration> register() async {
    final oh = await client.registerOutboundHandle(channelId: 'chan');
    await accepted(Command24.outboundRegisterOhReq, oh);
    return oh;
  }

  /// Fetch, ack and subscribe of [oh] (the last one follows a renewal).
  Future<void> useAll(OHRegistration oh) async {
    await client.fetchMessages(oh);
    await accepted(Command24.outboundFetchReq, oh);
    oh.lastCursor = 7;
    await client.fetchMessages(oh);
    expect(await client.ackFetch(oh, 7), isTrue);
    await accepted(Command24.outboundAckFetchReq, oh);
    expect(await client.renewOutboundHandle(oh), isTrue);
    await accepted(Command24.outboundSubscribeReq, oh);
  }
}

void main() {
  late Node24Identity identity;
  setUpAll(() async => identity = await Node24Identity.load());

  test('the node accepts every request, for each node anew', () async {
    final world = await _World.connect(identity);
    final oh = await world.register();
    expect(oh.form, MailboxForm.v24);
    await world.useAll(oh);
    expect(world.mailboxes.requests.map((r) => r.status.name).toSet(), {'OK'});

    // The connection now reaches another node, which knows no mailbox.
    world.identity = await Node24Identity.load(1);
    final old = world.socket;
    old.drop();
    // The redial runs on the client's timers.
    for (var i = 0; i < 60 && identical(world.socket, old); i++) {
      await world.time.advance(const Duration(seconds: 2));
    }
    await world.connected();
    expect(await world.client.renewOutboundHandle(oh), isTrue);
    await world.accepted(Command24.outboundRegisterOhReq, oh);
    await world.useAll(oh);
  });

  test('a stored mailbox of protocol 23 is left alone and replaced', () async {
    final world = await _World.connect(identity);
    final old = await derivedRegistration(
      channelId: 'chan',
      serverEndpoint: _node,
      lifetime: const Duration(hours: 1),
    );
    final earlier = await mailbox(derived: false, endpoint: _node);
    expect(old.form, MailboxForm.v23);
    world.client.addChannelKeys(
      'chan',
      channelKey,
      counterpartOhSet: [await counterpart(derived: true)],
      isChannelCreator: true,
    );
    await world.client.restoreOutboundHandle(old);
    await world.client.restoreOutboundHandle(earlier);
    expect(world.client.registeredOutboundHandles, isEmpty);

    await world.client.checkAndRenewExpiringHandles();
    await world.client.ensureOhRedundancy('chan');
    final successor = world.client.registeredOutboundHandles.single;
    expect(successor.form, MailboxForm.v24);
    await world.client.fetchMessages(successor);
    await world.accepted(Command24.outboundFetchReq, successor);
    expect(world.mailboxes.requests.map((r) => r.ohId).toSet(), {
      HEX.encode(successor.ohId),
    });
    // The rows of the other protocol are not dropped with the new set.
    await waitFor(() => world.ownSet.length == 3);
    expect(world.removed, isEmpty);
  });

  test('an expired mailbox of protocol 23 is removed', () async {
    final world = await _World.connect(identity);
    final old = await derivedRegistration(
      channelId: 'chan',
      serverEndpoint: _node,
      lifetime: const Duration(days: -1),
    );
    await world.client.restoreOutboundHandle(old);
    await world.client.sweepOhRedundancy();
    await waitFor(() => world.removed.isNotEmpty);
    expect(world.removed, [HEX.encode(old.ohId)]);
  });

  test('a mailbox of protocol 24 is left alone on 23 and replaced, and the '
      'one of 23 is back', () async {
    ActivePeer.plaintextTransportForTesting = true;
    addTearDown(() => ActivePeer.plaintextTransportForTesting = false);
    final keypair = await OHKeypair.generate();
    final other = OHRegistration(
      ohId: OHRegistration.idFor(keypair.publicKeyBytes, protocol24: true),
      keypair: keypair,
      expiresAtMs: DateTime.now()
          .add(const Duration(days: 7))
          .millisecondsSinceEpoch,
      channelId: 'chan',
      serverEndpoint: _node,
    );
    final old = await mailbox(derived: true, endpoint: 'node0:5000');
    final net = await network();
    net.client.addChannelKeys(
      'chan',
      channelKey,
      counterpartOhSet: [await counterpart(derived: true)],
      isChannelCreator: true,
    );
    await net.client.restoreOutboundHandle(other);
    expect(net.client.registeredOutboundHandles, isEmpty);
    await net.client.ensureOhRedundancy('chan');
    final successor = net.client.registeredOutboundHandles.single;
    expect(successor.form, MailboxForm.v23);
    await net.client.fetchMessages(successor);
    final node = net.nodes.single;
    final asked = [
      ...node.registrations.map((r) => HEX.encode(r.ohId)),
      ...node.fetches.map((r) => HEX.encode(r.ohId)),
      ...node.subscribes.map((r) => HEX.encode(r.ohId)),
    ];
    expect(asked, isNot(contains(HEX.encode(other.ohId))));

    // Restored from the rows of a run of protocol 24: active again.
    final back = await network();
    await back.client.restoreOutboundHandle(other);
    await back.client.restoreOutboundHandle(old);
    expect(back.client.registeredOutboundHandles, [old]);
  });
}
