// Size of a group key rotation versus one garlic cell (T212).
//
// `rotateGroupKey` seals the whole rotation — new secret plus the full
// member list — into one box per member, and each box is the complete
// payload of one 2048-byte garlic cell (it is never split). The box goes
// out with an R-ACK request over the regular host-closed return path only
// while it fits that acked budget.
//
// The tests drive the real `rotateGroupKey` on an offline client: without
// a peer the sealed boxes stay pending and are published in the group
// state, so the measured bytes are exactly the ones the client would send.

import 'dart:io';

import 'package:hex/hex.dart';
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/group_control.dart';
import 'package:redpanda_light_client/src/crypto/group_crypto.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';
import 'package:redpanda_light_client/src/garlic/garlic_builder.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';

const groupId =
    'd0d1d2d3d4d5d6d7d8d9dadbdcdddedfe0e1e2e3e4e5e6e7e8e9eaebecedeeeff0';

/// Longest IPv4 `host:port` an OH endpoint can have (21 characters).
const longestIpv4Endpoint = '255.255.255.255:65535';

/// The longest endpoint a member entry can have (47 characters).
const longestEndpoint = '[ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff]:65535';

/// A 16-character group name — longer than typical names.
const groupName = 'Familie Muster 2';

/// Member display names are the admin's labels of the 1:1 chats: 16 ASCII
/// characters, longer than a typical first name or nickname. The admin's
/// own entry is named 'Me', as `GroupService.createGroup` stores it.
String displayNameOf(int index) =>
    'Mitglied Nr. ${index.toString().padLeft(3, '0')}';

/// Epoch 199 restored, so the rotation carries epoch 200: a key epoch that
/// already needs a two-byte varint (a long-lived group with many joins and
/// removals).
const restoredEpoch = 199;

/// The bytes one sealed rotation box of a group with [memberCount] members
/// takes, as built by `rotateGroupKey`. The first [longMembers] members have
/// the [longestEndpoint], the others the longest IPv4 one.
Future<int> rotationBoxLength(int memberCount, {int longMembers = 0}) async {
  String endpointOf(int index) =>
      index < longMembers ? longestEndpoint : longestIpv4Endpoint;

  final adminSign = await crypto.signatures.signer.generateKeyPair();
  final adminX25519 = await crypto.e2e.dh.generateKeyPair();
  final adminIdHex = HEX.encode(adminSign.publicKey.bytes);

  final members = <GroupMemberInfo>[
    GroupMemberInfo(
      memberIdHex: adminIdHex,
      displayName: 'Me',
      ohId: List.filled(20, 0xa0),
      ohEndpoint: endpointOf(0),
      x25519PubHex: HEX.encode(adminX25519.publicKey.bytes),
      role: GroupMemberInfo.roleAdmin,
    ),
    for (var i = 1; i < memberCount; i++)
      GroupMemberInfo(
        memberIdHex: HEX.encode(List.filled(32, i)),
        displayName: displayNameOf(i),
        ohId: List.filled(20, i),
        ohEndpoint: endpointOf(i),
        x25519PubHex: HEX.encode(
          (await crypto.e2e.dh.generateKeyPair()).publicKey.bytes,
        ),
        role: GroupMemberInfo.roleMember,
      ),
  ];
  expect(displayNameOf(memberCount - 1), hasLength(16));

  final restored = GroupCryptoSession.empty(groupId);
  await restored.installEpoch(restoredEpoch, crypto.random.bytes(32), [
    for (final member in members) member.memberIdHex,
  ]);

  final keys = await KeyPair.generate();
  final client = RedPandaLightClient(
    selfNodeId: NodeId.fromPublicKey(keys),
    selfKeys: keys,
    seeds: const [],
    socketFactory: (h, p) async => throw const SocketException('offline'),
    lookup: (host) async => const <InternetAddress>[],
  );
  try {
    // Restore path: a persisted group of this size must register.
    client.registerGroup(
      GroupRegistration(
        groupId: groupId,
        label: groupName,
        isAdmin: true,
        myMemberIdHex: adminIdHex,
        mySignSeed: adminSign.privateKey.bytes,
        myX25519Priv: adminX25519.privateKey.bytes,
        keyEpoch: restoredEpoch,
        members: members,
        cryptoStateJson: restored.toJson(),
      ),
    );
    final updates = <GroupStateUpdate>[];
    final subscription = client.stateUpdates.listen((update) {
      if (update is GroupStateUpdate) updates.add(update);
    });
    // No peer to deliver over: the sealed boxes stay pending.
    await expectLater(
      client.rotateGroupKey(groupId, members: members),
      throwsA(isA<GroupSendException>()),
    );
    await Future<void>.delayed(Duration.zero);
    await subscription.cancel();

    final update = updates.last;
    expect(update.keyEpoch, restoredEpoch + 1);
    final boxes = update.pendingRotations.values.toList();
    expect(boxes, hasLength(memberCount - 1));
    return boxes.map((box) => box.length).reduce((a, b) => a > b ? a : b);
  } finally {
    await client.disconnect();
  }
}

void main() {
  const hops = RedPandaLightClient.defaultHopCount;

  test('a rotation for maxNewGroupMembers members fits one cell with an '
      'R-ACK request over the host-closed return path', () async {
    final boxLength = await rotationBoxLength(maxNewGroupMembers);
    // The budget `_buildReturnPath` tries first for a group box: untagged
    // (`_sendToGroupMember`), [hops] forward hops and the regular return
    // path of [hops] relays closed by the own OH host (`_closeAtOwnHost`).
    // A box above it only fits the shorter return path without the host,
    // which `_buildReturnPath` uses as a degraded fallback (T162).
    final ackedBudget = GarlicBuilder.maxAckedPayloadLength(
      hops,
      tagged: false,
      returnHopCount: hops + 1,
    );
    expect(
      boxLength,
      lessThanOrEqualTo(ackedBudget),
      reason:
          'rotation box of $boxLength bytes for $maxNewGroupMembers members, '
          'acked budget $ackedBudget bytes',
    );
  });

  test('with three endpoints of the longest length it still does', () async {
    expect(longestEndpoint, hasLength(GroupControl.maxEndpointLength));
    expect(GroupControl.isValidEndpoint(longestEndpoint), isTrue);
    expect(
      await rotationBoxLength(maxNewGroupMembers, longMembers: 3),
      lessThanOrEqualTo(
        GarlicBuilder.maxAckedPayloadLength(
          hops,
          tagged: false,
          returnHopCount: hops + 1,
        ),
      ),
    );
  });

  test('with every endpoint of the longest length it fits one cell', () async {
    expect(
      await rotationBoxLength(
        maxNewGroupMembers,
        longMembers: maxNewGroupMembers,
      ),
      lessThanOrEqualTo(GarlicBuilder.maxPayloadLength(hops)),
    );
  });

  test('a group of maxGroupMembers members still registers and rotates, but '
      'its rotation does not fit one cell even without an R-ACK', () async {
    final boxLength = await rotationBoxLength(maxGroupMembers);
    final plainBudget = GarlicBuilder.maxPayloadLength(hops);
    // Documents why maxGroupMembers is only the bound for existing groups.
    expect(
      boxLength,
      greaterThan(plainBudget),
      reason:
          'rotation box of $boxLength bytes for $maxGroupMembers members, '
          'plain budget $plainBudget bytes',
    );
  });

  test('maxNewGroupMembers is below maxGroupMembers', () {
    expect(maxNewGroupMembers, lessThan(maxGroupMembers));
  });
}
