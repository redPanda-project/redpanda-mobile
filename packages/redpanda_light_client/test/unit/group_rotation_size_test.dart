// Size of a group key rotation versus one garlic cell (T212).
//
// `rotateGroupKey` seals the whole rotation — new secret plus the full
// member list — into one box per member, and each box is the complete
// payload of one 2048-byte garlic cell (it is never split). The box goes
// out with an R-ACK request over the regular host-closed return path only
// while it fits that acked budget.
//
// The size tests drive the real `rotateGroupKey` on an offline client:
// without a peer the sealed boxes stay pending and are published in the
// group state, so the measured bytes are exactly the ones the client would
// send.
//
// A rotation that does not fit is sealed again without the members'
// endpoints, and refused if that does not fit either (T236). The endpoints
// are also left out when only that way the box can ask for a delivery
// confirmation. Those tests run the client against a scripted node.

import 'package:redpanda_light_client/src/domain/message_body.dart';
import 'dart:io';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart' as fixnum;
import 'package:hex/hex.dart';
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/isolate_client.dart';
import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/channel_message.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/group_control.dart';
import 'package:redpanda_light_client/src/crypto/group_crypto.dart';
import 'package:redpanda_light_client/src/crypto/oh_keypair.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:redpanda_light_client/src/domain/routing_ack.dart';
import 'package:redpanda_light_client/src/domain/send_exceptions.dart';
import 'package:redpanda_light_client/src/garlic/garlic_builder.dart';
import 'package:redpanda_light_client/src/generated/outbound.pb.dart'
    hide RoutingAck;
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';

import '../helpers/derived_registration.dart';
import '../helpers/scripted_node.dart';
import '../helpers/wait_for.dart';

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

/// A realistic IPv4 endpoint (20 characters).
const realisticEndpoint = '203.113.200.150:59558';

/// The mailbox host a scripted client is connected to.
const node = 'node0:5000';

/// Members with keys of their own; the first one is the admin.
class Roster {
  Roster(this.sign, this.x25519);

  static Future<Roster> create(int count) async => Roster(
    [
      for (var i = 0; i < count; i++)
        await crypto.signatures.signer.generateKeyPair(),
    ],
    [for (var i = 0; i < count; i++) await crypto.e2e.dh.generateKeyPair()],
  );

  final List<CryptoKeyPair> sign;
  final List<CryptoKeyPair> x25519;

  String id(int i) => HEX.encode(sign[i].publicKey.bytes);

  List<int> ohId(int i) => List<int>.filled(20, 40 + i);

  List<GroupMemberInfo> get members => [
    for (var i = 0; i < sign.length; i++)
      GroupMemberInfo(
        memberIdHex: id(i),
        displayName: 'Member ${i.toString().padLeft(3, '0')}',
        ohId: ohId(i),
        ohEndpoint: realisticEndpoint,
        x25519PubHex: HEX.encode(x25519[i].publicKey.bytes),
        role: i == 0 ? GroupMemberInfo.roleAdmin : GroupMemberInfo.roleMember,
      ),
  ];

  /// A session in epoch 1 holding [secret].
  Future<GroupCryptoSession> session(List<int> secret) async {
    final session = GroupCryptoSession.empty(groupId);
    await session.installEpoch(1, secret, [
      for (var i = 0; i < sign.length; i++) id(i),
    ]);
    return session;
  }
}

/// A client on a scripted node as member [me] of the group of [roster].
class Device {
  Device(this.net, this.own);

  final ScriptedNetwork net;
  final OHRegistration own;
  final List<GroupStateUpdate> states = [];

  RedPandaLightClient get client => net.client;

  static Future<Device> start(
    Roster roster,
    int me, {
    required int epoch,
    List<int>? secret,
    List<GroupMemberInfo>? members,
    Map<String, List<int>> pendingRotations = const {},
    // False: no own mailbox, so no delivery confirmation can be asked for.
    bool mailbox = true,
  }) async {
    final net = await ScriptedNetwork.start();
    addTearDown(net.client.disconnect);
    final device = Device(
      net,
      OHRegistration(
        ohId: roster.ohId(me),
        keypair: await OHKeypair.generate(),
        expiresAtMs: DateTime.now()
            .add(const Duration(days: 3))
            .millisecondsSinceEpoch,
        channelId: groupId,
        serverEndpoint: node,
      ),
    );
    // No mailbox move and no announcement in between.
    net.client.ignoresGroupMailboxesForTesting = true;
    net.client.incomingMessages.listen((m) => device.incoming.add(m.body.text));
    net.client.stateUpdates.listen((u) {
      if (u is GroupStateUpdate) device.states.add(u);
    });
    if (mailbox) await net.client.restoreOutboundHandle(device.own);
    net.client.registerGroup(
      GroupRegistration(
        groupId: groupId,
        label: groupName,
        isAdmin: me == 0,
        myMemberIdHex: roster.id(me),
        mySignSeed: roster.sign[me].privateKey.bytes,
        myX25519Priv: roster.x25519[me].privateKey.bytes,
        keyEpoch: epoch,
        members: members ?? roster.members,
        cryptoStateJson: secret == null
            ? null
            : (await roster.session(secret)).toJson(),
        pendingRotations: pendingRotations,
      ),
    );
    return device;
  }

  /// The deposits of envelope [version] sent so far.
  Future<List<PeeledPacket>> deposits(int version) async {
    await Future<void>.delayed(const Duration(milliseconds: 200));
    return [
      for (final p in await net.peeled())
        if (p.payload.isNotEmpty && p.payload.first == version) p,
    ];
  }

  /// Contents of the messages read from the own mailbox.
  final List<String> incoming = [];

  /// Puts [payload] into the own mailbox and fetches it.
  Future<void> deliver(List<int> payload, {List<int>? sessionTag}) async {
    final item = MailItem()
      ..payload = payload
      ..receivedAtMs = fixnum.Int64(DateTime.now().millisecondsSinceEpoch);
    if (sessionTag != null) item.sessionTag = sessionTag;
    net.nodes.single.mailbox.add(item);
    incoming.addAll((await client.fetchMessages(own)).map((m) => m.body.text));
    await waitFor(() => net.nodes.single.mailbox.isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
}

/// [members] without endpoints, except the admin's.
List<GroupMemberInfo> withoutEndpoints(List<GroupMemberInfo> members) => [
  for (final m in members)
    GroupMemberInfo(
      memberIdHex: m.memberIdHex,
      displayName: m.displayName,
      ohId: m.ohId,
      ohEndpoint: m.role == GroupMemberInfo.roleAdmin ? m.ohEndpoint : null,
      x25519PubHex: m.x25519PubHex,
      role: m.role,
    ),
];

/// A group name with which the box of a rotation carrying [wire] takes
/// exactly [length] bytes.
Future<String> nameFor(List<GroupMemberInfo> wire, int length) async {
  final sealing = await sealingLength();
  for (var n = 0; n < length; n++) {
    final name = 'x' * n;
    if (sealing + signedLength(wire, name) == length) return name;
  }
  throw StateError('no group name gives a box of $length bytes');
}

/// The bytes of the signed rotation inside a box.
int signedLength(
  List<GroupMemberInfo> wire,
  String name, {
  String? parentId,
  int keyEpoch = 2,
}) {
  final control = GroupControl.rotation(
    KeyRotation(
      groupSecret: Uint8List(32),
      keyEpoch: keyEpoch,
      members: wire,
      groupName: name,
      parentId: parentId,
    ),
  ).encode();
  return 4 + control.length + crypto.signatures.signatureLength;
}

/// The bytes sealing adds to a box.
Future<int> sealingLength() async {
  final x25519 = await crypto.e2e.dh.generateKeyPair();
  return (await GroupCryptoSession.seal(
    Uint8List(0),
    memberX25519Pub: x25519.publicKey.bytes,
    groupId: groupId,
  )).length;
}

/// The member list in the box sealed for member [i].
Future<List<GroupMemberInfo>> listIn(
  Roster roster,
  int i,
  List<int> box,
) async {
  final signed = await GroupCryptoSession.unseal(
    box,
    myX25519Priv: roster.x25519[i].privateKey.bytes,
    groupId: groupId,
  );
  final length = ByteData.sublistView(signed, 0, 4).getUint32(0);
  return GroupControl.decode(
    Uint8List.sublistView(signed, 4, 4 + length),
  ).keyRotation!.members;
}

/// The box [device] sent to the mailbox of member [i].
Future<Uint8List> boxFor(Device device, Roster roster, int i) async {
  final boxes = await device.deposits(GroupCryptoSession.versionSealedControl);
  return boxes
      .firstWhere((p) => HEX.encode(p.ohId) == HEX.encode(roster.ohId(i)))
      .payload;
}

void main() {
  const hops = RedPandaLightClient.defaultHopCount;
  setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
  tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

  test('a rotation that does not fit one cell changes and sends nothing, '
      'and the group keeps working', () async {
    final roster = await Roster.create(maxGroupMembers);
    final secret = crypto.random.bytes(32);
    final pending = {
      roster.id(1): <int>[1, 2, 3],
    };
    final admin = await Device.start(
      roster,
      0,
      epoch: 1,
      secret: secret,
      pendingRotations: pending,
    );
    await expectLater(
      admin.client.rotateGroupKey(
        groupId,
        members: roster.members.sublist(0, maxGroupMembers - 1),
        label: 'renamed',
      ),
      throwsA(
        isA<GroupTooLargeException>().having(
          (e) => e.memberCount,
          'memberCount',
          maxGroupMembers - 1,
        ),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(admin.states, isEmpty);
    expect(await admin.net.peeled(), isEmpty);

    await admin.client.sendMessage(groupId, const MessageBody(text: 'hello'));
    final sent = await admin.deposits(GroupCryptoSession.versionGroupMessage);
    expect(sent, hasLength(maxGroupMembers - 1));
    final state = admin.states.last;
    expect(state.keyEpoch, 1);
    expect(state.label, groupName);
    expect(state.members, roster.members);
    expect(state.pendingRotations, pending);
    final member = await roster.session(secret);
    final read = await member.decrypt(sent.first.payload);
    expect(read.epoch, 1);
    expect(ChannelMessage.decode(read.plaintext).content, 'hello');

    final other = await roster.session(secret);
    await admin.deliver(
      await other.encrypt(
        ChannelMessage(
          messageId: crypto.random.bytes(16),
          timestampMs: 1,
          content: 'hi back',
        ).encode(),
        myMemberIdHex: roster.id(1),
        mySignSeed: roster.sign[1].privateKey.bytes,
      ),
    );
    expect(admin.incoming, ['hi back']);
  });

  test('a rotation that fits only without endpoints is installed by the '
      'receiving member, who can send to the others', () async {
    const count = 13;
    final roster = await Roster.create(count);
    final admin = await Device.start(
      roster,
      0,
      epoch: 1,
      secret: crypto.random.bytes(32),
    );
    await admin.client.rotateGroupKey(groupId, members: roster.members);
    // The admin keeps the endpoints it knows.
    expect(admin.states.first.members, roster.members);
    final box = await boxFor(admin, roster, 1);
    final wire = await listIn(roster, 1, box);
    expect(wire.first.ohEndpoint, realisticEndpoint);
    expect(wire.skip(1).map((m) => m.ohEndpoint), everyElement(isNull));
    expect(
      wire.map((m) => HEX.encode(m.ohId!)),
      roster.members.map((m) => HEX.encode(m.ohId!)),
    );

    // A member that has only met the admin so far.
    final me = roster.members[1];
    final joiner = await Device.start(
      roster,
      1,
      epoch: 0,
      members: [
        GroupMemberInfo(
          memberIdHex: roster.id(0),
          displayName: groupName,
          x25519PubHex: '',
          role: GroupMemberInfo.roleAdmin,
        ),
        me,
      ],
    );
    await joiner.deliver(box);
    expect(joiner.states.last.keyEpoch, 2);
    expect(joiner.states.last.members, wire);
    await joiner.client.sendMessage(groupId, const MessageBody(text: 'hello'));
    final sent = await joiner.deposits(GroupCryptoSession.versionGroupMessage);
    expect(sent.map((p) => HEX.encode(p.ohId)).toSet(), {
      for (var i = 0; i < count; i++)
        if (i != 1) HEX.encode(roster.ohId(i)),
    });

    // The own entry has no endpoint now, so the sweep announces the mailbox.
    final before = sent.length;
    joiner.client.ignoresGroupMailboxesForTesting = false;
    joiner.net.clockOffset += const Duration(minutes: 2);
    await joiner.client.sweepOhRedundancy();
    final after = await joiner.deposits(GroupCryptoSession.versionGroupMessage);
    expect(after.length, before + count - 1);
  });

  test('a member keeps the endpoints it knows for the other members', () async {
    const count = 13;
    final roster = await Roster.create(count);
    final secret = crypto.random.bytes(32);
    final admin = await Device.start(roster, 0, epoch: 1, secret: secret);
    await admin.client.rotateGroupKey(groupId, members: roster.members);
    final box = await boxFor(admin, roster, 1);

    final member = await Device.start(roster, 1, epoch: 1, secret: secret);
    await member.deliver(box);
    final members = member.states.last.members;
    expect(member.states.last.keyEpoch, 2);
    expect(members[1].ohEndpoint, isNull);
    expect([...members]..removeAt(1), [...roster.members]..removeAt(1));
  });

  test('a rotation that fits carries every endpoint', () async {
    final roster = await Roster.create(maxNewGroupMembers);
    final admin = await Device.start(
      roster,
      0,
      epoch: 1,
      secret: crypto.random.bytes(32),
    );
    await admin.client.rotateGroupKey(groupId, members: roster.members);
    expect(
      await listIn(roster, 1, await boxFor(admin, roster, 1)),
      roster.members,
    );
  });

  test(
    'the refusal reaches the caller of the isolate client as a type',
    () async {
      final roster = await Roster.create(maxGroupMembers);
      final client = RedPandaIsolateClient(seeds: const []);
      addTearDown(client.dispose);
      client.registerGroup(
        GroupRegistration(
          groupId: groupId,
          label: groupName,
          isAdmin: true,
          myMemberIdHex: roster.id(0),
          mySignSeed: roster.sign[0].privateKey.bytes,
          myX25519Priv: roster.x25519[0].privateKey.bytes,
          keyEpoch: 0,
          members: roster.members,
        ),
      );
      await expectLater(
        client.rotateGroupKey(groupId, members: roster.members),
        throwsA(
          isA<GroupTooLargeException>().having(
            (e) => e.memberCount,
            'memberCount',
            maxGroupMembers,
          ),
        ),
      );
    },
  );

  final plainBudget = GarlicBuilder.maxPayloadLength(hops);
  final ackedBudget = GarlicBuilder.maxAckedPayloadLength(
    hops,
    tagged: false,
    returnHopCount: hops,
  );

  Future<Device> adminOf(Roster roster, {bool mailbox = true}) => Device.start(
    roster,
    0,
    epoch: 1,
    secret: crypto.random.bytes(32),
    mailbox: mailbox,
  );

  /// Rotates a group of [count] members under a name that gives the box of
  /// the full (or the shorter) list [length] bytes, and returns the box sent
  /// to member 1 and the list in it.
  Future<(PeeledPacket, List<GroupMemberInfo>)> rotatedAt(
    int count,
    int length, {
    required bool shorter,
  }) async {
    final roster = await Roster.create(count);
    final admin = await adminOf(roster);
    await admin.client.rotateGroupKey(
      groupId,
      members: roster.members,
      label: await nameFor(
        shorter ? withoutEndpoints(roster.members) : roster.members,
        length,
      ),
    );
    final box = (await admin.deposits(
      GroupCryptoSession.versionSealedControl,
    )).firstWhere((p) => HEX.encode(p.ohId) == HEX.encode(roster.ohId(1)));
    return (box, await listIn(roster, 1, box.payload));
  }

  test('a box of exactly the packet budget goes out', () async {
    final (box, wire) = await rotatedAt(14, plainBudget, shorter: true);
    expect(box.payload, hasLength(plainBudget));
    expect(wire[1].ohEndpoint, isNull);
  });

  test('one byte above the packet budget is refused', () async {
    final roster = await Roster.create(14);
    final admin = await adminOf(roster);
    await expectLater(
      admin.client.rotateGroupKey(
        groupId,
        members: roster.members,
        label: await nameFor(withoutEndpoints(roster.members), plainBudget + 1),
      ),
      throwsA(isA<GroupTooLargeException>()),
    );
    expect(await admin.net.peeled(), isEmpty);
  });

  test('14 members get their boxes, 15 are refused', () async {
    final fourteen = await Roster.create(14);
    final admin = await adminOf(fourteen);
    await admin.client.rotateGroupKey(groupId, members: fourteen.members);
    expect(
      await admin.deposits(GroupCryptoSession.versionSealedControl),
      hasLength(13),
    );

    final fifteen = await Roster.create(15);
    final other = await adminOf(fifteen);
    await expectLater(
      other.client.rotateGroupKey(groupId, members: fifteen.members),
      throwsA(isA<GroupTooLargeException>()),
    );
  });

  test('a full box within the confirmed budget keeps the endpoints', () async {
    final (box, wire) = await rotatedAt(10, ackedBudget, shorter: false);
    expect(box.payload, hasLength(ackedBudget));
    expect(box.ackTag, isNotNull);
    expect(wire[1].ohEndpoint, realisticEndpoint);
  });

  test('one byte above it the endpoints are left out', () async {
    final (box, wire) = await rotatedAt(10, ackedBudget + 1, shorter: false);
    expect(box.ackTag, isNotNull);
    expect(wire[1].ohEndpoint, isNull);
  });

  test('a shorter box of exactly the confirmed budget is used', () async {
    final (box, wire) = await rotatedAt(13, ackedBudget, shorter: true);
    expect(box.payload, hasLength(ackedBudget));
    expect(box.ackTag, isNotNull);
    expect(wire[1].ohEndpoint, isNull);
  });

  test('the full box stays when neither can be confirmed', () async {
    final (box, wire) = await rotatedAt(9, ackedBudget + 1, shorter: true);
    expect(box.ackTag, isNull);
    expect(box.payload.length, greaterThan(ackedBudget + 1));
    expect(wire[1].ohEndpoint, realisticEndpoint);
  });

  test('a box sent without a confirmation request is submitted three '
      'times', () async {
    final roster = await Roster.create(3);
    final admin = await adminOf(roster, mailbox: false);
    Future<int> sent() async =>
        (await admin.deposits(GroupCryptoSession.versionSealedControl)).length;

    await admin.client.rotateGroupKey(groupId, members: roster.members);
    expect(await sent(), 2);
    await admin.client.retryPendingRotations(groupId);
    expect(admin.states.last.pendingRotations, hasLength(2));
    await admin.client.retryPendingRotations(groupId);
    expect(await sent(), 6);
    expect(admin.states.last.pendingRotations, isEmpty);
    await admin.client.retryPendingRotations(groupId);
    expect(await sent(), 6);

    // New boxes are counted anew.
    await admin.client.rotateGroupKey(groupId, members: roster.members);
    await admin.client.retryPendingRotations(groupId);
    expect(admin.states.last.pendingRotations, hasLength(2));
  });

  test('a delivery confirmation counts for the epoch of its box', () async {
    final roster = await Roster.create(3);
    final admin = await adminOf(roster);
    await admin.client.rotateGroupKey(groupId, members: roster.members);
    await admin.client.rotateGroupKey(groupId, members: roster.members);
    final boxes = [
      for (final p in await admin.deposits(
        GroupCryptoSession.versionSealedControl,
      ))
        if (HEX.encode(p.ohId) == HEX.encode(roster.ohId(1))) p,
    ];
    expect(boxes, hasLength(2));
    Future<void> confirm(PeeledPacket box) => admin.deliver(
      const RoutingAck(timestampMs: 1, status: 0).encode(),
      sessionTag: box.ackTag!,
    );

    await confirm(boxes.first);
    expect(admin.states.last.pendingRotations, hasLength(2));
    await confirm(boxes.last);
    expect(admin.states.last.pendingRotations.keys, [roster.id(2)]);
  });

  test('of two rotations at once one is installed', () async {
    final roster = await Roster.create(3);
    final admin = await adminOf(roster);
    Future<Object?> rotate(String label) => admin.client
        .rotateGroupKey(groupId, members: roster.members, label: label)
        .then<Object?>((_) => null, onError: (Object e) => e);

    final outcomes = await Future.wait([rotate('one'), rotate('two')]);
    expect(outcomes.whereType<StateError>(), hasLength(1));
    expect(outcomes.where((o) => o == null), hasLength(1));
    expect(admin.states.map((s) => s.label).toSet(), hasLength(1));
    expect(admin.states.last.keyEpoch, 2);
    expect(
      await admin.deposits(GroupCryptoSession.versionSealedControl),
      hasLength(2),
    );
  });

  Future<Device> adminWithOversizeBoxes(Roster roster) => Device.start(
    roster,
    0,
    epoch: 1,
    secret: crypto.random.bytes(32),
    pendingRotations: {
      for (var i = 1; i < roster.sign.length; i++)
        roster.id(i): Uint8List(plainBudget + 1),
    },
  );

  test('a pending box above the packet budget is sealed anew', () async {
    final roster = await Roster.create(13);
    final admin = await adminWithOversizeBoxes(roster);
    await admin.client.retryPendingRotations(groupId);
    expect(admin.states.last.keyEpoch, 2);
    final sent = await admin.deposits(GroupCryptoSession.versionSealedControl);
    expect(sent, hasLength(12));
    expect(
      (await listIn(roster, 1, await boxFor(admin, roster, 1)))[1].ohId,
      roster.ohId(1),
    );
  });

  test('pending boxes of a group too large to rotate stay stored', () async {
    final roster = await Roster.create(16);
    final admin = await adminWithOversizeBoxes(roster);
    final before = admin.states.length;
    for (var i = 0; i < 3; i++) {
      await admin.client.retryPendingRotations(groupId);
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(admin.states, hasLength(before));
    expect(await admin.net.peeled(), isEmpty);
    // The group is still on epoch 1 with every box.
    await admin.client.sendMessage(groupId, const MessageBody(text: 'hi'));
    await waitFor(() => admin.states.length > before);
    expect(admin.states.last.keyEpoch, 1);
    final boxes = admin.states.last.pendingRotations;
    expect(boxes, hasLength(15));
    expect(boxes.values.every(isOversizeRotationBox), isTrue);
  });

  test('a renamed group tries the rotation again', () async {
    final roster = await Roster.create(14);
    final admin = await adminWithOversizeBoxes(roster);
    await admin.client.sendGroupInfoUpdate(
      groupId,
      await nameFor(withoutEndpoints(roster.members), plainBudget + 1),
    );
    await admin.client.retryPendingRotations(groupId);

    await admin.client.sendGroupInfoUpdate(groupId, groupName);
    await admin.client.retryPendingRotations(groupId);
    await waitFor(() => admin.states.last.keyEpoch == 2);
  });

  group('a rotation the app has not stored yet', () {
    Future<int> sent(Device admin) async =>
        (await admin.deposits(GroupCryptoSession.versionSealedControl)).length;

    test('is installed and emitted but not sent without deliver', () async {
      final roster = await Roster.create(3);
      final admin = await adminOf(roster);

      await admin.client.rotateGroupKey(
        groupId,
        members: roster.members,
        deliver: false,
      );

      expect(await sent(admin), 0);
      expect(admin.states.last.keyEpoch, 2);
      expect(admin.states.last.pendingRotations, hasLength(2));
    });

    test(
      'is sent by a retry that names its epoch, not by a lower one',
      () async {
        final roster = await Roster.create(3);
        final admin = await adminOf(roster);
        await admin.client.rotateGroupKey(
          groupId,
          members: roster.members,
          deliver: false,
        );

        await admin.client.retryPendingRotations(groupId, storedEpoch: 1);
        expect(await sent(admin), 0);
        await admin.client.retryPendingRotations(groupId, storedEpoch: 3);
        expect(await sent(admin), 0);
        await admin.client.retryPendingRotations(groupId, storedEpoch: 2);
        expect(await sent(admin), 2);
      },
    );

    test('a lower epoch makes the client emit the state again', () async {
      final roster = await Roster.create(3);
      final admin = await adminOf(roster);
      await admin.client.rotateGroupKey(
        groupId,
        members: roster.members,
        deliver: false,
      );
      await waitFor(() => admin.states.isNotEmpty);
      final emitted = admin.states.length;

      await admin.client.retryPendingRotations(groupId, storedEpoch: 3);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(admin.states, hasLength(emitted));

      await admin.client.retryPendingRotations(groupId, storedEpoch: 1);
      await waitFor(() => admin.states.length == emitted + 1);
      expect(admin.states.last.keyEpoch, 2);
      expect(admin.states.last.pendingRotations, hasLength(2));
      expect(await sent(admin), 0);

      await admin.client.retryPendingRotations(groupId, storedEpoch: 2);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(admin.states, hasLength(emitted + 1));
      expect(await sent(admin), 2);
    });

    test('an oversize box is rotated anew and sent only by the next '
        'retry', () async {
      final roster = await Roster.create(13);
      final admin = await adminWithOversizeBoxes(roster);

      // Never rotate on top of an epoch the app has not stored.
      await admin.client.retryPendingRotations(groupId, storedEpoch: 0);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(admin.states.where((s) => s.keyEpoch > 1), isEmpty);

      await admin.client.retryPendingRotations(groupId, storedEpoch: 1);
      await waitFor(() => admin.states.any((s) => s.keyEpoch == 2));
      expect(admin.states.last.keyEpoch, 2);
      expect(admin.states.last.pendingRotations, hasLength(12));
      expect(await sent(admin), 0);

      await admin.client.retryPendingRotations(groupId, storedEpoch: 2);
      expect(await sent(admin), 12);
    });
  });

  test('a box is oversize from one byte above the packet budget', () {
    expect(isOversizeRotationBox(Uint8List(plainBudget)), isFalse);
    expect(isOversizeRotationBox(Uint8List(plainBudget + 1)), isTrue);
  });

  test('an endpoint known for another mailbox is not carried over', () async {
    final roster = await Roster.create(13);
    final secret = crypto.random.bytes(32);
    final admin = await Device.start(roster, 0, epoch: 1, secret: secret);
    await admin.client.rotateGroupKey(groupId, members: roster.members);
    final box = await boxFor(admin, roster, 1);

    final known = roster.members;
    known[2] = GroupMemberInfo(
      memberIdHex: roster.id(2),
      displayName: known[2].displayName,
      ohId: List.filled(20, 99),
      ohEndpoint: realisticEndpoint,
      x25519PubHex: known[2].x25519PubHex,
      role: known[2].role,
    );
    final member = await Device.start(
      roster,
      1,
      epoch: 1,
      secret: secret,
      members: known,
    );
    await member.deliver(box);
    final entry = member.states.last.members[2];
    expect(entry.ohId, roster.ohId(2));
    expect(entry.ohEndpoint, isNull);
  });

  test('the mailbox the own entry names is the one announced', () async {
    final roster = await Roster.create(3);
    final secret = crypto.random.bytes(32);
    final first = await derivedRegistration(
      channelId: groupId,
      serverEndpoint: node,
    );
    final named = await derivedRegistration(
      channelId: groupId,
      serverEndpoint: node,
    );
    final members = roster.members;
    members[1] = GroupMemberInfo(
      memberIdHex: roster.id(1),
      displayName: members[1].displayName,
      ohId: named.ohId,
      x25519PubHex: members[1].x25519PubHex,
      role: members[1].role,
    );
    final member = await Device.start(
      roster,
      1,
      epoch: 1,
      secret: secret,
      members: members,
      mailbox: false,
    );
    await member.client.restoreOutboundHandle(first);
    await member.client.restoreOutboundHandle(named);
    member.client.ignoresGroupMailboxesForTesting = false;
    member.net.clockOffset += const Duration(minutes: 2);
    await member.client.sweepOhRedundancy();

    final notice = (await member.deposits(
      GroupCryptoSession.versionGroupMessage,
    )).first;
    final read = await (await roster.session(secret)).decrypt(notice.payload);
    final update = GroupControl.decode(
      ChannelMessage.decode(read.plaintext).groupControl!,
    ).mailboxUpdate!;
    expect(update.ohId, named.ohId);
  });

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

  test('it still does with the id of the change it was made on', () async {
    // The usual lengths of [rotationBoxLength].
    final members = [
      for (var i = 0; i < maxNewGroupMembers; i++)
        GroupMemberInfo(
          memberIdHex: HEX.encode(List.filled(32, i + 1)),
          displayName: i == 0 ? 'Me' : displayNameOf(i),
          ohId: List.filled(20, i),
          ohEndpoint: longestIpv4Endpoint,
          x25519PubHex: '22' * 32,
          role: i == 0
              ? GroupMemberInfo.roleAdmin
              : GroupMemberInfo.roleFurtherAdmin,
        ),
    ];
    final sealing = await sealingLength();
    int length({String? parentId}) =>
        sealing +
        signedLength(
          members,
          groupName,
          parentId: parentId,
          keyEpoch: restoredEpoch + 1,
        );
    expect(length(), await rotationBoxLength(maxNewGroupMembers));
    expect(length(parentId: '77' * 16), length() + 18);
    expect(
      length(parentId: '77' * 16),
      lessThanOrEqualTo(
        GarlicBuilder.maxAckedPayloadLength(
          hops,
          tagged: false,
          returnHopCount: hops + 1,
        ),
      ),
    );
  });

  test('the largest list without endpoints, with and without the id of the '
      'change', () async {
    final sealing = await sealingLength();
    final short = (await Roster.create(maxGroupMembers)).members;
    // Names of 10 characters, and of 16 as in [rotationBoxLength].
    final long = [
      for (var i = 0; i < short.length; i++)
        GroupMemberInfo(
          memberIdHex: short[i].memberIdHex,
          displayName: i == 0 ? 'Me' : displayNameOf(i),
          ohId: short[i].ohId,
          ohEndpoint: short[i].ohEndpoint,
          x25519PubHex: short[i].x25519PubHex,
          role: short[i].role,
        ),
    ];
    int largest(List<GroupMemberInfo> all, {String? parentId}) {
      var count = 1;
      while (count < all.length &&
          sealing +
                  signedLength(
                    withoutEndpoints(all.sublist(0, count + 1)),
                    groupName,
                    parentId: parentId,
                  ) <=
              GarlicBuilder.maxPayloadLength(hops)) {
        count++;
      }
      return count;
    }

    expect(largest(short), 14);
    expect(largest(short, parentId: '77' * 16), 14);
    expect(largest(long), 14);
    expect(largest(long, parentId: '77' * 16), 13);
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

  test('maxNewGroupMembers is below maxGroupMembers', () {
    expect(maxNewGroupMembers, lessThan(maxGroupMembers));
  });
}
