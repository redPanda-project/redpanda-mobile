// Group state persistence around a v5 item whose plaintext does not decode
// (T212): `GroupCryptoSession.decrypt` advances the sender's chain (or drops
// the used skipped key) as soon as signature and inner tag verify, before
// the plaintext is decoded as a `ChannelMessage`. The group receive path
// must therefore publish the group state after every successful decrypt,
// also when decoding then fails.
//
// Drives the real fetch path (`fetchMessages`) against the scripted node of
// `v3_receive_test.dart`, with a group registered on the client.

import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';

import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/channel_message.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/group_crypto.dart';
import 'package:redpanda_light_client/src/crypto/oh_keypair.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';

import '../helpers/wait_for.dart';
import 'v3_receive_test.dart' show Rig, id, settle;

const groupId =
    'c0c1c2c3c4c5c6c7c8c9cacbcccdcecfd0d1d2d3d4d5d6d7d8d9dadbdcdddedfe0';

/// A plaintext that is not a valid `ChannelMessage` protobuf: a
/// length-delimited field 1 announcing five bytes that never follow.
final undecodable = Uint8List.fromList([0x0A, 0x05]);

/// The receiving member (bob, registered on the client) and the sending
/// member (alice, a local session) of one group epoch.
class GroupRig {
  final Rig rig;
  final CryptoKeyPair alice;
  final GroupCryptoSession aliceSession;
  final OHRegistration groupOh;

  GroupRig._(this.rig, this.alice, this.aliceSession, this.groupOh);

  String get aliceIdHex => hexOf(alice.publicKey.bytes);

  static Future<GroupRig> create() async {
    final rig = await Rig.create();
    final alice = await crypto.signatures.signer.generateKeyPair();
    final bob = await crypto.signatures.signer.generateKeyPair();
    final bobX25519 = await crypto.e2e.dh.generateKeyPair();
    final aliceX25519 = await crypto.e2e.dh.generateKeyPair();
    final ids = [hexOf(alice.publicKey.bytes), hexOf(bob.publicKey.bytes)];
    final secret = crypto.random.bytes(32);

    final aliceSession = GroupCryptoSession.empty(groupId);
    await aliceSession.installEpoch(1, secret, ids);
    final bobSession = GroupCryptoSession.empty(groupId);
    await bobSession.installEpoch(1, secret, ids);

    rig.client.registerGroup(
      GroupRegistration(
        groupId: groupId,
        label: 'Group',
        isAdmin: false,
        myMemberIdHex: ids[1],
        mySignSeed: bob.privateKey.bytes,
        myX25519Priv: bobX25519.privateKey.bytes,
        keyEpoch: 1,
        members: [
          GroupMemberInfo(
            memberIdHex: ids[0],
            displayName: 'Alice',
            x25519PubHex: hexOf(aliceX25519.publicKey.bytes),
            role: GroupMemberInfo.roleAdmin,
          ),
          GroupMemberInfo(
            memberIdHex: ids[1],
            displayName: 'Bob',
            x25519PubHex: hexOf(bobX25519.publicKey.bytes),
            role: GroupMemberInfo.roleMember,
          ),
        ],
        cryptoStateJson: bobSession.toJson(),
      ),
    );
    // Not restored on the client: no poll loop competes for the scripted
    // fetch responses; `fetchMessages` works on the registration given.
    final groupOh = OHRegistration(
      ohId: List<int>.generate(20, (i) => 160 + i),
      keypair: await OHKeypair.generate(),
      expiresAtMs: DateTime.now()
          .add(const Duration(days: 7))
          .millisecondsSinceEpoch,
      channelId: groupId,
    );
    return GroupRig._(rig, alice, aliceSession, groupOh);
  }

  /// A v5 envelope of alice carrying [plaintext].
  Future<Uint8List> fromAlice(List<int> plaintext) => aliceSession.encrypt(
    plaintext,
    myMemberIdHex: aliceIdHex,
    mySignSeed: alice.privateKey.bytes,
  );

  /// The group states the client published so far.
  List<GroupStateUpdate> get states =>
      rig.states.whereType<GroupStateUpdate>().toList();

  /// Alice's receiving chain in a published group state.
  Map<String, dynamic> aliceChain(GroupStateUpdate state) {
    final json = jsonDecode(state.cryptoStateJson) as Map<String, dynamic>;
    final chains = json['chains'] as Map<String, dynamic>;
    return chains[aliceIdHex] as Map<String, dynamic>;
  }

  /// Fetches the next scripted batch from the group mailbox.
  Future<void> fetch(List<Uint8List> payloads) async {
    rig.batches.add([for (final p in payloads) rig.item(p)]);
    final returned = await rig.client.fetchMessages(groupOh);
    expect(returned, isEmpty);
  }
}

String hexOf(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

void main() {
  setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
  tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

  test('the test plaintext fails to decode', () {
    expect(() => ChannelMessage.decode(undecodable), throwsFormatException);
  });

  test('an authenticated group item that fails to decode publishes the '
      'advanced sender chain', () async {
    final g = await GroupRig.create();
    final payload = await g.fromAlice(undecodable);

    await g.fetch([payload]);

    await waitFor(
      () => g.states.isNotEmpty,
      description: 'a published group state',
    );
    final state = g.states.last;
    expect(g.aliceChain(state)['n'], 1);

    // The next message decrypts on a session restored from that state.
    final next = await g.fromAlice(
      ChannelMessage(
        messageId: id(1),
        timestampMs: 1,
        content: 'after the undecodable item',
      ).encode(),
    );
    final restored = GroupCryptoSession.fromJson(
      groupId,
      state.cryptoStateJson,
    );
    final result = await restored.decrypt(next);
    expect(
      ChannelMessage.decode(result.plaintext).content,
      'after the undecodable item',
    );
  });

  test('an authenticated group item that fails to decode publishes the '
      'removal of its skipped message key', () async {
    final g = await GroupRig.create();
    final skipped = await g.fromAlice(undecodable);
    // A channel-ACK from alice: published synchronously by the item
    // handler, no group ACK is sent back for it.
    final later = await g.fromAlice(
      ChannelMessage(
        messageId: id(2),
        timestampMs: 2,
        content: '',
        ackMessageId: id(3),
      ).encode(),
    );

    await g.fetch([later]);
    await waitFor(
      () => g.states.isNotEmpty,
      description: 'the state after the later item',
    );
    await settle();
    expect(g.aliceChain(g.states.last)['skipped'], hasLength(1));
    final publishedBefore = g.states.length;

    await g.fetch([skipped]);

    await waitFor(
      () => g.states.length > publishedBefore,
      description: 'a state published after the skipped item',
    );
    expect(g.aliceChain(g.states.last)['skipped'], isEmpty);
    expect(g.aliceChain(g.states.last)['n'], 2);
  });
}
