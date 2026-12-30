/// A mailbox which is fetched before its group is registered keeps its items.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart' as fixnum;
import 'package:hex/hex.dart';
import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/crypto/channel_message.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/group_crypto.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';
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
import '../helpers/scripted_node.dart';
import '../helpers/socket24.dart';
import '../helpers/wait_for.dart';

final _groupId = 'a1' * 32;
const _node24 = '10.0.0.1:1';

/// A group of two with one waiting message of the other member.
Future<(GroupRegistration, MailItem)> _group() async {
  final signer = crypto.signatures.signer;
  final mine = await signer.generateKeyPair();
  final theirs = await signer.generateKeyPair();
  final myDh = await crypto.e2e.dh.generateKeyPair();
  final myId = HEX.encode(mine.publicKey.bytes);
  final theirId = HEX.encode(theirs.publicKey.bytes);
  final session = GroupCryptoSession.empty(_groupId);
  await session.installEpoch(1, List.filled(32, 5), [myId, theirId]);
  final registration = GroupRegistration(
    groupId: _groupId,
    label: 'late',
    isAdmin: false,
    myMemberIdHex: myId,
    mySignSeed: mine.privateKey.bytes,
    myX25519Priv: myDh.privateKey.bytes,
    keyEpoch: 1,
    members: [
      for (final id in [myId, theirId])
        GroupMemberInfo(
          memberIdHex: id,
          displayName: id.substring(0, 4),
          ohId: List.filled(20, 9),
          ohEndpoint: 'node0:5000',
          x25519PubHex: HEX.encode(myDh.publicKey.bytes),
          role: GroupMemberInfo.roleMember,
        ),
    ],
    cryptoStateJson: session.toJson(),
  );
  final item = MailItem()
    ..receivedAtMs = fixnum.Int64(DateTime.now().millisecondsSinceEpoch)
    ..payload = await session.encrypt(
      ChannelMessage(
        messageId: crypto.random.bytes(16),
        timestampMs: 1,
        content: 'waiting',
      ).encode(),
      myMemberIdHex: theirId,
      mySignSeed: theirs.privateKey.bytes,
    );
  return (registration, item);
}

void main() {
  test('protocol 23: a group registered late gets what waited', () async {
    ActivePeer.plaintextTransportForTesting = true;
    addTearDown(() => ActivePeer.plaintextTransportForTesting = false);
    final (registration, item) = await _group();
    final net = await ScriptedNetwork.start();
    final client = net.client;
    addTearDown(client.disconnect);
    final node = net.nodes.single
      ..nextCursor = 5
      // The node keeps what was not acknowledged.
      ..mailbox.add(item);
    node.answersFetchIf = (request) {
      node.mailbox.clear();
      if (node.acks == 0) node.mailbox.add(item);
      return true;
    };
    final received = <String>[];
    client.incomingMessages.listen((m) => received.add(m.body.text));
    final oh = await derivedRegistration(
      channelId: _groupId,
      serverEndpoint: node.endpoint,
    );
    await client.restoreOutboundHandle(oh);

    expect(await client.fetchMessages(oh), isEmpty);
    expect(oh.lastCursor, 0);
    expect(client.queuedFollowUpsForTesting, isEmpty);
    // It rests instead of loading the same items again.
    final asked = node.fetches.length;
    expect(await client.fetchMessages(oh), isEmpty);
    expect(node.fetches, hasLength(asked));
    net.elapsedOffset += const Duration(minutes: 11);
    expect(await client.fetchMessages(oh), isEmpty);
    expect(node.fetches.length, greaterThan(asked));
    expect(node.acks, 0);

    client.registerGroup(registration);
    received.addAll([
      for (final m in await client.fetchMessages(oh)) m.body.text,
    ]);
    await waitFor(() => received.isNotEmpty && node.acks > 0);
    expect(received, ['waiting']);
    expect(oh.lastCursor, 5);
    expect(node.fetches.last.cursor.toInt(), anyOf(0, 5));
  });

  test('protocol 24: a group registered late gets what waited', () async {
    final (registration, item) = await _group();
    final identity = await Node24Identity.load();
    final time = FakeTime(
      DateTime.fromMillisecondsSinceEpoch(node24Now * 1000),
    );
    final start = time.now;
    final socket = Socket24(
      Node24(identity, epoch: 1, signedPolicy: vectorPolicy('baseline')),
    );
    final keys = await KeyPair.generate();
    final client = RedPandaLightClient(
      selfNodeId: NodeId.fromPublicKey(keys),
      selfKeys: keys,
      seeds: [_node24],
      protocol24: true,
      testRootJson: testnetRootJson,
      peerRepository: InMemoryPeerRepository(),
      socketFactory: (host, port) async => '$host:$port' == _node24
          ? socket
          : throw const SocketException('unreachable in this test'),
      now: time.clock,
      elapsed: () => time.now.difference(start),
      createTimer: time.create,
    );
    addTearDown(client.disconnect);
    await useMemoryCryptoStore(client);
    await waitFor(
      () => client.peerForTesting(_node24)?.canSendCommands == true,
    );
    final oh = await derivedRegistration(
      protocol24: true,
      channelId: _groupId,
      serverEndpoint: _node24,
    );
    await client.restoreOutboundHandle(oh);

    List<Uint8List> got(Command24 command) => [
      for (final frame in socket.node.received)
        if (frame.type == command.byte) frame.body,
    ];
    Future<List<String>> fetch() async {
      final asked = got(Command24.outboundFetchReq).length;
      final done = client.fetchMessages(oh);
      await waitFor(() => got(Command24.outboundFetchReq).length > asked);
      final body =
          (FetchResponse()
                ..status = Status.OK
                ..nextCursor = fixnum.Int64(5)
                ..items.add(item))
              .writeToBuffer();
      await socket.send(Command24.outboundFetchRes.byte, body);
      return [for (final m in await done) m.body.text];
    }

    expect(await fetch(), isEmpty);
    expect(oh.lastCursor, 0);
    expect(client.queuedFollowUpsForTesting, isEmpty);
    expect(await client.fetchMessages(oh), isEmpty);
    expect(got(Command24.outboundFetchReq), hasLength(1));
    expect(got(Command24.outboundAckFetchReq), isEmpty);

    client.registerGroup(registration);
    expect(client.queuedFollowUpsForTesting, {HEX.encode(oh.ohId)});
    expect(await fetch(), ['waiting']);
    expect(
      FetchRequest.fromBuffer(got(Command24.outboundFetchReq).last).cursor,
      fixnum.Int64.ZERO,
    );
    expect(oh.lastCursor, 5);
    await waitFor(() => got(Command24.outboundAckFetchReq).isNotEmpty);
  });
}
