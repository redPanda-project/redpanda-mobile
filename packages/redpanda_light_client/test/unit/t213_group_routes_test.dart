import 'dart:typed_data';

import 'package:redpanda_light_client/src/domain/message_body.dart';
import 'package:fixnum/fixnum.dart' as fixnum;
import 'package:hex/hex.dart';
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/group_crypto.dart';
import 'package:redpanda_light_client/src/crypto/message_crypto_v4.dart';
import 'package:redpanda_light_client/src/crypto/ratchet.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';
import 'package:redpanda_light_client/src/domain/oh_descriptor.dart';
import 'package:redpanda_light_client/src/domain/routing_ack.dart';
import 'package:redpanda_light_client/src/domain/send_exceptions.dart';
import 'package:redpanda_light_client/src/garlic/garlic_builder.dart';
import 'package:redpanda_light_client/src/generated/outbound.pb.dart'
    hide RoutingAck;
import 'package:redpanda_light_client/src/network/active_peer.dart';

import '../helpers/derived_registration.dart';
import '../helpers/scripted_node.dart';
import '../helpers/wait_for.dart';

const groupId =
    'b0b1b2b3b4b5b6b7b8b9babbbcbdbebfa0a1a2a3a4a5a6a7a8a9aaabacadaeaf';

/// The node of the scripted network, hosting the own mailbox.
const node = 'node0:5000';

/// A group of two in epoch 1 with the client under test as admin.
class Group {
  Group(this.net, this.members, this.signSeeds, this.x25519Privs);

  final ScriptedNetwork net;
  final List<GroupMemberInfo> members;
  final List<List<int>> signSeeds;
  final List<List<int>> x25519Privs;
  final List<GroupStateUpdate> states = [];

  RedPandaLightClient get client => net.client;

  static Future<Group> start({
    int relayCount = 0,
    bool announcesKey = true,
    int nodeCount = 1,
    // Further members by the endpoint of their mailbox, null for none.
    List<String?> more = const [],
  }) async {
    final net = await ScriptedNetwork.start(
      nodeCount: nodeCount,
      relayCount: relayCount,
      announcesKey: announcesKey,
    );
    addTearDown(net.client.disconnect);
    final members = <GroupMemberInfo>[];
    final signSeeds = <List<int>>[];
    final x25519Privs = <List<int>>[];
    final endpoints = [node, 'elsewhere:1', ...more];
    for (var i = 0; i < endpoints.length; i++) {
      final sign = await crypto.signatures.signer.generateKeyPair();
      final CryptoKeyPair x25519 = await crypto.e2e.dh.generateKeyPair();
      signSeeds.add(sign.privateKey.bytes);
      x25519Privs.add(x25519.privateKey.bytes);
      members.add(
        GroupMemberInfo(
          memberIdHex: HEX.encode(sign.publicKey.bytes),
          displayName: 'member $i',
          ohId: endpoints[i] == null ? null : List.filled(20, 40 + i),
          ohEndpoint: endpoints[i],
          x25519PubHex: HEX.encode(x25519.publicKey.bytes),
          role: i == 0 ? GroupMemberInfo.roleAdmin : GroupMemberInfo.roleMember,
        ),
      );
    }
    final group = Group(net, members, signSeeds, x25519Privs);
    group.client.stateUpdates.listen((u) {
      if (u is GroupStateUpdate) group.states.add(u);
    });
    await group.client.restoreOutboundHandle(
      await derivedRegistration(channelId: groupId, serverEndpoint: node),
    );
    final session = GroupCryptoSession.empty(groupId);
    await session.installEpoch(1, crypto.random.bytes(32), [
      for (final member in members) member.memberIdHex,
    ]);
    group.client.registerGroup(
      GroupRegistration(
        groupId: groupId,
        label: 'group',
        isAdmin: true,
        myMemberIdHex: members.first.memberIdHex,
        mySignSeed: signSeeds.first,
        myX25519Priv: x25519Privs.first,
        keyEpoch: 1,
        members: members,
        cryptoStateJson: session.toJson(),
      ),
    );
    return group;
  }

  /// The deposits whose envelope has [version].
  Future<List<PeeledPacket>> deposits(int version) async {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    return [
      for (final p in await net.peeled())
        if (p.payload.isNotEmpty && p.payload.first == version) p,
    ];
  }

  /// The R-ACK "stored" for [deposit], fetched from the own mailbox.
  Future<void> confirm(PeeledPacket deposit) async {
    final into = client.registeredOutboundHandles.first;
    final scripted = net.nodes.single;
    scripted.mailbox.add(
      MailItem()
        ..payload = const RoutingAck(timestampMs: 1, status: 0).encode()
        ..receivedAtMs = fixnum.Int64(DateTime.now().millisecondsSinceEpoch)
        ..sessionTag = deposit.ackTag!,
    );
    await client.fetchMessages(into);
    await waitFor(() => scripted.mailbox.isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

/// A 1:1 channel 'chan' to a partner whose node is not connected.
void addChannel(ScriptedNetwork net) => net.client.addChannelKeys(
  'chan',
  List<int>.filled(32, 7),
  counterpartOhSet: [
    OHDescriptor(
      serverEndpoint: 'elsewhere:1',
      handleId: List<int>.filled(20, 9),
      authPublicKey: Uint8List(32),
    ),
  ],
  isChannelCreator: true,
);

Matcher get isBadRequest =>
    isA<DepositException>().having((e) => e.isBadRequest, 'badRequest', isTrue);

void main() {
  setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
  tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

  group('group paths use the routes of direct chats', () {
    test('every copy of a group message goes to the usual entry', () async {
      final g = await Group.start(
        nodeCount: 3,
        relayCount: 6,
        more: ['elsewhere:2', 'elsewhere:3'],
      );

      await g.client.sendMessage(groupId, const MessageBody(text: 'hello'));

      final usual = g.client.activePeerAddresses.first;
      await waitFor(
        () => g.net.nodes.fold(0, (sum, n) => sum + n.garlic.length) == 3,
      );
      expect(
        {for (final n in g.net.nodes) n.endpoint: n.garlic.length},
        {for (final n in g.net.nodes) n.endpoint: n.endpoint == usual ? 3 : 0},
      );
    });

    test('a group message with no relay goes over the connected node as '
        'garlic and asks for an R-ACK', () async {
      final g = await Group.start();

      await g.client.sendMessage(groupId, const MessageBody(text: 'hello'));

      final sent = await g.deposits(GroupCryptoSession.versionGroupMessage);
      expect(sent.single.route, [HEX.encode(g.net.nodes.single.hop.nodeId)]);
      expect(sent.single.cmd, GarlicBuilder.cmdDeliverAcked);
      expect(g.net.nodes.single.directPuts, isEmpty);
    });

    test('a key rotation with no relay goes as garlic and stays pending '
        'until its R-ACK', () async {
      final g = await Group.start();

      await g.client.rotateGroupKey(groupId, members: g.members);

      final boxes = await g.deposits(GroupCryptoSession.versionSealedControl);
      expect(g.net.nodes.single.directPuts, isEmpty);
      expect(boxes.single.cmd, GarlicBuilder.cmdDeliverAcked);
      expect(g.states.last.pendingRotations, hasLength(1));
      await g.confirm(boxes.single);
      expect(g.states.last.pendingRotations, isEmpty);
    });

    test('a handshake with no relay goes as garlic', () async {
      final net = await ScriptedNetwork.start(relayCount: 0);
      addTearDown(net.client.disconnect);
      addChannel(net);

      await net.client.sendGroupHandshake('chan', [1, 2, 3]);

      await waitFor(() => net.nodes.single.garlic.isNotEmpty);
      expect((await net.peeled()).single.route, [
        HEX.encode(net.nodes.single.hop.nodeId),
      ]);
      expect(net.nodes.single.directPuts, isEmpty);
    });

    for (final relayCount in [0, 3]) {
      test('a handshake over the budget is refused '
          '($relayCount relays)', () async {
        final net = await ScriptedNetwork.start(relayCount: relayCount);
        addTearDown(net.client.disconnect);
        addChannel(net);

        await expectLater(
          net.client.sendGroupHandshake('chan', List.filled(3000, 1)),
          throwsA(isBadRequest),
        );
        expect(net.nodes.single.directPuts, isEmpty);
      });

      test('a group message too large for every member is refused '
          '($relayCount relays)', () async {
        final g = await Group.start(relayCount: relayCount);

        await expectLater(
          g.client.sendMessage(groupId, MessageBody(text: 'x' * 3000)),
          throwsA(isBadRequest),
        );
        expect(g.net.nodes.single.directPuts, isEmpty);
      });
    }

    test('without any route a group message fails and goes out later under '
        'the same id', () async {
      final g = await Group.start(announcesKey: false);

      late final String id;
      await expectLater(
        g.client.sendMessage(groupId, const MessageBody(text: 'hello')),
        throwsA(
          isA<GroupSendException>().having(
            (e) => id = e.messageIdHex!,
            'id',
            hasLength(32),
          ),
        ),
      );
      expect(g.net.nodes.single.garlic, isEmpty);
      expect(g.net.nodes.single.directPuts, isEmpty);

      // A relay becomes known.
      g.net.directory.updatePeer(
        '10.7.1.1:5000',
        nodeId: '11' * 20,
        encryptionPublicKey: HEX.encode(
          (await crypto.onion.dh.generateKeyPair()).publicKey.bytes,
        ),
      );
      expect(
        await g.client.sendMessage(
          groupId,
          const MessageBody(text: 'hello'),
          messageId: id,
        ),
        id,
      );
      await waitFor(() => g.net.nodes.single.garlic.isNotEmpty);
    });

    test('a refused handshake takes no ratchet step', () async {
      final net = await ScriptedNetwork.start(relayCount: 0);
      addTearDown(net.client.disconnect);
      addChannel(net);

      await expectLater(
        net.client.sendGroupHandshake('chan', List.filled(3000, 1)),
        throwsA(isBadRequest),
      );
      await net.client.sendGroupHandshake('chan', [1]);

      await waitFor(() => net.nodes.single.garlic.isNotEmpty);
      final sent = (await net.peeled()).single;
      expect(MessageCryptoV4.parseHeader(sent.payload).chainCounter, 0);
    });

    test('a handshake may fill the budget to the last byte', () async {
      final net = await ScriptedNetwork.start(relayCount: 0);
      addTearDown(net.client.disconnect);
      addChannel(net);

      var length = GarlicBuilder.maxPayloadLength(1);
      while (true) {
        try {
          await net.client.sendGroupHandshake('chan', List.filled(length, 1));
          break;
        } on DepositException {
          length--;
        }
      }

      await waitFor(() => net.nodes.single.garlic.isNotEmpty);
      expect(
        (await net.peeled()).single.payload,
        hasLength(GarlicBuilder.maxPayloadLength(1)),
      );
    });

    test('a message too large for one member and failing otherwise for '
        'another stays a group send failure', () async {
      final g = await Group.start(more: [null]);

      await expectLater(
        g.client.sendMessage(groupId, MessageBody(text: 'x' * 3000)),
        throwsA(isA<GroupSendException>()),
      );
    });

    test('a message too large for only some members is a group send '
        'failure', () async {
      // The path to a mailbox on one of the two relays has one hop less, so
      // more room.
      final g = await Group.start(relayCount: 2, more: ['10.7.0.0:5000']);

      Object? failure;
      for (var length = 2000; length > 0; length -= 10) {
        try {
          await g.client.sendMessage(groupId, MessageBody(text: 'x' * length));
          failure = null;
        } catch (e) {
          failure = e;
        }
        if (failure is! DepositException) break;
      }

      expect(failure, isA<GroupSendException>());
    });

    test('a new join replaces a group that never got a key', () async {
      final admin = await Group.start();
      await admin.client.rotateGroupKey(groupId, members: admin.members);
      final box = (await admin.deposits(
        GroupCryptoSession.versionSealedControl,
      )).single;

      final net = await ScriptedNetwork.start(relayCount: 0);
      addTearDown(net.client.disconnect);
      final epochs = <int>[];
      net.client.stateUpdates.listen((u) {
        if (u is GroupStateUpdate) epochs.add(u.keyEpoch);
      });
      await net.client.restoreOutboundHandle(
        await derivedRegistration(channelId: groupId, serverEndpoint: node),
      );
      GroupRegistration join(int keysOf, String memberId) => GroupRegistration(
        groupId: groupId,
        label: 'group',
        isAdmin: false,
        myMemberIdHex: memberId,
        mySignSeed: admin.signSeeds[keysOf],
        myX25519Priv: admin.x25519Privs[keysOf],
        keyEpoch: 0,
        members: [admin.members.first],
      );
      // A first join, given up, then the one the box is sealed for.
      net.client.registerGroup(join(0, 'ab' * 32));
      net.client.registerGroup(join(1, admin.members[1].memberIdHex));

      net.nodes.single.mailbox.add(
        MailItem()
          ..payload = box.payload
          ..receivedAtMs = fixnum.Int64(DateTime.now().millisecondsSinceEpoch),
      );
      await net.client.fetchMessages(
        net.client.registeredOutboundHandles.first,
      );

      await waitFor(() => epochs.isNotEmpty && epochs.last > 0);
    });

    test('without any route a handshake fails and takes no ratchet '
        'step', () async {
      final net = await ScriptedNetwork.start(
        relayCount: 0,
        announcesKey: false,
      );
      addTearDown(net.client.disconnect);
      addChannel(net);
      final ratchet = <RatchetStateUpdate>[];
      net.client.stateUpdates.listen((u) {
        if (u is RatchetStateUpdate) ratchet.add(u);
      });

      await expectLater(
        net.client.sendGroupHandshake('chan', [1]),
        throwsA(isA<DepositException>()),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(ratchet, isEmpty);
      expect(net.nodes.single.directPuts, isEmpty);
    });
  });
}
