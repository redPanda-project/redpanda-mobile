import 'dart:convert';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart' as fixnum;
import 'package:hex/hex.dart';
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/channel_message.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/group_control.dart';
import 'package:redpanda_light_client/src/crypto/group_crypto.dart';
import 'package:redpanda_light_client/src/crypto/oh_keypair.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:redpanda_light_client/src/domain/routing_ack.dart';
import 'package:redpanda_light_client/src/garlic/garlic_builder.dart';
import 'package:redpanda_light_client/src/generated/outbound.pb.dart'
    hide RoutingAck;
import 'package:redpanda_light_client/src/network/active_peer.dart';

import '../helpers/derived_registration.dart';
import '../helpers/scripted_node.dart';
import '../helpers/wait_for.dart';

const groupId =
    'a0a1a2a3a4a5a6a7a8a9aaabacadaeafb0b1b2b3b4b5b6b7b8b9babbbcbdbebf';

/// The node of the scripted network.
const node = 'node0:5000';

/// Identity and keys of one group member.
class Member {
  Member(this.sign, this.x25519, this.ohId);

  final CryptoKeyPair sign;
  final CryptoKeyPair x25519;

  /// The mailbox of an earlier app version the member list starts with.
  final List<int> ohId;

  String get id => HEX.encode(sign.publicKey.bytes);

  GroupMemberInfo info(int role, {List<int>? mailbox}) => GroupMemberInfo(
    memberIdHex: id,
    displayName: id.substring(0, 4),
    ohId: mailbox ?? ohId,
    ohEndpoint: node,
    x25519PubHex: HEX.encode(x25519.publicKey.bytes),
    role: role,
  );
}

/// A group of three in epoch 1: the client under test is [me], the other two
/// are played by the test.
class Fixture {
  Fixture(this.net, this.admin, this.bob, this.carol, this.me, this.secret);

  final ScriptedNetwork net;
  final Member admin, bob, carol, me;
  final List<int> secret;
  final List<GroupStateUpdate> states = [];

  /// The own mailbox of an earlier app version, restored like a persisted row.
  late final OHRegistration previous;

  RedPandaLightClient get client => net.client;

  List<GroupMemberInfo> get members => states.isEmpty
      ? [admin.info(0), bob.info(1), carol.info(1)]
      : states.last.members;

  GroupMemberInfo entry(Member m) =>
      members.firstWhere((i) => i.memberIdHex == m.id);

  List<Member> get others => [admin, bob, carol]..remove(me);

  /// The derived mailbox the client registered for the group.
  OHRegistration get own =>
      client.registeredOutboundHandles.firstWhere((oh) => oh.isDerived);

  static Future<Fixture> start({
    required bool asAdmin,
    bool withPrevious = true,
    int nodeCount = 1,
  }) async {
    final net = await ScriptedNetwork.start(nodeCount: nodeCount);
    addTearDown(net.client.disconnect);
    final people = <Member>[];
    for (var i = 0; i < 3; i++) {
      people.add(
        Member(
          await crypto.signatures.signer.generateKeyPair(),
          await crypto.e2e.dh.generateKeyPair(),
          List<int>.filled(20, 40 + i),
        ),
      );
    }
    final [admin, bob, carol] = people;
    final secret = crypto.random.bytes(32);
    final me = asAdmin ? admin : bob;
    final f = Fixture(net, admin, bob, carol, me, secret);
    f.client.stateUpdates.listen((u) {
      if (u is GroupStateUpdate) f.states.add(u);
    });
    f.previous = OHRegistration(
      ohId: me.ohId,
      keypair: await OHKeypair.generate(),
      expiresAtMs: DateTime.now()
          .add(const Duration(days: 3))
          .millisecondsSinceEpoch,
      channelId: groupId,
      serverEndpoint: node,
    );
    if (withPrevious) await f.client.restoreOutboundHandle(f.previous);
    final session = await f.peerSession();
    f.client.registerGroup(
      GroupRegistration(
        groupId: groupId,
        label: 'T234',
        isAdmin: asAdmin,
        myMemberIdHex: me.id,
        mySignSeed: me.sign.privateKey.bytes,
        myX25519Priv: me.x25519.privateKey.bytes,
        keyEpoch: 1,
        members: f.members,
        cryptoStateJson: session.toJson(),
      ),
    );
    return f;
  }

  /// A session in epoch 1, as another member holds it.
  Future<GroupCryptoSession> peerSession() async {
    final session = GroupCryptoSession.empty(groupId);
    await session.installEpoch(1, secret, [admin.id, bob.id, carol.id]);
    return session;
  }

  /// One sweep, [after] the previous one (a minute at the least).
  Future<void> sweep({Duration after = const Duration(minutes: 2)}) async {
    net.clockOffset += after;
    await client.sweepOhRedundancy();
    // The sweep awaits its requests and deposits; this lets the answers in.
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }

  /// The deposits whose envelope has [version], in the order sent. Waits for
  /// [atLeast] of them, for those the client sends on its own.
  Future<List<PeeledPacket>> deposits(int version, {int atLeast = 0}) async {
    final watch = Stopwatch()..start();
    while (true) {
      final found = [
        for (final p in await net.peeled())
          if (p.payload.isNotEmpty && p.payload.first == version) p,
      ];
      if (found.length >= atLeast ||
          watch.elapsed > const Duration(seconds: 15)) {
        return found;
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  Future<List<PeeledPacket>> notices({int atLeast = 0}) =>
      deposits(GroupCryptoSession.versionGroupMessage, atLeast: atLeast);

  Future<List<PeeledPacket>> boxes() =>
      deposits(GroupCryptoSession.versionSealedControl);

  Future<void> deliver(List<int> payload, {List<int>? sessionTag}) async {
    final item = MailItem()
      ..payload = payload
      ..receivedAtMs = fixnum.Int64(DateTime.now().millisecondsSinceEpoch);
    if (sessionTag != null) item.sessionTag = sessionTag;
    final into = client.registeredOutboundHandles.lastWhere(
      (oh) => oh.channelId == groupId,
    );
    final node = net.nodes.firstWhere((n) => n.endpoint == into.serverEndpoint);
    node.mailbox.add(item);
    await client.fetchMessages(into);
    await waitFor(() => node.mailbox.isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }

  /// The R-ACK "stored" for [deposit].
  Future<void> confirm(PeeledPacket deposit) => deliver(
    const RoutingAck(timestampMs: 1, status: 0).encode(),
    sessionTag: deposit.ackTag!,
  );

  /// A mailbox update of [sender], as its client encrypts it.
  Future<Uint8List> noticeOf(
    Member sender,
    List<int> ohId, {
    GroupCryptoSession? session,
    String endpoint = node,
  }) async => (session ?? await peerSession()).encrypt(
    ChannelMessage(
      messageId: crypto.random.bytes(16),
      timestampMs: 1,
      content: '',
      groupControl: GroupControl.mailbox(
        MemberMailboxUpdate(ohId: ohId, ohEndpoint: endpoint),
      ).encode(),
    ).encode(),
    myMemberIdHex: sender.id,
    mySignSeed: sender.sign.privateKey.bytes,
  );

  /// The mailbox [deposit] names, read with [session].
  Future<MemberMailboxUpdate> read(
    PeeledPacket deposit, {
    GroupCryptoSession? session,
  }) async {
    final seen = await (session ?? await peerSession()).decrypt(
      deposit.payload,
    );
    expect(seen.senderMemberIdHex, me.id);
    return GroupControl.decode(
      ChannelMessage.decode(seen.plaintext).groupControl!,
    ).mailboxUpdate!;
  }

  /// A rotation of the admin to [epoch], sealed for [me].
  Future<Uint8List> rotation(int epoch, List<GroupMemberInfo> list) async {
    final control = GroupControl.rotation(
      KeyRotation(
        groupSecret: crypto.random.bytes(32),
        keyEpoch: epoch,
        members: list,
        groupName: 'T234',
      ),
    ).encode();
    final signer = crypto.signatures.signer;
    final signature = await signer.sign(
      signer.privateKeyFromBytes(admin.sign.privateKey.bytes),
      [...utf8.encode(groupId), ...control],
    );
    final length = ByteData(4)..setUint32(0, control.length);
    return GroupCryptoSession.seal(
      [...length.buffer.asUint8List(), ...control, ...signature],
      memberX25519Pub: me.x25519.publicKey.bytes,
      groupId: groupId,
    );
  }
}

List<int> fill(int byte) => List<int>.filled(20, byte);

void main() {
  setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
  tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

  group('the control', () {
    Uint8List encoded(List<int> ohId, String endpoint) => GroupControl.mailbox(
      MemberMailboxUpdate(ohId: ohId, ohEndpoint: endpoint),
    ).encode();

    test('round-trips and checks its fields', () {
      for (final endpoint in [
        node,
        '127.0.0.1:65535',
        '[2001:db8::1]:59558',
        '[ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff]:65535',
        '${'a' * 45}:1',
      ]) {
        final decoded = GroupControl.decode(
          encoded(fill(1), endpoint),
        ).mailboxUpdate!;
        expect(decoded.ohId, fill(1));
        expect(decoded.ohEndpoint, endpoint);
      }
      expect(
        () => GroupControl.decode(encoded(List.filled(19, 1), node)),
        throwsFormatException,
      );
      for (final endpoint in [
        '',
        'host',
        'host:',
        ':5000',
        'host:0',
        'host:65536',
        'host:50x',
        'a b:5000',
        '2001:db8::1:5000',
        '[nothing]:5000',
        '[127.0.0.1]:5000',
        '${'a' * 46}:1',
      ]) {
        expect(
          () => GroupControl.decode(encoded(fill(1), endpoint)),
          throwsFormatException,
          reason: endpoint,
        );
      }
    });

    // What a build without field 3 sees: a control with no known action,
    // which it logs and drops like any other malformed control.
    test('a control with an action a build does not know is dropped', () {
      expect(
        () => GroupControl.decode([0x7a, 0x02, 0x08, 0x01]),
        throwsFormatException,
      );
    });
  });

  group('the sweep', () {
    test('gives a group a derived mailbox and keeps the old one', () async {
      final f = await Fixture.start(asAdmin: false);
      final sets = <OwnOhSetUpdate>[];
      f.client.stateUpdates.listen((u) {
        if (u is OwnOhSetUpdate) sets.add(u);
      });
      await f.sweep();

      final own = f.client.registeredOutboundHandles;
      expect(own.where((oh) => oh.isDerived), hasLength(1));
      expect(own, contains(f.previous));
      expect(sets, hasLength(1));
      expect(sets.single.handles, hasLength(2));
      await f.sweep();
      expect(f.net.registrationCount, 1);
    });

    test('a group without any mailbox gets one on the second sweep', () async {
      final f = await Fixture.start(asAdmin: false, withPrevious: false);
      // The poll loop has run the first one itself, or this does.
      await f.client.sweepOhRedundancy();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(f.net.registrationCount, 0);
      await f.sweep();
      expect(f.net.registrationCount, 1);
    });

    Future<(Fixture, OHRegistration)> expiredOn(String endpoint) async {
      final f = await Fixture.start(asAdmin: false);
      final expired = await derivedRegistration(
        channelId: groupId,
        serverEndpoint: endpoint,
        lifetime: const Duration(hours: -1),
      );
      await f.client.restoreOutboundHandle(expired);
      await f.sweep();
      return (f, expired);
    }

    test('an expired mailbox on a live host is renewed, and none is '
        'added', () async {
      final (f, expired) = await expiredOn(node);
      expect(f.net.nodes.single.registrations.single.ohId, expired.ohId);
      expect(f.own.ohId, expired.ohId);
    });

    test('an expired mailbox on a dead host is removed and replaced after the '
        'grace period', () async {
      final (f, expired) = await expiredOn('gone:1');
      expect(f.client.registeredOutboundHandles, contains(expired));
      expect(f.net.registrationCount, 0);

      f.net.elapsedOffset += const Duration(minutes: 11);
      await f.sweep();
      final derived = f.client.registeredOutboundHandles.where(
        (oh) => oh.isDerived,
      );
      expect(derived.single.ohId, isNot(expired.ohId));
      expect(derived.single.serverEndpoint, node);
      expect(f.net.registrationCount, 1);
    });

    test('an expired mailbox on a dead host stays while no other node takes '
        'one', () async {
      final (f, expired) = await expiredOn('gone:1');
      f.net.nodes.single.registerStatus = Status.INVALID_TIMESTAMP;
      f.net.elapsedOffset += const Duration(minutes: 11);
      await f.sweep();
      expect(f.net.registrationCount, 1);
      expect(f.client.registeredOutboundHandles.where((oh) => oh.isDerived), [
        expired,
      ]);
    });

    test('a mailbox expired already at restore, on a dead host, is replaced '
        'after a minute', () async {
      final (f, expired) = await expiredOn('gone:1');
      expect(f.client.registeredOutboundHandles, contains(expired));
      await f.sweep();
      f.net.elapsedOffset += const Duration(minutes: 2);
      await f.sweep();
      final derived = f.client.registeredOutboundHandles.where(
        (oh) => oh.isDerived,
      );
      expect(derived.single.ohId, isNot(expired.ohId));
      expect(derived.single.serverEndpoint, node);
    });

    test('a mailbox expired already at restore stays while its host refuses '
        'it', () async {
      final f = await Fixture.start(asAdmin: false, nodeCount: 2);
      final expired = await derivedRegistration(
        channelId: groupId,
        serverEndpoint: node,
        lifetime: const Duration(hours: -1),
      );
      await f.client.restoreOutboundHandle(expired);
      f.net.nodes.first.registerStatus = Status.RATE_LIMIT;
      for (var i = 0; i < 3; i++) {
        f.net.elapsedOffset += const Duration(minutes: 2);
        await f.sweep();
      }
      expect(
        f.client.registeredOutboundHandles.where((oh) => oh.isDerived),
        contains(expired),
      );
    });

    test('does not ask a refusing node again in the same pass when the clock '
        'steps back', () async {
      final f = await Fixture.start(asAdmin: false);
      final only = f.net.nodes.single..registerStatus = Status.BAD_REQUEST;
      only.onRegistration = () {
        f.net.clockOffset -= const Duration(hours: 1);
        // Ends a loop that would not end by itself.
        if (only.registrations.length > 3) only.registerStatus = Status.OK;
      };
      await f.sweep();
      expect(only.registrations, hasLength(1));
    });

    for (final status in [Status.RATE_LIMIT, Status.INVALID_TIMESTAMP]) {
      final accepted = status == Status.RATE_LIMIT;
      test('an expired mailbox refused with $status for an hour '
          '${accepted ? 'is replaced once by another node' : 'stays when all '
                    'refuse'}', () async {
        final f = await Fixture.start(asAdmin: false, nodeCount: 2);
        final expired = await derivedRegistration(
          channelId: groupId,
          serverEndpoint: node,
          lifetime: const Duration(hours: -1),
        );
        await f.client.restoreOutboundHandle(expired);
        final host = f.net.nodes.first..registerStatus = status;
        final other = f.net.nodes.last;
        if (!accepted) other.registerStatus = status;
        await f.sweep();
        await f.sweep(after: const Duration(minutes: 59));
        f.net.elapsedOffset += const Duration(minutes: 59);
        await f.sweep();
        expect(other.registrations, isEmpty);

        f.net.elapsedOffset += const Duration(minutes: 2);
        await f.sweep();
        await f.sweep();
        final derived = f.client.registeredOutboundHandles.where(
          (oh) => oh.isDerived,
        );
        if (accepted) {
          expect(derived.single.ohId, isNot(expired.ohId));
          expect(derived.single.serverEndpoint, other.endpoint);
          expect(other.registrations, hasLength(1));
        } else {
          expect(derived, [expired]);
        }
        expect(host.registrations, isNotEmpty);
      });
    }

    test(
      'an expired mailbox whose host answers NOT_FOUND to fetches and nothing '
      'to the renewal is replaced after an hour',
      () async {
        final f = await Fixture.start(asAdmin: false, nodeCount: 2);
        final expired = await derivedRegistration(
          channelId: groupId,
          serverEndpoint: node,
          lifetime: const Duration(hours: -1),
        );
        await f.client.restoreOutboundHandle(expired);
        f.net.nodes.first
          ..fetchStatus = Status.NOT_FOUND
          ..answersRegistration = false;
        final other = f.net.nodes.last;
        for (final minutes in [0, 59]) {
          f.net.elapsedOffset += Duration(minutes: minutes);
          await f.client.fetchMessages(expired);
          await f.sweep();
        }
        expect(other.registrations, isEmpty);
        expect(f.client.registeredOutboundHandles, contains(expired));

        f.net.elapsedOffset += const Duration(minutes: 2);
        await f.client.fetchMessages(expired);
        await f.sweep();
        final derived = f.client.registeredOutboundHandles.where(
          (oh) => oh.isDerived,
        );
        expect(derived.single.ohId, isNot(expired.ohId));
        expect(derived.single.serverEndpoint, other.endpoint);
        expect(other.registrations, hasLength(1));
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test('passes a refusing node over for the next one', () async {
      final f = await Fixture.start(asAdmin: false, nodeCount: 2);
      f.net.nodes.first.registerStatus = Status.BAD_REQUEST;
      f.net.nodes.last.registerStatus = Status.BAD_REQUEST;
      await f.sweep();
      // Each was asked once.
      expect(f.net.nodes.map((n) => n.registrations.length), [1, 1]);

      f.net.nodes.last.registerStatus = Status.OK;
      await f.sweep();
      expect(
        f.client.registeredOutboundHandles.where((oh) => oh.isDerived),
        hasLength(1),
      );
    });
  });

  group('the announcement', () {
    for (final asAdmin in [false, true]) {
      test('of ${asAdmin ? 'the admin' : 'a member'} goes to the others, '
          'repeats the same ciphertext to the unconfirmed ones and switches '
          'the entry once all have it', () async {
        final f = await Fixture.start(asAdmin: asAdmin);
        await f.sweep();

        var sent = await f.notices();
        expect(sent.map((p) => p.ohId).toSet(), {
          for (final other in f.others) Uint8List.fromList(other.ohId),
        });
        expect(sent, hasLength(2));
        // The path ends at the host of the member's mailbox.
        for (final p in sent) {
          expect(p.route.last, HEX.encode(f.net.nodes.single.hop.nodeId));
          expect(p.cmd, GarlicBuilder.cmdDeliverAcked);
        }
        expect((await f.read(sent.first)).ohId, f.own.ohId);
        expect(f.entry(f.me).ohId, f.me.ohId);
        // No key rotation comes with it.
        expect(await f.boxes(), isEmpty);
        expect(f.states.last.keyEpoch, 1);

        final confirmed = sent.first.ohId;
        await f.confirm(sent.first);
        expect(f.entry(f.me).ohId, f.me.ohId);

        await f.sweep();
        sent = await f.notices();
        expect(sent, hasLength(3));
        expect(sent.last.ohId, isNot(confirmed));
        expect(sent.last.payload, sent.first.payload);

        await f.confirm(sent.last);
        expect(f.entry(f.me).ohId, f.own.ohId);
        expect(f.entry(f.me).ohEndpoint, node);
        await f.sweep();
        expect(await f.notices(), hasLength(3));
      });
    }

    test('is repeated after 1, 2, 4 ... 30 minutes', () async {
      final f = await Fixture.start(asAdmin: false);
      await f.sweep();
      var sent = (await f.notices()).length;
      // Peeling every packet on every sweep is slow: look only after one left.
      int packets() => f.net.nodes.fold(0, (sum, n) => sum + n.garlic.length);
      var seen = packets();
      final pauses = <int>[];
      var minutes = 0;
      while (pauses.length < 7) {
        await f.sweep(after: const Duration(seconds: 61));
        minutes++;
        if (packets() == seen) continue;
        seen = packets();
        final now = (await f.notices()).length;
        if (now > sent) {
          pauses.add(minutes);
          minutes = 0;
          sent = now;
        }
      }
      expect(pauses, [1, 2, 4, 8, 16, 30, 30]);
    });

    test('starts again after a rotation that names the old mailbox', () async {
      final f = await Fixture.start(asAdmin: false);
      await f.sweep();
      for (final p in await f.notices()) {
        await f.confirm(p);
      }
      expect(f.entry(f.me).ohId, f.own.ohId);

      await f.deliver(
        await f.rotation(2, [f.admin.info(0), f.bob.info(1), f.carol.info(1)]),
      );
      expect(f.entry(f.me).ohId, f.me.ohId);

      await f.sweep();
      final sent = await f.notices();
      expect(sent, hasLength(4));
      expect(sent[2].payload, isNot(sent[0].payload));
    });
  });

  for (final asAdmin in [false, true]) {
    test('a confirmation from before ${asAdmin ? 'an own' : 'a received'} '
        'rotation does not switch the own entry', () async {
      final f = await Fixture.start(asAdmin: asAdmin);
      await f.sweep();
      final sent = await f.notices();
      final stays = asAdmin ? f.bob : f.admin;
      PeeledPacket to(Member member) =>
          sent.firstWhere((p) => HEX.encode(p.ohId) == HEX.encode(member.ohId));
      await f.confirm(to(f.carol));

      // Carol is removed, the own entry goes out as it was.
      final list = [f.admin.info(0), f.bob.info(1)];
      if (asAdmin) {
        await f.client.rotateGroupKey(groupId, members: list);
      } else {
        await f.deliver(await f.rotation(2, list));
      }
      await f.confirm(to(stays));
      expect(f.entry(f.me).ohId, f.me.ohId);

      await f.sweep();
      expect(await f.notices(), hasLength(sent.length + 1));
    });
  }

  group('a receiver', () {
    test('replaces the mailbox of the sender only and answers a changed one '
        'once, to that member', () async {
      final f = await Fixture.start(asAdmin: false);
      await f.sweep();
      final announced = await f.notices();
      await f.deliver(await f.noticeOf(f.carol, fill(9)));

      expect(f.entry(f.carol).ohId, fill(9));
      expect(f.entry(f.admin).ohId, f.admin.ohId);
      expect(f.entry(f.me).ohId, f.me.ohId);
      var sent = await f.notices(atLeast: announced.length + 1);
      expect(sent, hasLength(announced.length + 1));
      expect(sent.last.ohId, fill(9));
      expect((await f.read(sent.last)).ohId, f.own.ohId);
      // Not the ciphertext of before, which that side may have used up.
      expect(
        announced.map((p) => HEX.encode(p.payload)),
        isNot(contains(HEX.encode(sent.last.payload))),
      );

      // The same mailbox again changes nothing and is not answered.
      final session = await f.peerSession();
      await session.encrypt(
        [0],
        myMemberIdHex: f.carol.id,
        mySignSeed: f.carol.sign.privateKey.bytes,
      );
      await f.deliver(await f.noticeOf(f.carol, fill(9), session: session));
      sent = await f.notices();
      expect(sent, hasLength(announced.length + 1));
    });

    test('without a derived mailbox of its own does not answer', () async {
      final f = await Fixture.start(asAdmin: false);
      await f.deliver(await f.noticeOf(f.carol, fill(9)));
      expect(f.entry(f.carol).ohId, fill(9));
      expect(await f.notices(), isEmpty);
    });

    test('drops an update the sender sent before the one applied', () async {
      final f = await Fixture.start(asAdmin: false);
      final session = await f.peerSession();
      final first = await f.noticeOf(f.carol, fill(8), session: session);
      final second = await f.noticeOf(f.carol, fill(9), session: session);
      await f.deliver(second);
      await f.deliver(first);
      expect(f.entry(f.carol).ohId, fill(9));
    });

    test('drops a broken endpoint', () async {
      final f = await Fixture.start(asAdmin: false);
      await f.deliver(
        await f.noticeOf(f.carol, fill(9), endpoint: '${'a' * 80}:5000'),
      );
      expect(f.entry(f.carol).ohId, f.carol.ohId);
      expect(f.entry(f.carol).ohEndpoint, node);
    });

    test('takes the list of a rotation as it is', () async {
      final f = await Fixture.start(asAdmin: false);
      await f.deliver(await f.noticeOf(f.carol, fill(9)));
      await f.deliver(
        await f.rotation(2, [f.admin.info(0), f.bob.info(1), f.carol.info(1)]),
      );
      expect(f.states.last.keyEpoch, 2);
      expect(f.entry(f.carol).ohId, f.carol.ohId);
    });

    test('drops the update of a sender that is not in the list', () async {
      final f = await Fixture.start(asAdmin: false);
      await f.deliver(await f.rotation(2, [f.admin.info(0), f.bob.info(1)]));
      final before = f.members;
      // Carol's chain of epoch 1 is still readable.
      await f.deliver(await f.noticeOf(f.carol, fill(9)));
      expect(f.members, before);
    });
  });

  group('a rotation of the admin', () {
    test('keeps its pending boxes over the receipt of an '
        'announcement', () async {
      final f = await Fixture.start(asAdmin: true);
      await f.client.rotateGroupKey(groupId, members: f.members);
      await f.sweep();
      final notice = (await f.notices()).first;
      expect(f.states.last.pendingRotations, hasLength(2));
      await f.confirm(notice);
      expect(f.states.last.pendingRotations, hasLength(2));
    });

    /// The member list of the box sealed for [member].
    Future<List<GroupMemberInfo>> listFor(Member member, List<int> box) async {
      final signed = await GroupCryptoSession.unseal(
        box,
        myX25519Priv: member.x25519.privateKey.bytes,
        groupId: groupId,
      );
      final length = ByteData.sublistView(signed, 0, 4).getUint32(0);
      return GroupControl.decode(
        signed.sublist(4, 4 + length),
      ).keyRotation!.members;
    }

    test('keeps the newest known mailbox of a member against the list '
        'passed in', () async {
      final f = await Fixture.start(asAdmin: true);
      final before = f.members;
      await f.deliver(await f.noticeOf(f.carol, fill(9)));
      await f.client.rotateGroupKey(groupId, members: before);
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(f.states.last.keyEpoch, 2);
      expect(f.entry(f.carol).ohId, fill(9));
      final boxes = await f.boxes();
      expect(boxes.map((p) => HEX.encode(p.ohId)).toSet(), {
        HEX.encode(f.bob.ohId),
        HEX.encode(fill(9)),
      });
      final forBob = boxes.firstWhere(
        (p) => HEX.encode(p.ohId) == HEX.encode(f.bob.ohId),
      );
      final sent = await listFor(f.bob, forBob.payload);
      expect(sent.firstWhere((m) => m.memberIdHex == f.carol.id).ohId, fill(9));
    });

    test('keeps a mailbox update that arrives while sealing', () async {
      final f = await Fixture.start(asAdmin: true);
      f.client.rotationSealedForTesting = () async =>
          f.deliver(await f.noticeOf(f.carol, fill(9)));
      await f.client.rotateGroupKey(groupId, members: f.members);
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(f.states.last.keyEpoch, 2);
      expect(f.entry(f.carol).ohId, fill(9));
      expect(
        (await f.boxes()).map((p) => HEX.encode(p.ohId)),
        contains(HEX.encode(fill(9))),
      );
    });

    test('announces the own mailbox again if the last confirmation arrives '
        'while sealing', () async {
      final f = await Fixture.start(asAdmin: true);
      await f.sweep();
      final sent = await f.notices();
      await f.confirm(sent.first);
      f.client.rotationSealedForTesting = () => f.confirm(sent.last);
      await f.client.rotateGroupKey(groupId, members: f.members);
      expect(f.entry(f.me).ohId, f.me.ohId);

      await f.sweep();
      expect(await f.notices(), hasLength(sent.length + 2));
    });

    test('leaves an over-long endpoint out', () async {
      final f = await Fixture.start(asAdmin: true);
      // A newcomer: of a known member the known mailbox is taken.
      final dave = Member(
        await crypto.signatures.signer.generateKeyPair(),
        await crypto.e2e.dh.generateKeyPair(),
        fill(43),
      );
      await f.client.rotateGroupKey(
        groupId,
        members: [
          f.admin.info(0),
          GroupMemberInfo(
            memberIdHex: dave.id,
            displayName: 'd',
            ohId: dave.ohId,
            ohEndpoint: '${'a' * 1482}:5000',
            x25519PubHex: HEX.encode(dave.x25519.publicKey.bytes),
            role: 1,
          ),
          f.carol.info(1),
        ],
      );
      expect(f.entry(dave).ohEndpoint, isNull);
      expect(f.entry(dave).ohId, dave.ohId);
      expect(f.entry(f.carol).ohEndpoint, node);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      // One box each, and the notice to who is no longer listed.
      expect(await f.boxes(), hasLength(3));
    });
  });

  test('the persisted derived mailbox is not registered twice', () async {
    final f = await Fixture.start(asAdmin: false);
    await f.client.restoreOutboundHandle(
      await derivedRegistration(channelId: groupId, serverEndpoint: node),
    );
    await f.sweep();
    expect(f.net.registrationCount, 0);
    expect(await f.notices(), hasLength(2));
  });
}
