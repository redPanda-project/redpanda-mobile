@Tags(['e2e'])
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
import 'package:redpanda_light_client/src/crypto/group_intents.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';

import '../helpers/memory_crypto_store.dart';
import '../helpers/protocol24_env.dart';
import 'redpanda_node_launcher.dart';
import 'test_helpers.dart';

/// A group with a second admin, end to end against the reference JAR: the
/// first admin makes a member admin, that one removes a member, the first
/// admin leaves, and the group goes on under the second one.
///
/// Members are wired at the LC API as in `ms08_group_chat_test.dart`, with
/// the same topology on ports of its own. What the app does with a state
/// update, this does by calling `retryPendingRotations` after it.
void main() async {
  final jarAvailable = e2eJarAvailable();

  const entryPort = 20630;
  const relayPorts = [20631, 20632, 20633];
  const entryAddress = '127.0.0.1:$entryPort';
  final relayAddresses = relayPorts.map((p) => '127.0.0.1:$p').toSet();

  group('E2E MS08: a group with two admins', () {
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

    test('made admin, removes a member, first admin leaves', () async {
      const names = ['Alice', 'Bob', 'Carol', 'Dave'];
      final people = <String, RedPandaLightClient>{
        for (final who in names) who: await newClient(),
      };
      for (final who in names) {
        await people[who]!.connect();
        expect(await waitForEncryption(people[who]!), isTrue, reason: who);
      }

      final groupId = HEX.encode(crypto.random.bytes(32));
      final identities = <String, CryptoKeyPair>{};
      final x25519s = <String, CryptoKeyPair>{};
      final ids = <String, String>{};
      for (final who in names) {
        identities[who] = await crypto.signatures.signer.generateKeyPair();
        x25519s[who] = await crypto.e2e.dh.generateKeyPair();
        ids[who] = HEX.encode(identities[who]!.publicKey.bytes);
      }
      final ohs = {
        for (final who in names)
          who: await people[who]!.registerOutboundHandle(channelId: groupId),
      };
      final sinceRegistration = Stopwatch()..start();
      final roster = [
        for (final who in names)
          GroupMemberInfo(
            memberIdHex: ids[who]!,
            displayName: who,
            ohId: ohs[who]!.ohId,
            ohEndpoint: entryAddress,
            x25519PubHex: HEX.encode(x25519s[who]!.publicKey.bytes),
            role: who == 'Alice'
                ? GroupMemberInfo.roleAdmin
                : GroupMemberInfo.roleMember,
          ),
      ];

      final states = <String, GroupStateUpdate>{};
      for (final who in names) {
        final subscription = people[who]!.stateUpdates
            .of<GroupStateUpdate>()
            .listen((u) => states[who] = u);
        addTearDown(subscription.cancel);
        people[who]!.registerGroup(
          GroupRegistration(
            groupId: groupId,
            label: 'two admins',
            isAdmin: who == 'Alice',
            myMemberIdHex: ids[who]!,
            mySignSeed: identities[who]!.privateKey.bytes,
            myX25519Priv: x25519s[who]!.privateKey.bytes,
            keyEpoch: 0,
            members: roster,
          ),
        );
      }
      for (final who in names) {
        await waitForRelayCandidates(people[who]!, relayAddresses, who: who);
      }
      await waitForOhAnnounce(sinceRegistration);

      /// Until [done], sending what is still to be sent every few seconds, as
      /// the app's periodic retry does.
      Future<void> until(String what, bool Function() done) async {
        final waited = Stopwatch()..start();
        var nextRetry = Duration.zero;
        while (!done() && waited.elapsed < const Duration(seconds: 90)) {
          if (waited.elapsed >= nextRetry) {
            nextRetry += const Duration(seconds: 6);
            for (final client in people.values) {
              try {
                await client.retryPendingRotations(groupId);
              } on GroupSendException catch (_) {
                // Still undeliverable.
              }
            }
          }
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        expect(done(), isTrue, reason: what);
      }

      /// The roles [who] has in force, by name.
      Map<String, bool> admins(String who) => {
        for (final m in states[who]?.members ?? const <GroupMemberInfo>[])
          m.displayName: m.isAdmin,
      };
      bool agree(List<String> who, Map<String, bool> expected) =>
          who.every((w) {
            final have = admins(w);
            return have.length == expected.length &&
                expected.entries.every((e) => have[e.key] == e.value);
          });

      Future<void> change(String who, GroupIntent intent) async {
        expect(
          await people[who]!.changeGroup(groupId, intent),
          anyOf(GroupChangeResult.done, GroupChangeResult.queued),
          reason: who,
        );
      }

      Future<void> read(String from, List<String> by, String text) async {
        final inboxes = [for (final who in by) DeliveryCollector(people[who]!)];
        for (final inbox in inboxes) {
          addTearDown(inbox.cancel);
        }
        String? id;
        bool all() => inboxes.every(
          (inbox) => inbox.messages.any((m) => m.body.text == text),
        );
        for (var attempt = 0; attempt < 6 && !all(); attempt++) {
          try {
            id = await people[from]!.sendMessage(
              groupId,
              MessageBody(text: text),
              messageId: id,
            );
          } on GroupSendException catch (e) {
            id = e.messageIdHex ?? id;
          }
          for (final inbox in inboxes) {
            await inbox.waitUntil(
              (m) => m.any((x) => x.body.text == text),
              timeout: const Duration(seconds: 12),
            );
          }
        }
        expect(all(), isTrue, reason: '$by must read $from: $text');
      }

      await people['Alice']!.rotateGroupKey(groupId, members: roster);
      await until(
        'everybody has the first key',
        () => names.skip(1).every((w) => (states[w]?.keyEpoch ?? 0) >= 1),
      );

      await change('Alice', GroupIntent.setAdmin(ids['Bob']!, true));
      await until(
        'everybody knows the second admin',
        () =>
            agree(names, {
              'Alice': true,
              'Bob': true,
              'Carol': false,
              'Dave': false,
            }) &&
            states['Bob']!.isAdmin,
      );

      await change('Bob', GroupIntent.remove(ids['Carol']!));
      await until(
        'the removal by the second admin holds',
        () =>
            agree(
              ['Alice', 'Bob', 'Dave'],
              {'Alice': true, 'Bob': true, 'Dave': false},
            ) &&
            (states['Carol']?.isOut ?? false),
      );
      await read('Alice', ['Bob', 'Dave'], 'without Carol');

      await change('Alice', const GroupIntent.leave());
      await until(
        'the first admin has left',
        () =>
            agree(['Bob', 'Dave'], {'Bob': true, 'Dave': false}) &&
            states['Alice']!.leftDone,
      );
      await read('Bob', ['Dave'], 'two are left');
      await read('Dave', ['Bob'], 'and both write');
    }, skip: jarAvailable ? null : 'RedPanda JAR not found');
  });
}
