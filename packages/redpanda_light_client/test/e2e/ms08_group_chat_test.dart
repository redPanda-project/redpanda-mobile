@Tags(['e2e', 'pr'])
@Retry(2)
@Timeout(Duration(minutes: 10))
library;

import 'package:redpanda_light_client/src/domain/message_body.dart';
import 'dart:async';
import 'dart:io';

import 'package:hex/hex.dart';
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/domain/decrypted_message.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';
import 'package:redpanda_light_client/src/domain/routing_ack.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';

import '../helpers/memory_crypto_store.dart';
import '../helpers/protocol24_env.dart';
import 'redpanda_node_launcher.dart';
import 'test_helpers.dart';

/// MS08 acceptance, end to end against the reference JAR:
///
/// A three-member group (Alice = admin, Bob, Carol), each member with an own
/// group OH on the entry node. Alice installs epoch 1 via sealed rotations
/// (envelope v6 over 3-hop garlic), Bob fans a group message out to both
/// other mailboxes (envelope v5, R-ACK per recipient), everyone reads it,
/// Channel-ACKs flow back as v5 broadcasts. Then Alice removes Carol
/// (epoch 2): Bob keeps reading, Carol's client buffers the unknown epoch
/// and never surfaces the message (Decisions 3/10/12).
///
/// The group join handshake over 1:1 channels (Decision 8) is app-layer
/// logic and covered by the app unit tests — this suite wires the members
/// directly at the LC API, which is exactly what the handshake produces.
///
/// Same topology as the MS04/MS05 E2E (T30, T238): suite-private ports — an
/// isolated entry node + three relays, all connected pairwise before the
/// clients start. No shared ports between suites, hence no topology lock.
void main() async {
  final jarAvailable = e2eJarAvailable();

  const entryPort = 20600;
  const relayPorts = [20601, 20602, 20603];
  const entryAddress = '127.0.0.1:$entryPort';
  final relayAddresses = relayPorts.map((p) => '127.0.0.1:$p').toSet();

  group('E2E MS08: group chat across 4 real nodes', () {
    final launchers = <RedPandaNodeLauncher>[];
    final clients = <RedPandaLightClient>[];
    setUp(() async {
      // Entry node first, isolated (T29 'none'); every relay is seeded
      // explicitly with the entry and the relays started before it (T30,
      // T238), so all pairs connect at boot — and nothing depends on the
      // JAR's built-in 127.0.0.1:59558 seed, so a foreign node on that
      // port can no longer contaminate the topology.
      final ports = [entryPort, ...relayPorts];
      for (var i = 0; i < ports.length; i++) {
        launchers.add(
          RedPandaNodeLauncher(
            port: ports[i],
            seeds: [for (final port in ports.take(i)) '127.0.0.1:$port'],
          ),
        );
      }
      await startNodes(launchers);
      await waitForNodeMesh(launchers);
    });

    tearDown(() async {
      // Stop the nodes in `finally`: if a disconnect throws, the started
      // nodes would otherwise leak into the next test or suite.
      try {
        for (final client in clients) {
          await client.disconnect();
        }
      } finally {
        clients.clear();
        await stopNodes(launchers);
        launchers.clear();
      }
    });

    Future<RedPandaLightClient> newClient() async {
      Future<Socket> entryOnly(String host, int port) {
        if ('$host:$port' != entryAddress) {
          throw const SocketException('test client only dials the entry node');
        }
        return Socket.connect(host, port);
      }

      final keys = await KeyPair.generate();
      final client = RedPandaLightClient(
        protocol24: testProtocol24,
        testRootJson: testRootJson,
        selfNodeId: NodeId.fromPublicKey(keys),
        selfKeys: keys,
        seeds: [entryAddress],
        socketFactory: entryOnly,
        hopCandidateFilter: (peer) => relayAddresses.contains(peer.address),
      );
      await useMemoryCryptoStore(client);
      clients.add(client);
      return client;
    }

    test('rotation, fan-out, per-member ACKs and member removal', () async {
      final alice = await newClient();
      final bob = await newClient();
      final carol = await newClient();

      for (final (client, who) in [
        (alice, 'Alice'),
        (bob, 'Bob'),
        (carol, 'Carol'),
      ]) {
        await client.connect();
        expect(await waitForEncryption(client), isTrue, reason: who);
      }

      final groupId = HEX.encode(crypto.random.bytes(32));

      // Member identities — in production generated during the 1:1 join
      // handshake (Decision 8); here wired directly at the LC API.
      final identities = <String, CryptoKeyPair>{};
      final x25519s = <String, CryptoKeyPair>{};
      final memberIds = <String, String>{};
      for (final who in ['Alice', 'Bob', 'Carol']) {
        final sign = await crypto.signatures.signer.generateKeyPair();
        identities[who] = sign;
        x25519s[who] = await crypto.e2e.dh.generateKeyPair();
        memberIds[who] = HEX.encode(sign.publicKey.bytes);
      }

      // One group OH per member (Decision 7), all on the entry node.
      final ohs = {
        'Alice': await alice.registerOutboundHandle(channelId: groupId),
        'Bob': await bob.registerOutboundHandle(channelId: groupId),
        'Carol': await carol.registerOutboundHandle(channelId: groupId),
      };
      final sinceRegistration = Stopwatch()..start();

      GroupMemberInfo member(String who, int role) => GroupMemberInfo(
        memberIdHex: memberIds[who]!,
        displayName: who,
        ohId: ohs[who]!.ohId,
        ohEndpoint: entryAddress,
        x25519PubHex: HEX.encode(x25519s[who]!.publicKey.bytes),
        role: role,
      );

      final fullRoster = [
        member('Alice', GroupMemberInfo.roleAdmin),
        member('Bob', GroupMemberInfo.roleMember),
        member('Carol', GroupMemberInfo.roleMember),
      ];

      void register(
        RedPandaLightClient client,
        String who, {
        required bool isAdmin,
      }) {
        client.registerGroup(
          GroupRegistration(
            groupId: groupId,
            label: 'MS08 Runde',
            isAdmin: isAdmin,
            myMemberIdHex: memberIds[who]!,
            mySignSeed: identities[who]!.privateKey.bytes,
            myX25519Priv: x25519s[who]!.privateKey.bytes,
            keyEpoch: 0,
            members: fullRoster,
          ),
        );
      }

      register(alice, 'Alice', isAdmin: true);
      register(bob, 'Bob', isAdmin: false);
      register(carol, 'Carol', isAdmin: false);

      for (final (client, who) in [
        (alice, 'Alice'),
        (bob, 'Bob'),
        (carol, 'Carol'),
      ]) {
        await waitForRelayCandidates(client, relayAddresses, who: who);
      }
      await waitForOhAnnounce(sinceRegistration);

      // Track epoch installs via the group state stream.
      final epochs = <String, int>{'Bob': 0, 'Carol': 0};
      final stateSubs = [
        bob.stateUpdates.of<GroupStateUpdate>().listen(
          (u) => epochs['Bob'] = u.keyEpoch,
        ),
        carol.stateUpdates.of<GroupStateUpdate>().listen(
          (u) => epochs['Carol'] = u.keyEpoch,
        ),
      ];

      // ── Step 1: Alice installs epoch 1 — sealed rotations via garlic. ──
      await alice.rotateGroupKey(groupId, members: fullRoster);

      // Each client's poll loop (Connection-Notify auto-fetch, T38) fetches
      // its group OH and installs epochs from the sealed rotation boxes; the
      // groupStateUpdates stream reports the installed epoch. No explicit
      // fetchMessages() is needed.
      Future<void> waitForEpoch(
        RedPandaLightClient client,
        String who,
        int epoch,
      ) async {
        const retryEvery = Duration(seconds: 6);
        var nextRetry = retryEvery;
        final waited = Stopwatch()..start();
        while (epochs[who]! < epoch &&
            waited.elapsed < const Duration(seconds: 60)) {
          // A box lost in the garlic network stays pending until its R-ACK
          // arrives; re-send it like the app's periodic retry does (Alice's
          // poll consumes the confirmations).
          if (waited.elapsed >= nextRetry) {
            nextRetry += retryEvery;
            try {
              await alice.retryPendingRotations(groupId);
            } on GroupSendException catch (_) {
              // Still undeliverable — keep polling.
            }
          }
          await Future.delayed(const Duration(milliseconds: 100));
        }
        expect(
          epochs[who],
          greaterThanOrEqualTo(epoch),
          reason: '$who must install epoch $epoch from the sealed rotation',
        );
      }

      await waitForEpoch(bob, 'Bob', 1);
      await waitForEpoch(carol, 'Carol', 1);

      // ── Step 2: Bob fans out a group message; both others read it. ─────
      final bobAcks = <RoutingAckUpdate>[];
      final bobChannelAcks = <ChannelAckUpdate>[];
      final ackSub = bob.stateUpdates.of<RoutingAckUpdate>().listen(
        bobAcks.add,
      );
      final channelAckSub = bob.stateUpdates.of<ChannelAckUpdate>().listen(
        bobChannelAcks.add,
      );

      bool hasContent(List<DecryptedMessage> m, String c) =>
          m.any((x) => x.body.text == c);

      // Deliveries are observed on the production path (each client's poll
      // loop decrypts group items and publishes them on incomingMessages).
      // Collectors start before Bob fans the message out.
      const hello = 'Hallo Runde — von Bob!';
      String? helloId;
      final aliceInbox = DeliveryCollector(alice);
      final carolInbox = DeliveryCollector(carol);
      addTearDown(aliceInbox.cancel);
      addTearDown(carolInbox.cancel);

      for (
        var attempt = 0;
        attempt < 6 &&
            !(hasContent(aliceInbox.messages, hello) &&
                hasContent(carolInbox.messages, hello));
        attempt++
      ) {
        try {
          helloId = await bob.sendMessage(
            groupId,
            MessageBody(text: hello),
            messageId: helloId,
          );
        } on GroupSendException catch (e) {
          // Partial fan-out: keep the id and retry (dedup at receivers).
          helloId = e.messageIdHex ?? helloId;
        }
        await Future.wait([
          aliceInbox.waitUntil(
            (m) => hasContent(m, hello),
            timeout: const Duration(seconds: 12),
          ),
          carolInbox.waitUntil(
            (m) => hasContent(m, hello),
            timeout: const Duration(seconds: 12),
          ),
        ]);
      }

      expect(aliceInbox.messages.map((m) => m.body.text), contains(hello));
      expect(carolInbox.messages.map((m) => m.body.text), contains(hello));
      // Sender authenticity: both receivers attribute the message to Bob.
      expect(
        aliceInbox.messages.map((m) => m.senderMemberIdHex),
        contains(memberIds['Bob']),
      );
      expect(
        carolInbox.messages.map((m) => m.senderMemberIdHex),
        contains(memberIds['Bob']),
      );

      // ── Step 3: Bob's per-member feedback arrives in his mailbox; his
      // poll fetches and correlates the R-ACKs and Channel-ACKs. ─────────
      Iterable<RoutingAckUpdate> storedAcks() => bobAcks.where(
        (a) =>
            !a.timedOut &&
            a.messageIdHex == helloId &&
            a.status == RoutingAck.statusStored,
      );
      Iterable<ChannelAckUpdate> memberChannelAcks() => bobChannelAcks.where(
        (a) => a.messageIdHex == helloId && a.memberIdHex != null,
      );
      // Wait for exactly what the expectations below ask for.
      final ackDeadline = DateTime.now().add(const Duration(seconds: 40));
      while ((!storedAcks().any((a) => a.memberIdHex != null) ||
              memberChannelAcks().isEmpty) &&
          DateTime.now().isBefore(ackDeadline)) {
        await Future.delayed(const Duration(milliseconds: 100));
      }
      expect(
        storedAcks(),
        isNotEmpty,
        reason: 'Bob must receive at least one per-member R-ACK',
      );
      expect(
        storedAcks().map((a) => a.memberIdHex).whereType<String>(),
        isNotEmpty,
        reason: 'group R-ACKs carry the targeted member id',
      );
      expect(
        memberChannelAcks(),
        isNotEmpty,
        reason: 'receivers auto-send v5 Channel-ACKs with their member id',
      );

      // ── Step 4: Alice removes Carol (epoch 2); Carol reads nothing new. ─
      final remaining = [
        member('Alice', GroupMemberInfo.roleAdmin),
        member('Bob', GroupMemberInfo.roleMember),
      ];
      await alice.rotateGroupKey(groupId, members: remaining);
      await waitForEpoch(bob, 'Bob', 2);

      const secret = 'Nur noch für Bob.';
      String? secretId;
      final bobInbox = DeliveryCollector(bob);
      addTearDown(bobInbox.cancel);
      for (
        var attempt = 0;
        attempt < 6 && !hasContent(bobInbox.messages, secret);
        attempt++
      ) {
        try {
          secretId = await alice.sendMessage(
            groupId,
            MessageBody(text: secret),
            messageId: secretId,
          );
        } on GroupSendException catch (e) {
          secretId = e.messageIdHex ?? secretId;
        }
        await bobInbox.waitUntil(
          (m) => hasContent(m, secret),
          timeout: const Duration(seconds: 12),
        );
      }
      expect(bobInbox.messages.map((m) => m.body.text), contains(secret));

      // Carol was removed and still holds only epoch 1 — the secret is never
      // deposited to her and anything she polls stays undecryptable, so her
      // continuously-listening collector must never surface it.
      // A fixed window on purpose: it shows that something does NOT happen,
      // so there is no event to wait for.
      await Future.delayed(const Duration(seconds: 3));
      expect(
        carolInbox.messages.map((m) => m.body.text),
        isNot(contains(secret)),
      );
      expect(epochs['Carol'], 1);

      await ackSub.cancel();
      await channelAckSub.cancel();
      for (final sub in stateSubs) {
        await sub.cancel();
      }
    }, skip: jarAvailable ? null : 'RedPanda JAR not found');
  });
}
