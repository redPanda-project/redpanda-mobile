import 'dart:typed_data';

import 'package:redpanda_light_client/src/domain/message_body.dart';
import 'package:fixnum/fixnum.dart' as fixnum;
import 'package:hex/hex.dart';
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/crypto/channel_message.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/group_crypto.dart';
import 'package:redpanda_light_client/src/crypto/oh_keypair.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:redpanda_light_client/src/domain/send_exceptions.dart';
import 'package:redpanda_light_client/src/generated/outbound.pb.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';

import '../helpers/derived_registration.dart';
import '../helpers/scripted_node.dart';
import '../helpers/wait_for.dart';

/// T250: a group that was left is forgotten by the network client, together
/// with its own mailboxes.
void main() {
  final groupId = 'ab' * 32;

  late ScriptedNetwork net;
  late ScriptedNode node;
  late RedPandaLightClient client;
  late List<GroupStateUpdate> states;

  setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
  tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

  setUp(() async {
    net = await ScriptedNetwork.start();
    client = net.client;
    node = net.nodes.single;
    states = [];
    client.stateUpdates.listen((u) {
      if (u is GroupStateUpdate) states.add(u);
    });
  });

  tearDown(() => client.disconnect());

  /// Registers the group with a fresh identity, at epoch 1 or without a key.
  /// Returns a session another member encrypts with, and its signing seed.
  Future<(GroupCryptoSession, String, List<int>)> register({
    bool keyed = true,
    List<GroupMemberInfo> members = const [],
  }) async {
    final me = await crypto.signatures.signer.generateKeyPair();
    final other = await crypto.signatures.signer.generateKeyPair();
    final x25519 = await crypto.e2e.dh.generateKeyPair();
    final myId = HEX.encode(me.publicKey.bytes);
    final otherId = HEX.encode(other.publicKey.bytes);
    final secret = crypto.random.bytes(32);
    Future<GroupCryptoSession> session() async {
      final session = GroupCryptoSession.empty(groupId);
      await session.installEpoch(1, secret, [myId, otherId]);
      return session;
    }

    client.registerGroup(
      GroupRegistration(
        groupId: groupId,
        label: 'T250',
        isAdmin: false,
        myMemberIdHex: myId,
        mySignSeed: me.privateKey.bytes,
        myX25519Priv: x25519.privateKey.bytes,
        keyEpoch: keyed ? 1 : 0,
        members: members,
        cryptoStateJson: keyed ? (await session()).toJson() : null,
      ),
    );
    return (await session(), otherId, other.privateKey.bytes);
  }

  Future<OHRegistration> mailbox() async {
    final oh = await derivedRegistration(
      channelId: groupId,
      serverEndpoint: node.endpoint,
    );
    await client.restoreOutboundHandle(oh);
    return oh;
  }

  int fetchesOf(OHRegistration oh) => node.fetches
      .where((f) => HEX.encode(f.ohId) == HEX.encode(oh.ohId))
      .length;

  test('the group mailbox is not fetched, renewed or replaced', () async {
    await register();
    final oh = await mailbox();
    await client.fetchMessages(oh);
    expect(fetchesOf(oh), 1);

    client.unregisterGroup(groupId);

    expect(client.registeredOutboundHandles, isEmpty);
    final fetched = fetchesOf(oh);
    final registrations = node.registrations.length;
    // As a poll cycle that had listed the mailbox before would.
    await client.fetchMessages(oh);
    expect(await client.renewOutboundHandle(oh), isFalse);
    for (var i = 0; i < 2; i++) {
      net.clockOffset += const Duration(minutes: 2);
      await client.sweepOhRedundancy();
    }
    expect(fetchesOf(oh), fetched);
    expect(node.registrations, hasLength(registrations));
  });

  test('a fetch under way delivers and stores nothing', () async {
    final (session, otherId, otherSeed) = await register();
    final oh = await mailbox();
    Future<List<int>> item(String content) async => session.encrypt(
      ChannelMessage(
        messageId: crypto.random.bytes(16),
        timestampMs: 1,
        content: content,
      ).encode(),
      myMemberIdHex: otherId,
      mySignSeed: otherSeed,
    );
    final answer = FetchResponse()
      ..status = Status.OK
      ..nextCursor = fixnum.Int64.ONE
      ..items.add(MailItem()..payload = await item('first'))
      ..items.add(MailItem()..payload = await item('second'));
    node.hold.add(152);
    final fetch = client.fetchMessages(oh);
    await waitFor(() => node.held.any((r) => r.command == 152));
    states.clear();
    // Left once the first item is being processed.
    final processing = client.stateUpdates
        .where((u) => u is GroupStateUpdate)
        .first
        .then((_) => client.unregisterGroup(groupId));
    node.held
        .firstWhere((r) => r.command == 152)
        .answer(answer.writeToBuffer());

    await processing;
    expect(await fetch, isEmpty);
    await pumpEventQueue();
    expect(states, hasLength(1));
  });

  for (final (name, command) in [('fetch', 152), ('subscribe', 159)]) {
    test('a $name still signing is not sent', () async {
      await register();
      final plain = await derivedRegistration(
        channelId: groupId,
        serverEndpoint: node.endpoint,
      );
      final keypair = _ObservedKeypair(plain.keypair);
      final oh = OHRegistration(
        ohId: plain.ohId,
        keypair: keypair,
        expiresAtMs: plain.expiresAtMs,
        channelId: groupId,
        serverEndpoint: node.endpoint,
      );
      await client.restoreOutboundHandle(oh);
      await pumpEventQueue();
      final fetches = fetchesOf(oh);
      final subscribes = node.subscribes.length;

      var left = false;
      keypair.onSign = (signed) {
        if (signed != command || left) return;
        left = true;
        client.unregisterGroup(groupId);
      };
      if (command == 152) {
        expect(await client.fetchMessages(oh), isEmpty);
      } else {
        // A renewal subscribes the mailbox again.
        await client.renewOutboundHandle(oh);
      }
      await pumpEventQueue();

      expect(left, isTrue);
      expect(fetchesOf(oh), fetches);
      expect(node.subscribes, hasLength(subscribes));
    });
  }

  test('a renewal under way is not sent', () async {
    await register();
    final oh = await mailbox();
    final registrations = node.registrations.length;

    final renewal = client.renewOutboundHandle(oh); // signing
    client.unregisterGroup(groupId);

    expect(await renewal, isFalse);
    await client.fetchMessages(oh);
    expect(node.registrations, hasLength(registrations));
  });

  test('a send under way is not handed to the node', () async {
    await register(
      members: [
        GroupMemberInfo(
          memberIdHex: 'cd' * 32,
          displayName: 'other',
          ohId: List.filled(20, 5),
          ohEndpoint: node.endpoint,
          x25519PubHex: 'ef' * 32,
          role: GroupMemberInfo.roleMember,
        ),
      ],
    );

    final send = client.sendMessage(
      groupId,
      const MessageBody(text: 'hi'),
    ); // encrypting
    client.unregisterGroup(groupId);

    await expectLater(send, throwsA(isA<GroupSendException>()));
    await client.fetchMessages(await mailbox());
    expect(node.garlic, isEmpty);
  });

  test('a mailbox left without its group is given up, one of a 1:1 channel '
      'is not', () async {
    await mailbox();
    client.unregisterGroup(groupId);
    expect(client.registeredOutboundHandles, isEmpty);

    client.addChannelKeys(groupId, List.filled(32, 1), isChannelCreator: true);
    await mailbox();
    client.unregisterGroup(groupId);
    expect(client.registeredOutboundHandles, hasLength(1));
  });

  test('a group under the id of a 1:1 channel is removed, the mailboxes of '
      'the channel stay', () async {
    await register();
    client.addChannelKeys(groupId, List.filled(32, 1), isChannelCreator: true);
    await mailbox();

    client.unregisterGroup(groupId);

    expect(client.registeredOutboundHandles, hasLength(1));
    // The group is gone, so a send under the id is one to the channel, which
    // has no mailbox of a partner yet.
    await expectLater(
      client.sendMessage(groupId, const MessageBody(text: 'hi')),
      throwsA(isA<UnknownCounterpartException>()),
    );
  });

  test('a registration under way does not bring a mailbox back', () async {
    await register();
    node.hold.add(150);
    final registration = client.registerOutboundHandle(channelId: groupId);
    await waitFor(() => node.held.any((r) => r.command == 150));

    client.unregisterGroup(groupId);
    node.held
        .firstWhere((r) => r.command == 150)
        .answer((RegisterOhResponse()..status = Status.OK).writeToBuffer());

    expect((await registration).serverEndpoint, isNull);
    expect(client.registeredOutboundHandles, isEmpty);
  });

  test('the same group can be registered again with a new identity', () async {
    await register();
    client.unregisterGroup(groupId);
    await register(keyed: false);

    // The new registration applies: it waits for its first key.
    await expectLater(
      client.sendMessage(groupId, const MessageBody(text: 'hi')),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('no key epoch yet'),
        ),
      ),
    );
  });
}

/// Reports the command byte of every signature while it is being computed.
class _ObservedKeypair implements OHKeypair {
  _ObservedKeypair(this._inner);

  final OHKeypair _inner;
  void Function(int command)? onSign;

  @override
  Future<Uint8List> sign(Uint8List signingBytes) {
    final signature = _inner.sign(signingBytes);
    onSign?.call(signingBytes.first);
    return signature;
  }

  @override
  Future<bool> verify(Uint8List signingBytes, Uint8List signature) =>
      _inner.verify(signingBytes, signature);

  @override
  Uint8List get publicKeyBytes => _inner.publicKeyBytes;

  @override
  Uint8List get privateKeyBytes => _inner.privateKeyBytes;
}
