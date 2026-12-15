// Golden tests, format (d), client part: the admin-signed key rotation —
// `[4 control_len][control][Ed25519 signature]` in a sealed control v6 — as
// RedPandaLightClient builds and consumes it. T189 / MS-CA phase 1. See
// test/golden/README.md. These tests must stay unchanged and green while the
// light client's cryptography moves behind ports.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart';
import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/crypto/group_control.dart';
import 'package:redpanda_light_client/src/crypto/oh_keypair.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:redpanda_light_client/src/generated/outbound.pb.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import 'package:test/test.dart';

import 'support/golden_file.dart';
import 'support/randomness.dart';
import 'support/reference_crypto.dart';
import 'support/reference_group.dart';
import 'support/reference_node.dart';

void main() {
  final golden = GoldenFile('group_rotation');
  tearDownAll(golden.saveIfRecording);

  const groupId =
      '4b1d9f3c2b1a0d4e5f60718293a4b5c6d7e8f9a0b1c2d3e4f5061728394a5b6c';
  final aliceSeed = pattern(32, 0x01, 3); // admin
  final aliceX25519Private = pattern(32, 0x57, 13);
  final bobSeed = pattern(32, 0x02, 5);
  final bobX25519Private = pattern(32, 0x58, 13);
  final bobOhId = pattern(20, 0x3c, 7);

  late Uint8List alice;
  late Uint8List bob;
  late Uint8List bobX25519Public;
  late List<GroupMemberInfo> members;
  setUpAll(() async {
    alice = await refEd25519Public(aliceSeed);
    bob = await refEd25519Public(bobSeed);
    bobX25519Public = await refX25519Public(bobX25519Private);
    members = [
      GroupMemberInfo(
        memberIdHex: hex(alice),
        displayName: 'Alice',
        x25519PubHex: hex(await refX25519Public(aliceX25519Private)),
        role: GroupMemberInfo.roleAdmin,
      ),
      GroupMemberInfo(
        memberIdHex: hex(bob),
        displayName: 'Bob',
        ohId: bobOhId,
        ohEndpoint: 'golden:23',
        x25519PubHex: hex(bobX25519Public),
        role: GroupMemberInfo.roleMember,
      ),
    ];
  });

  /// The session state after installing [epoch] from [secret] for alice and
  /// bob, as the reference expects it (no archive).
  String expectedState(int epoch, List<int> secret) {
    String chain(Uint8List member) =>
        '"${hex(member)}":{"ck":"${hex(refChainSeed(secret, member))}",'
        '"n":0,"skipped":[]}';
    return '{"v":1,"epoch":$epoch,"ko":"${hex(refOuterKey(secret))}",'
        '"chains":{${chain(alice)},${chain(bob)}},"archive":{}}';
  }

  /// `[4 control_len BE][control][sig]`,
  /// sig = Ed25519(admin) over utf8(group id) ‖ control.
  Future<Uint8List> refSignedControl(List<int> control) async => cat([
    u32(control.length),
    control,
    await refEd25519Sign(aliceSeed, cat([utf8.encode(groupId), control])),
  ]);

  /// Checks a sealed rotation box for bob with the reference alone; returns
  /// the rotation it carries.
  Future<KeyRotation> refOpenRotation(List<int> box) async {
    final signed = await refUnseal(
      box,
      memberPrivate: bobX25519Private,
      groupId: groupId,
    );
    final controlLength = ByteData.sublistView(signed, 0, 4).getUint32(0);
    expect(signed.length, 4 + controlLength + 64, reason: 'framing');
    final control = signed.sublist(4, 4 + controlLength);
    final signature = signed.sublist(4 + controlLength);
    expect(
      hex(signature),
      hex(
        await refEd25519Sign(aliceSeed, cat([utf8.encode(groupId), control])),
      ),
      reason: 'admin signature over utf8(group id) ‖ control',
    );
    return GroupControl.decode(control).keyRotation!;
  }

  RedPandaLightClient offlineClient(KeyPair keys) => RedPandaLightClient(
    selfNodeId: NodeId.fromPublicKey(keys),
    selfKeys: keys,
    seeds: const [],
    socketFactory: (h, p) async => throw const SocketException('offline'),
    lookup: (host) async => const <InternetAddress>[],
  );

  /// The admin rotates the key while offline: the sealed box for bob stays
  /// pending and is published with the group state.
  Future<GroupStateUpdate> rotateOffline() async {
    final client = offlineClient(await KeyPair.generate());
    try {
      client.registerGroup(
        GroupRegistration(
          groupId: groupId,
          label: 'Golden group',
          isAdmin: true,
          myMemberIdHex: hex(alice),
          mySignSeed: aliceSeed,
          myX25519Priv: aliceX25519Private,
          keyEpoch: 0,
          members: members,
        ),
      );
      final updates = <GroupStateUpdate>[];
      final subscription = client.stateUpdates.listen((update) {
        if (update is GroupStateUpdate) updates.add(update);
      });
      // No peer to deliver over: the rotation is installed, the box pending.
      await expectLater(
        client.rotateGroupKey(groupId, members: members),
        throwsA(anything),
      );
      await Future<void>.delayed(Duration.zero);
      await subscription.cancel();
      expect(updates, isNotEmpty);
      return updates.last;
    } finally {
      await client.disconnect();
    }
  }

  test(
    'reference: rotateGroupKey seals an admin-signed rotation per member',
    () async {
      final update = await rotateOffline();
      expect(update.keyEpoch, 1);
      expect(update.pendingRotations.keys, [hex(bob)]);
      final rotation = await refOpenRotation(
        update.pendingRotations[hex(bob)]!,
      );
      expect(rotation.keyEpoch, 1);
      expect(rotation.groupSecret, hasLength(32));
      expect(rotation.members, members);
      expect(rotation.groupName, 'Golden group');
      // The admin installed exactly the epoch the box carries.
      expect(update.cryptoStateJson, expectedState(1, rotation.groupSecret));
    },
  );

  test('frozen + fixed: a member installs the rotation main sealed and the '
      'one the reference sealed', () async {
    final byMain = unhex(
      await golden.frozen<String>(
        'rotation.sealedByMain',
        () async => hex((await rotateOffline()).pendingRotations[hex(bob)]!),
      ),
    );
    final mainRotation = await refOpenRotation(byMain);
    expect(mainRotation.keyEpoch, 1);

    // Epoch 2, sealed by the reference with every random input fixed.
    final secret2 = pattern(32, 0x1d, 11);
    Future<Uint8List> referenceBox() async => refSeal(
      ephemeralPrivate: pattern(32, 0x35, 17),
      memberPublic: bobX25519Public,
      nonce: pattern(12, 0xd3, 1),
      plaintext: await refSignedControl(
        GroupControl.rotation(
          KeyRotation(
            groupSecret: secret2,
            keyEpoch: 2,
            members: members,
            groupName: 'Renamed',
          ),
        ).encode(),
      ),
      groupId: groupId,
    );
    final byReference = unhex(
      await golden.frozen<String>(
        'rotation.sealedByReference',
        () async => hex(await referenceBox()),
      ),
    );
    expect(hex(byReference), hex(await referenceBox()));

    // Not accepted: the same control signed by bob instead of the admin.
    final control3 = GroupControl.rotation(
      KeyRotation(
        groupSecret: pattern(32, 0x77, 3),
        keyEpoch: 3,
        members: members,
        groupName: 'Forged',
      ),
    ).encode();
    final forged = await refSeal(
      ephemeralPrivate: pattern(32, 0x36, 17),
      memberPublic: bobX25519Public,
      nonce: pattern(12, 0xd4, 1),
      plaintext: cat([
        u32(control3.length),
        control3,
        await refEd25519Sign(bobSeed, cat([utf8.encode(groupId), control3])),
      ]),
      groupId: groupId,
    );

    // Bob's client fetches the boxes from his group mailbox on a scripted
    // node: first main's, then the forged one together with the reference's.
    final node = await ReferenceNode.create();
    final batches = <List<Uint8List>>[
      [byMain],
      [forged, byReference],
    ];
    var sequence = 0;
    node.onCommand = (command) {
      switch (command.command) {
        case 152: // fetch
          final response = FetchResponse()..status = Status.OK;
          if (batches.isNotEmpty) {
            for (final payload in batches.removeAt(0)) {
              response.items.add(
                MailItem()
                  ..payload = payload
                  ..sequenceId = Int64(++sequence),
              );
            }
          }
          response.nextCursor = Int64(sequence);
          node.sendCommand(153, response.writeToBuffer());
        case 156: // ack
          node.sendCommand(
            157,
            (AckFetchResponse()..status = Status.OK).writeToBuffer(),
          );
        case 159: // subscribe
          node.sendCommand(
            160,
            (SubscribeResponse()..status = Status.OK).writeToBuffer(),
          );
      }
    };
    final keys = await KeyPair.generate();
    final client = RedPandaLightClient(
      selfNodeId: NodeId.fromPublicKey(keys),
      selfKeys: keys,
      seeds: const ['golden:23'],
      socketFactory: (h, p) async => node,
      lookup: (host) async => const <InternetAddress>[],
    );
    addTearDown(client.disconnect);
    final updates = <GroupStateUpdate>[];
    final subscription = client.stateUpdates.listen((update) {
      if (update is GroupStateUpdate) updates.add(update);
    });
    addTearDown(subscription.cancel);
    await client.connect();
    await eventually(
      () => client.activePeerAddresses.isNotEmpty || node.failure != null,
      timeout: const Duration(seconds: 15),
      what: 'encrypted connection to the scripted node',
    );
    expect(node.failure, isNull);

    client.registerGroup(
      GroupRegistration(
        groupId: groupId,
        label: 'Golden group',
        isAdmin: false,
        myMemberIdHex: hex(bob),
        mySignSeed: bobSeed,
        myX25519Priv: bobX25519Private,
        keyEpoch: 0,
        members: members,
      ),
    );
    final mailbox = OHRegistration(
      ohId: bobOhId,
      keypair: await OHKeypair.fromPrivateKeyBytes(pattern(32, 0x0c, 9)),
      expiresAtMs: 4102444800000,
      channelId: groupId,
    );
    // The mailbox is NOT handed to the client (`restoreOutboundHandle`):
    // that would start its poll loop, whose own fetch could overlap the
    // explicit fetches below and take over their shared response slot.
    // `fetchMessages` works on the registration it is given, so the two
    // explicit fetches are the only ones (checked below).

    await client.fetchMessages(mailbox);
    await eventually(
      () => updates.any((u) => u.keyEpoch == 1) || node.failure != null,
      what: 'epoch 1 installed from the box main sealed',
    );
    final epoch1 = updates.lastWhere((u) => u.keyEpoch == 1);
    expect(epoch1.cryptoStateJson, expectedState(1, mainRotation.groupSecret));

    await client.fetchMessages(mailbox);
    await eventually(
      () => updates.any((u) => u.keyEpoch == 2) || node.failure != null,
      what: 'epoch 2 installed from the box the reference sealed',
    );
    expect(node.failure, isNull);
    final epoch2 = updates.lastWhere((u) => u.keyEpoch == 2);
    expect(epoch2.label, 'Renamed');
    final state = jsonDecode(epoch2.cryptoStateJson) as Map<String, dynamic>;
    expect(state['epoch'], 2);
    expect(state['ko'], hex(refOuterKey(secret2)));
    expect(
      (state['chains'] as Map<String, dynamic>).map(
        (member, chain) => MapEntry(member, (chain as Map)['ck']),
      ),
      {
        hex(alice): hex(refChainSeed(secret2, alice)),
        hex(bob): hex(refChainSeed(secret2, bob)),
      },
    );
    expect((state['archive'] as Map).keys, ['1']);
    expect(
      node.clientCommands.where((c) => c.command == 152),
      hasLength(2),
      reason: 'the client fetched on its own',
    );
    expect(
      updates.any((u) => u.keyEpoch == 3),
      isFalse,
      reason: 'a rotation not signed by the admin is dropped',
    );
  });

  // The reference opens the box with whatever ephemeral key and nonce it
  // carries and accepts whatever secret it holds. This pins that all three
  // are fresh draws (false-failure bounds in support/randomness.dart).
  test('random: every rotation draws its group secret, and every box its '
      'ephemeral key and nonce', () async {
    final boxes = <Uint8List>[];
    final secrets = <Uint8List>[];
    for (var i = 0; i < 3; i++) {
      final update = await rotateOffline();
      final box = Uint8List.fromList(update.pendingRotations[hex(bob)]!);
      final rotation = await refOpenRotation(box);
      expect(rotation.groupSecret, hasLength(32));
      expectNotFiller(rotation.groupSecret, what: 'group secret');
      boxes.add(box);
      secrets.add(Uint8List.fromList(rotation.groupSecret));
    }
    expectAllDistinct(secrets, what: 'group secrets of three rotations');
    expectAllDistinct([
      for (final box in boxes) box.sublist(1, 33),
      bobX25519Public,
    ], what: 'ephemeral keys of the rotation boxes');
    final nonces = [for (final box in boxes) box.sublist(33, 45)];
    expectAllDistinct(nonces, what: 'nonces of the rotation boxes');
    for (final nonce in nonces) {
      expectNotFiller(nonce, what: 'nonce of a rotation box');
    }
  });
}
