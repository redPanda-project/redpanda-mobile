/// The commands of a protocol-24 client against the small node of
/// `helpers/node24.dart`: how mailbox answers reach the client, when it asks
/// for more, what it takes from a peer list and what it does not send.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart';
import 'package:hex/hex.dart';
import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:redpanda_light_client/src/domain/oh_fetch_status.dart';
import 'package:redpanda_light_client/src/generated/crypto.pb.dart';
import 'package:redpanda_light_client/src/garlic/garlic_builder.dart';
import 'package:redpanda_light_client/src/generated/commands.pb.dart';
import 'package:redpanda_light_client/src/generated/outbound.pb.dart';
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
import '../helpers/policy_vectors.dart';
import '../helpers/scripted_socket.dart';
import '../helpers/socket24.dart';
import '../helpers/wait_for.dart';

const _node = '10.0.0.1:1';

/// A connected client, its one node and a restored mailbox there.
class _World {
  _World._(this.client, this.time, this.repository, this.socket, this.oh);

  final RedPandaLightClient client;
  final FakeTime time;
  final PeerRepository repository;
  final Socket24 socket;
  final OHRegistration oh;

  ActivePeer get peer => client.peerForTesting(_node)!;

  static Future<_World> connect(
    Node24Identity identity, {
    PeerRepository? stored,
    bool channelKey = true,
  }) async {
    final time = FakeTime(
      DateTime.fromMillisecondsSinceEpoch(node24Now * 1000),
    );
    final repository = stored ?? InMemoryPeerRepository();
    final start = time.now;
    final socket = Socket24(
      Node24(identity, epoch: 1, signedPolicy: vectorPolicy('baseline')),
    );
    final keys = await KeyPair.generate();
    final client = RedPandaLightClient(
      selfNodeId: NodeId.fromPublicKey(keys),
      selfKeys: keys,
      seeds: [_node],
      protocol24: true,
      testRootJson: testnetRootJson,
      peerRepository: repository,
      socketFactory: (host, port) async => '$host:$port' == _node
          ? socket
          : throw const SocketException('unreachable in this test'),
      now: time.clock,
      elapsed: () => time.now.difference(start),
      createTimer: time.create,
    );
    addTearDown(client.disconnect);
    await useMemoryCryptoStore(client);
    await waitFor(() => client.peerForTesting(_node)?.canSendCommands == true);
    if (channelKey) {
      client.addChannelKeys(
        'channel',
        List.filled(32, 1),
        isChannelCreator: false,
      );
    }
    final oh = await derivedRegistration(
      protocol24: true,
      channelId: 'channel',
      serverEndpoint: _node,
    );
    await client.restoreOutboundHandle(oh);
    return _World._(client, time, repository, socket, oh);
  }

  /// The bodies of the frames of [command] the node has got.
  List<Uint8List> got(Command24 command) => [
    for (final frame in socket.node.received)
      if (frame.type == command.byte) frame.body,
  ];

  Future<void> answer(Command24 command, List<int> body) =>
      socket.send(command.byte, body);

  /// One fetch of the mailbox, which the node answers with [body].
  Future<void> fetch(List<int> body) async {
    final asked = got(Command24.outboundFetchReq).length;
    final done = client.fetchMessages(oh);
    await waitFor(() => got(Command24.outboundFetchReq).length > asked);
    await answer(Command24.outboundFetchRes, body);
    expect(await done, isEmpty);
  }
}

Uint8List _items(int count, {required int next}) =>
    (FetchResponse()
          ..status = Status.OK
          ..nextCursor = Int64(next)
          ..items.addAll([
            for (var i = 0; i < count; i++) MailItem()..payload = [1, 2, 3],
          ]))
        .writeToBuffer();

/// Bytes no answer message can be read from: a length far beyond the end.
const _unreadable = [0x22, 0xff, 0xff, 0xff, 0xff, 0x0f, 1];

PeerInfoProto _entry(String ip, int port, [List<int>? fingerprint]) {
  final entry = PeerInfoProto()
    ..ip = ip
    ..port = port;
  if (fingerprint != null) entry.fingerprint = fingerprint;
  return entry;
}

void main() {
  late Node24Identity identity;
  setUpAll(() async => identity = await Node24Identity.load());

  group('key bundles of hops', () {
    test('an identity of a peer list is asked for and taken', () async {
      final other = await Node24Identity.load(1);
      final world = await _World.connect(identity, channelKey: false);
      expect(world.client.hopBundles.keys, [identity.fingerprint]);
      final entry = _entry('10.0.0.2', 2, other.fingerprint.bytes)
        ..bundleSeq = Int64(other.seq);
      await world.answer(
        Command24.sendPeerList,
        (SendPeerList()..peers.add(entry)).writeToBuffer(),
      );
      await waitFor(() => world.repository.getPeer('10.0.0.2:2') != null);
      await world.time.advance(const Duration(seconds: 2));
      await waitFor(() => world.got(Command24.keyBundleRequest).isNotEmpty);
      await world.answer(
        Command24.keyBundleAnswer,
        KeyBundleAnswer(
          fingerprint: other.fingerprint.bytes,
          signedKeyBundle: other.signedBundle,
        ).writeToBuffer(),
      );
      await waitFor(() => world.client.hopBundles.length == 2);
      expect(world.client.hopBundles.keys, contains(other.fingerprint));
      final path = world.client.bundleHopsForTesting!.selectPath()!;
      expect(path.hops, hasLength(2));
    });

    test('the old key fields of a list are ignored', () async {
      final stored = InMemoryPeerRepository()
        ..updatePeer(
          '10.0.0.2:2',
          nodeId: 'aa' * 20,
          encryptionPublicKey: 'bb' * 32,
        );
      final world = await _World.connect(
        identity,
        stored: stored,
        channelKey: false,
      );
      final entry = _entry('10.0.0.2', 2)
        ..nodeId = (NodeIdProto()..publicKeyBytes = List.filled(64, 7))
        ..encryptionPublicKey = List.filled(32, 7);
      // the second address tells that the list has been read
      await world.answer(
        Command24.sendPeerList,
        (SendPeerList()..peers.addAll([entry, _entry('10.0.0.3', 3)]))
            .writeToBuffer(),
      );
      await waitFor(() => stored.getPeer('10.0.0.3:3') != null);
      final kept = stored.getPeer('10.0.0.2:2')!;
      expect(kept.nodeId, 'aa' * 20);
      expect(kept.encryptionPublicKey, 'bb' * 32);
      await world.time.advance(const Duration(seconds: 3));
      expect(world.got(Command24.keyBundleRequest), isEmpty);
      expect(world.client.hopBundles.keys, [identity.fingerprint]);
    });

    test('a closed connection leaves no connection and no timer', () async {
      final world = await _World.connect(identity, channelKey: false);
      final hopBundles = world.client.hopBundlesForTesting!;
      expect(hopBundles.activity, (connections: 1, timer: true));
      world.socket.drop();
      await waitFor(
        () => hopBundles.activity == (connections: 0, timer: false),
      );
    });

    test('a protocol-23 peer list leads to no request', () async {
      ActivePeer.plaintextTransportForTesting = true;
      addTearDown(() => ActivePeer.plaintextTransportForTesting = false);
      final time = FakeTime(DateTime.now());
      final repository = InMemoryPeerRepository();
      final socket = ScriptedSocket();
      final commands = <int>[];
      socket.onCommandFrame = (command, _) => commands.add(command);
      final keys = await KeyPair.generate();
      final client = RedPandaLightClient(
        selfNodeId: NodeId.fromPublicKey(keys),
        selfKeys: keys,
        seeds: [_node],
        peerRepository: repository,
        socketFactory: (host, port) async => socket,
        createTimer: time.create,
      );
      addTearDown(client.disconnect);
      await useMemoryCryptoStore(client);
      await waitFor(
        () => client.peerForTesting(_node)?.canSendCommands == true,
      );
      socket.replyCommand(
        8,
        (SendPeerList()
              ..peers.add(
                _entry('10.0.0.2', 2, identity.fingerprint.bytes)
                  ..bundleSeq = Int64(1),
              ))
            .writeToBuffer(),
      );
      await waitFor(() => repository.getPeer('10.0.0.2:2') != null);
      await pumpEventQueue();
      expect(commands, isNot(contains(Command24.keyBundleRequest.byte)));
      expect(client.hopBundlesForTesting, isNull);
      expect(time.pending, isEmpty);
    });

    test('with the switch off there is none and no timer', () async {
      final time = FakeTime(DateTime.now());
      final keys = await KeyPair.generate();
      final client = RedPandaLightClient(
        selfNodeId: NodeId.fromPublicKey(keys),
        selfKeys: keys,
        seeds: const [],
        createTimer: time.create,
      );
      addTearDown(client.disconnect);
      await useMemoryCryptoStore(client);
      expect(client.hopBundles, isEmpty);
      expect(time.pending, isEmpty);
    });
  });

  group('mailbox commands', () {
    test('a registration is answered to the caller', () async {
      final world = await _World.connect(identity);
      final registering = world.client.registerOutboundHandle();
      await waitFor(
        () => world.got(Command24.outboundRegisterOhReq).isNotEmpty,
      );
      // Shorter than asked for; a longer one would be cut.
      final granted = DateTime.now().millisecondsSinceEpoch + 3600000;
      await world.answer(
        Command24.outboundRegisterOhRes,
        (RegisterOhResponse()
              ..status = Status.OK
              ..expiresAtMs = Int64(granted))
            .writeToBuffer(),
      );
      final oh = await registering;
      final request = RegisterOhRequest.fromBuffer(
        world.got(Command24.outboundRegisterOhReq).single,
      );
      expect(request.ohId, oh.ohId);
      expect(oh.expiresAtMs, granted);
    });

    test('every answer of the node reaches the client', () async {
      final world = await _World.connect(identity);
      final seen = <int>[];
      world.peer.onCommandResponse = (command, _) => seen.add(command);
      final answers = [151, 153, 155, 157, 158, 160, 161];
      for (final command in answers) {
        await world.socket.send(command);
      }
      await waitFor(() => seen.length == answers.length);
      expect(seen, answers);
    });

    test('a Notify queues a fetch of its mailbox', () async {
      final world = await _World.connect(identity);
      await world.answer(
        Command24.outboundNotify,
        (Notify()..ohId = world.oh.ohId).writeToBuffer(),
      );
      await waitFor(() => world.client.queuedFollowUpsForTesting.isNotEmpty);
    });

    test('an answer nobody asked for is dropped, and one too many', () async {
      final world = await _World.connect(identity);
      await world.answer(Command24.outboundFetchRes, _items(1, next: 9));
      await world.answer(Command24.outboundAckFetchRes, _unreadable);
      await world.answer(Command24.outboundRevokeOhRes, _unreadable);
      await world.answer(Command24.flaschenpostPutRes, _unreadable);
      await world.fetch(_items(0, next: 0));
      expect(world.oh.lastCursor, 0);
      await world.answer(Command24.outboundFetchRes, _items(1, next: 9));
      await world.fetch(_items(0, next: 2));
      expect(world.oh.lastCursor, 2);
      expect(world.peer.canSendCommands, isTrue);
    });

    test('an unreadable answer ends the call, not the connection', () async {
      final world = await _World.connect(identity);
      final status = world.client.stateUpdates
          .where((u) => u is OhFetchStatus)
          .cast<OhFetchStatus>()
          .first;
      await world.fetch(_unreadable);
      expect(world.oh.lastCursor, 0);
      expect((await status).success, isFalse);
      expect((await status).detail, 'unreadable answer');

      final renewing = world.client.renewOutboundHandle(world.oh);
      await waitFor(
        () => world.got(Command24.outboundRegisterOhReq).isNotEmpty,
      );
      await world.answer(Command24.outboundRegisterOhRes, _unreadable);
      expect(await renewing, isFalse);

      final acking = world.client.ackFetch(world.oh, 3);
      await waitFor(() => world.got(Command24.outboundAckFetchReq).isNotEmpty);
      await world.answer(Command24.outboundAckFetchRes, _unreadable);
      expect(await acking, isFalse);
      expect(world.peer.canSendCommands, isTrue);
    });
  });

  group('a FETCH_RES', () {
    test('with items is followed up while the cursor rises', () async {
      final world = await _World.connect(identity);
      await world.fetch(_items(1, next: 4));
      expect(world.client.queuedFollowUpsForTesting, hasLength(1));

      // the follow-up asks from there
      await waitFor(() => world.got(Command24.outboundFetchReq).length == 2);
      final followUp = FetchRequest.fromBuffer(
        world.got(Command24.outboundFetchReq).last,
      );
      expect(followUp.cursor, Int64(4));
      await world.answer(Command24.outboundFetchRes, _items(0, next: 4));
      await world.fetch(_items(0, next: 4));
      expect(world.client.queuedFollowUpsForTesting, isEmpty);
    });

    test('with more items than asked for is dropped', () async {
      final world = await _World.connect(identity);
      await world.fetch(
        _items(RedPandaLightClient.fetchBatchLimit + 1, next: 9),
      );
      expect(world.oh.lastCursor, 0);
      await world.fetch(_items(RedPandaLightClient.fetchBatchLimit, next: 9));
      expect(world.oh.lastCursor, 9);
    });

    test('of a mailbox without a channel key is not followed up', () async {
      final world = await _World.connect(identity, channelKey: false);
      await world.fetch(_items(1, next: 4));
      expect(world.client.queuedFollowUpsForTesting, isEmpty);
    });

    test('is followed up only so often in a row', () async {
      final world = await _World.connect(identity);
      var cursor = 0;
      int asked() => world.got(Command24.outboundFetchReq).length;
      Future<void> more() =>
          world.answer(Command24.outboundFetchRes, _items(1, next: ++cursor));
      final done = world.client.fetchMessages(world.oh);
      for (var i = 1; i <= RedPandaLightClient.maxFetchFollowUps + 1; i++) {
        await waitFor(() => asked() == i);
        await more();
        await waitFor(() => world.oh.lastCursor == cursor);
      }
      await done;
      expect(world.client.queuedFollowUpsForTesting, isEmpty);

      // the next fetch is answered without a follow-up, until one is empty
      var fetching = world.client.fetchMessages(world.oh);
      await waitFor(() => asked() == cursor + 1);
      await more();
      await fetching;
      expect(world.client.queuedFollowUpsForTesting, isEmpty);
      await world.fetch(_items(0, next: cursor));
      fetching = world.client.fetchMessages(world.oh);
      await waitFor(() => asked() == cursor + 2);
      await more();
      await fetching;
      expect(world.client.queuedFollowUpsForTesting, hasLength(1));
      // The follow-ups are half a second apart.
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('that is empty ends the asking', () async {
      final world = await _World.connect(identity);
      await world.fetch(_items(0, next: 5));
      expect(world.client.queuedFollowUpsForTesting, isEmpty);
    });

    test('whose cursor does not rise ends the asking', () async {
      final world = await _World.connect(identity);
      world.oh.lastCursor = 7;
      await world.fetch(_items(2, next: 7));
      expect(world.client.queuedFollowUpsForTesting, isEmpty);
      await world.fetch(_items(2, next: 3));
      expect(world.client.queuedFollowUpsForTesting, isEmpty);
    });
  });

  group('a peer list', () {
    Future<_World> given(List<int> body) async {
      final world = await _World.connect(identity);
      await world.answer(Command24.sendPeerList, body);
      // whatever comes after it shows that the list has been taken
      await world.fetch(_items(0, next: 0));
      return world;
    }

    Set<String> learnt(_World world) =>
        {...world.repository.knownAddresses}..remove(_node);

    test('gives addresses, nothing else', () async {
      final fingerprint = List<int>.generate(32, (i) => i);
      final world = await given(
        (SendPeerList()
              ..peers.addAll([
                _entry('10.1.0.1', 5000, fingerprint)
                  ..nodeId = (NodeIdProto()
                    ..publicKeyBytes = List.filled(64, 1))
                  ..encryptionPublicKey = List.filled(32, 2),
                _entry('10.1.0.2', 5001),
                _entry('10.1.0.3', 1),
                _entry('10.1.0.4', 65535),
              ]))
            .writeToBuffer(),
      );
      final first = world.repository.getPeer('10.1.0.1:5000')!;
      expect(first.nodeId, isNull);
      expect(first.encryptionPublicKey, isNull);
      expect(learnt(world), hasLength(4));
    });

    test('gives only IPv4 addresses that can be dialled', () async {
      final world = await given(
        (SendPeerList()
              ..peers.addAll([
                _entry('', 5000, List.filled(32, 3)),
                _entry('example.org', 5000),
                _entry('::1', 5000),
                _entry('::ffff:10.1.0.1', 5000),
                _entry('10.1.0.256', 5000),
                _entry('10.1.0.1', 0),
                _entry('10.1.0.1', -1),
                _entry('10.1.0.1', 65536),
              ]))
            .writeToBuffer(),
      );
      expect(learnt(world), isEmpty);
    });

    test('stores the address it has parsed, from a short text', () async {
      final longest = '10.1.0.1\x00'.padRight(45, 'a');
      final world = await given(
        (SendPeerList()
              ..peers.addAll([
                _entry(longest, 77),
                _entry('10.1.0.2\x00'.padRight(46, 'a'), 77),
              ]))
            .writeToBuffer(),
      );
      expect(learnt(world), {'10.1.0.1:77'});
    });

    test('is taken once for each request', () async {
      final world = await given(
        (SendPeerList()..peers.add(_entry('10.4.0.1', 1))).writeToBuffer(),
      );
      final second = (SendPeerList()..peers.add(_entry('10.4.0.2', 1)))
          .writeToBuffer();
      await world.answer(Command24.sendPeerList, second);
      await world.fetch(_items(0, next: 0));
      expect(learnt(world), {'10.4.0.1:1'});
      world.client.requestPeerLists();
      await world.answer(Command24.sendPeerList, second);
      await world.fetch(_items(0, next: 0));
      expect(learnt(world), {'10.4.0.1:1', '10.4.0.2:1'});
    });

    test('is read for 200 entries', () async {
      final world = await given(
        (SendPeerList()
              ..peers.addAll([
                for (var i = 0; i < 201; i++) _entry('10.2.0.1', 1000 + i),
              ]))
            .writeToBuffer(),
      );
      expect(learnt(world), hasLength(200));
      expect(world.repository.getPeer('10.2.0.1:1200'), isNull);
    });

    test('does not replace what a node has proven at its address', () async {
      final world = await given(
        (SendPeerList()..peers.add(_entry('10.0.0.1', 1, List.filled(32, 3))))
            .writeToBuffer(),
      );
      expect(
        world.repository.getPeer(_node)!.nodeId,
        HEX.encode(identity.fingerprint.bytes.sublist(0, 20)),
      );
    });

    test('and a handshake leave a stored id with its key', () async {
      final id = 'aa' * 20, key = 'bb' * 32;
      const listed = '10.5.0.1:1';
      final stored = InMemoryPeerRepository()
        ..updatePeer(_node, nodeId: id, encryptionPublicKey: key)
        ..updatePeer(listed, nodeId: id, encryptionPublicKey: key)
        ..updatePeer('10.5.0.2:1', nodeId: id);
      final world = await _World.connect(identity, stored: stored);
      await world.answer(
        Command24.sendPeerList,
        (SendPeerList()
              ..peers.addAll([
                _entry('10.5.0.1', 1, List.filled(32, 3)),
                _entry('10.5.0.2', 1, List.filled(32, 3)),
              ]))
            .writeToBuffer(),
      );
      await world.fetch(_items(0, next: 0));
      // what a client with the switch off finds again
      for (final address in [_node, listed]) {
        final peer = stored.getPeer(address)!;
        expect((peer.nodeId, peer.encryptionPublicKey), (id, key));
      }
      expect(stored.getPeer('10.5.0.2:1')!.nodeId, id);
      // here the proven id is the one that counts
      expect(
        world.client.knownNodeIdForTesting(_node),
        HEX.encode(identity.fingerprint.bytes.sublist(0, 20)),
      );
      expect(world.client.knownNodeIdForTesting(listed), id);
    });

    final good = (SendPeerList()..peers.add(_entry('10.3.0.1', 5000)))
        .writeToBuffer();
    for (final (name, tail) in [
      ('cut short', [0x0a, 0x7f]),
      ('with a varint of 11 bytes', [0x78, ...List.filled(10, 0x80), 1]),
      ('with a length beyond the end', _unreadable),
    ]) {
      test('$name changes nothing', () async {
        final world = await given([...good, ...tail]);
        expect(learnt(world), isEmpty);
        expect(world.peer.canSendCommands, isTrue);
      });
    }
  });

  test('the largest body of each command fits its frame', () {
    List<int> filled(int length) => List.filled(length, 0xff);
    final top = Int64(-1);
    final ohId = filled(20), nonce = filled(32), signature = filled(64);
    for (final (command, body) in [
      (Command24.flaschenpostV2, filled(GarlicBuilder.packetSize)),
      (
        Command24.outboundRegisterOhReq,
        (RegisterOhRequest()
              ..ohId = ohId
              ..ohAuthPublicKey = filled(65)
              ..requestedExpiresAt = top
              ..timestampMs = top
              ..nonce = nonce
              ..signature = signature
              ..ownerSignature = signature)
            .writeToBuffer(),
      ),
      (
        Command24.outboundFetchReq,
        (FetchRequest()
              ..ohId = ohId
              ..limit = 0xffffffff
              ..cursor = top
              ..timestampMs = top
              ..nonce = nonce
              ..signature = signature)
            .writeToBuffer(),
      ),
      (
        Command24.outboundAckFetchReq,
        (AckFetchRequest()
              ..ohId = ohId
              ..ackedSequenceId = top
              ..timestampMs = top
              ..nonce = nonce
              ..signature = signature)
            .writeToBuffer(),
      ),
      (
        Command24.outboundSubscribeReq,
        (SubscribeRequest()
              ..ohId = ohId
              ..timestampMs = top
              ..nonce = nonce
              ..signature = signature)
            .writeToBuffer(),
      ),
    ]) {
      // with the tag of an encrypted frame
      expect(
        body.length + 16,
        lessThanOrEqualTo(command.limit),
        reason: command.name,
      );
    }
  });

  group('a command a light client does not send', () {
    test('is refused at once, and nothing goes out', () async {
      final world = await _World.connect(identity);
      // ask for the public key, activate encryption, the peer list and the
      // DHT store of a node, a byte protocol 24 does not know
      for (final command in [1, 3, 8, 120, 9]) {
        expect(
          () => world.peer.sendCommand(command, Uint8List(0)),
          throwsStateError,
          reason: 'command $command',
        );
      }
      world.peer.sendPeerList(['10.1.0.1:5000']);
      world.peer.ping();
      await world.fetch(_items(0, next: 0));
      // what the client does send, and nothing else
      expect({
        Command24.ping.byte,
        Command24.requestPeerList.byte,
        Command24.outboundFetchReq.byte,
      }, containsAll(world.socket.node.received.map((f) => f.type)));
      expect(world.got(Command24.ping), hasLength(1));

      // also over a connection that is gone, where nothing is written anyway
      final gone = world.peer;
      await gone.disconnect();
      expect(() => gone.sendCommand(8, Uint8List(0)), throwsStateError);
    });
  });
}
