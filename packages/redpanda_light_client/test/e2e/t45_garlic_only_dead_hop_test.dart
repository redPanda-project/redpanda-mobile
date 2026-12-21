@Tags(['e2e'])
// @Retry(1), not 2 (T214): the time-bounded send loop makes a false failure
// negligible, so the retry only absorbs a setUp hiccup. A second retry would
// let one real defect take up to 3 x 10 min (tag timeout) of the 30-min
// serial CI e2e step and kill it instead of failing this test by name.
@Retry(1)
@Timeout(Duration(minutes: 10))
library;

import 'dart:async';
import 'dart:io';

import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/domain/channel.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';

import 'redpanda_node_launcher.dart';
import 'test_helpers.dart';

/// T45 + T41 acceptance, end to end against the reference JAR.
///
/// T45: a deposit is NEVER sent as a direct FlaschenpostPut anymore — every
/// send travels over garlic (command 142). T41: a garlic one-shot over a DEAD
/// relay hop is silently dropped, so the send path must survive it by
/// re-sending over FRESH hops until the message lands.
///
/// Topology (suite-private ports, T30): one isolated entry node that both
/// clients talk to, four relay candidates seeded with the entry address. THREE
/// relays stay alive; the FOURTH is started (so Alice learns it as a hop
/// candidate with its X25519 key over the peer exchange) and then STOPPED — a
/// provably dead hop, exactly the realnet 2026-07-18 situation. Alice's hop
/// selector picks 3 of the 4 candidates per attempt, so many attempts route
/// through the dead hop and are lost; the retry over fresh hops eventually
/// picks three live relays and Bob receives the message. Bob's OH lives on the
/// entry node; the final live relay forwards the deposit to it (MS02b).
void main() async {
  final jarAvailable = e2eJarAvailable();

  // Own range — this suite used to share ms06's ports, so a node
  // left bound by one wedged the other (TD120). Every e2e suite keeps a
  // disjoint range; `e2e_port_isolation_test.dart` pins that.
  const entryPort = 20660;
  const liveRelayPorts = [20661, 20662, 20663];
  const deadRelayPort = 20664;
  const entryAddress = '127.0.0.1:$entryPort';
  final liveRelayAddresses = liveRelayPorts.map((p) => '127.0.0.1:$p').toSet();
  const deadRelayAddress = '127.0.0.1:$deadRelayPort';
  // Alice may pick ANY of the four candidates (three live + one dead).
  final allRelayAddresses = {...liveRelayAddresses, deadRelayAddress};

  group('E2E T45/T41: garlic-only delivery survives a dead relay hop', () {
    final launchers = <RedPandaNodeLauncher>[];
    RedPandaNodeLauncher? deadRelay;
    late RedPandaLightClient alice;
    late RedPandaLightClient bob;

    setUp(() async {
      // Entry node first, isolated (T29 'none'); the relays are seeded with
      // the entry address (T30) so they connect at boot and inter-connect via
      // the periodic peer-list exchange.
      for (final port in [entryPort, ...liveRelayPorts]) {
        final launcher = RedPandaNodeLauncher(
          port: port,
          seeds: [if (port != entryPort) entryAddress],
        );
        launchers.add(launcher);
        await launcher.start();
      }
      // The soon-to-be-dead relay: start it so its identity + X25519 key reach
      // Alice through the peer exchange, then stop it mid-test.
      deadRelay = RedPandaNodeLauncher(
        port: deadRelayPort,
        seeds: [entryAddress],
      );
      await deadRelay!.start();

      Future<Socket> entryOnly(String host, int port) {
        if ('$host:$port' != entryAddress) {
          throw const SocketException('test client only dials the entry node');
        }
        return Socket.connect(host, port);
      }

      final aliceKeys = await KeyPair.generate();
      alice = RedPandaLightClient(
        selfNodeId: NodeId.fromPublicKey(aliceKeys),
        selfKeys: aliceKeys,
        seeds: [entryAddress],
        socketFactory: entryOnly,
        // Pin hop candidates to the four local relays so discovered
        // public-internet nodes never become hops in this test.
        hopCandidateFilter: (peer) => allRelayAddresses.contains(peer.address),
      );

      final bobKeys = await KeyPair.generate();
      bob = RedPandaLightClient(
        selfNodeId: NodeId.fromPublicKey(bobKeys),
        selfKeys: bobKeys,
        seeds: [entryAddress],
        socketFactory: entryOnly,
      );
    });

    tearDown(() async {
      // The nodes are stopped in `finally` (TD120): when setUp fails before
      // the clients exist (a node did not come up), `alice` is unassigned and
      // its disconnect throws. Without the `finally` the nodes already
      // started stayed bound, and the @Retry attempt then died with
      // `could not bound to port` on this suite's own ports.
      try {
        await alice.disconnect();
        await bob.disconnect();
        await Future.delayed(const Duration(seconds: 1));
      } finally {
        for (final launcher in launchers) {
          await launcher.stop();
        }
        launchers.clear();
        // deadRelay is normally stopped mid-test; stop again is a no-op safety.
        await deadRelay?.stop();
        deadRelay = null;
      }
    });

    test(
      'a dead garlic hop is survived by re-sending over fresh hops',
      () async {
        await alice.connect();
        expect(await waitForEncryption(alice), isTrue);
        await bob.connect();
        expect(await waitForEncryption(bob), isTrue);

        final channel = await Channel.generate('T45 Garlic-only');
        final bobOH = await bob.registerOutboundHandle(channelId: channel.id);
        alice.addChannelKeys(
          channel.id,
          channel.encryptionKey,
          counterpartOhId: bobOH.ohId,
          counterpartOhEndpoint: entryAddress,
          isChannelCreator: true,
        );
        bob.addChannelKeys(
          channel.id,
          channel.encryptionKey,
          isChannelCreator: false,
        );

        await waitForRelayCandidates(alice, allRelayAddresses, who: 'Alice');
        // Let the live relays mesh (30-second peer-list cycle) before any
        // send: until then a relay-to-relay hop can be dropped even on an
        // all-live path (T214, see waitForNodeMesh). Polled instead of the
        // former fixed 5 s, which did not cover the cycle.
        await waitForNodeMesh(launchers.sublist(1));

        // Kill one relay AFTER Alice learned it: from now on it is a dead hop
        // that the selector may still pick.
        await deadRelay!.stop();
        deadRelay = null;
        await Future.delayed(const Duration(seconds: 2));

        // Garlic delivery is fire-and-forget: re-send the SAME logical message
        // id until Bob's poll sees it. Every attempt picks fresh hops, so an
        // attempt that routed through the now-dead relay is repaired by a later
        // attempt that happens to pick three live relays (T41).
        const content = 'garlic-only survives a dead hop';
        String? messageId;
        final received = DeliveryCollector(bob);
        addTearDown(received.cancel);

        // T214: Alice picks 3 of the 4 candidates uniformly (no R-ACK, so no
        // node scoring), so an attempt avoids the dead hop with p = 1/4. The
        // former 12 attempts left 0.75^12 = 3.2 % of runs failing although
        // nothing was wrong. The loop is bounded by time, not by count, so a
        // real routing defect fails the named expectation below after
        // ~4.5 min instead of eating the serial CI e2e step: an attempt
        // (send + 6 s wait) took ~6.3 s over 30 runs under load, so 4 min
        // allow ~38 attempts and a false failure needs all of them to hit the
        // dead hop, 0.75^38 = 2e-5 (still 0.75^30 = 2e-4 at 8 s an attempt).
        // A late delivery of an earlier attempt is collected by a later wait.
        const sendBudget = Duration(minutes: 4);
        final sending = Stopwatch()..start();
        var attempts = 0;
        while (sending.elapsed < sendBudget) {
          attempts++;
          messageId = await alice.sendMessage(
            channel.id,
            content,
            messageId: messageId,
          );
          expect(
            alice.lastSendHopCount,
            greaterThan(0),
            reason:
                'the send must travel a garlic path, never a direct deposit',
          );
          await received.waitUntil(
            (m) => m.any((x) => x.content == content),
            timeout: const Duration(seconds: 6),
          );
          if (received.messages.any((x) => x.content == content)) break;
        }
        // The last attempt had only 6 s for three hops, the deposit and Bob's
        // poll: give it the former 12 s window once more (returns at once
        // when the message is already there).
        await received.waitUntil(
          (m) => m.any((x) => x.content == content),
          timeout: const Duration(seconds: 12),
        );
        print(
          'T45: $attempts send attempt(s) in '
          '${sending.elapsed.inSeconds} s (budget ${sendBudget.inSeconds} s)',
        );

        expect(
          received.messages.map((m) => m.content),
          contains(content),
          reason:
              'the garlic-routed message must reach Bob despite the dead hop',
        );
        expect(
          received.messages.firstWhere((m) => m.content == content).id,
          equals(messageId),
        );
      },
      skip: jarAvailable ? null : 'RedPanda JAR not found',
    );
  });
}
