import 'package:fixnum/fixnum.dart' as fixnum;
import 'package:hex/hex.dart';
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/crypto/channel_message.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/group_crypto.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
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
        members: const [],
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
    final payload = await session.encrypt(
      ChannelMessage(
        messageId: crypto.random.bytes(16),
        timestampMs: 1,
        content: 'late',
      ).encode(),
      myMemberIdHex: otherId,
      mySignSeed: otherSeed,
    );
    node.hold.add(152);
    final fetch = client.fetchMessages(oh);
    await waitFor(() => node.held.any((r) => r.command == 152));

    client.unregisterGroup(groupId);
    states.clear();
    node.held
        .firstWhere((r) => r.command == 152)
        .answer(
          (FetchResponse()
                ..status = Status.OK
                ..nextCursor = fixnum.Int64.ONE
                ..items.add(MailItem()..payload = payload))
              .writeToBuffer(),
        );

    expect(await fetch, isEmpty);
    expect(states, isEmpty);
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
      client.sendGroupMessage(groupId, 'hi'),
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
