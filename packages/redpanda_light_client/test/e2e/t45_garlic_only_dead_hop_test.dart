@Tags(['e2e'])
// @Retry(1), not 2 (T214): the time-bounded send loop makes a false failure
// negligible, so the retry only absorbs a setUp hiccup. A second retry would
// let a defect that hits only this suite take up to 3 x 10 min (tag timeout)
// of the 30-min serial CI e2e step and kill it instead of failing this test
// by name; a general routing defect overruns the step anyway (the other
// routing suites keep @Retry(2)).
@Retry(1)
@Timeout(Duration(minutes: 10))
library;

import 'package:redpanda_light_client/src/domain/message_body.dart';
import 'dart:async';
import 'dart:io';

import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/diagnostics/diag_catalogue.dart';
import 'package:redpanda_light_client/src/diagnostics/rp_diag.dart';
import 'package:redpanda_light_client/src/domain/channel.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';

import '../helpers/memory_crypto_store.dart';
import '../helpers/protocol24_env.dart';
import 'redpanda_node_launcher.dart';
import 'test_helpers.dart';

/// T45 + T41 acceptance, end to end against the reference JAR.
///
/// T45: a deposit is NEVER sent as a direct FlaschenpostPut anymore — every
/// send travels over garlic (command 142). T41: a garlic one-shot over a DEAD
/// relay hop is silently dropped, so the send path must survive it by
/// re-sending over FRESH hops until the message lands.
///
/// Topology (suite-private ports, T30, T238): one isolated entry node that both
/// clients talk to, four relay candidates connected to it and to each other. All
/// four are started (so Alice learns each as a hop candidate with its X25519
/// key over the peer exchange); then ONE is STOPPED — a provably dead hop,
/// exactly the realnet 2026-07-18 situation. Alice's hop selector picks 3 of
/// the 4 candidates per attempt, so many attempts route through the dead hop
/// and are lost; the retry over fresh hops eventually picks three live relays
/// and Bob receives the message. Bob's OH lives on the entry node; the final
/// live relay forwards the deposit to it (MS02b). Which relay dies is chosen
/// from the relays' KadIds, see [chooseDeadRelay].
void main() async {
  final jarAvailable = e2eJarAvailable();

  // Own range — this suite used to share ms06's ports, so a node
  // left bound by one wedged the other (TD120). Every e2e suite keeps a
  // disjoint range; `e2e_port_isolation_test.dart` pins that.
  const entryPort = 20660;
  const relayPorts = [20661, 20662, 20663, 20664];
  const entryAddress = '127.0.0.1:$entryPort';
  // Alice may pick ANY of the four candidates (three live + one dead).
  final allRelayAddresses = relayPorts.map((p) => '127.0.0.1:$p').toSet();

  group('E2E T45/T41: garlic-only delivery survives a dead relay hop', () {
    final launchers = <RedPandaNodeLauncher>[];
    late RedPandaLightClient alice;
    late RedPandaLightClient bob;
    // What setUp has created, for tearDown.
    final clients = <RedPandaLightClient>[];

    setUp(() async {
      // Entry node first, isolated (T29 'none'); every relay is seeded with
      // the entry and the relays started before it (T30, T238), so all pairs
      // connect at boot.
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

      Future<Socket> entryOnly(String host, int port) {
        if ('$host:$port' != entryAddress) {
          throw const SocketException('test client only dials the entry node');
        }
        return Socket.connect(host, port);
      }

      final aliceKeys = await KeyPair.generate();
      alice = RedPandaLightClient(
        protocol24: testProtocol24,
        testRootJson: testRootJson,
        selfNodeId: NodeId.fromPublicKey(aliceKeys),
        selfKeys: aliceKeys,
        seeds: [entryAddress],
        socketFactory: entryOnly,
        // Pin hop candidates to the four local relays so discovered
        // public-internet nodes never become hops in this test.
        hopCandidateFilter: (peer) => allRelayAddresses.contains(peer.address),
      );
      await useMemoryCryptoStore(alice);

      final bobKeys = await KeyPair.generate();
      bob = RedPandaLightClient(
        protocol24: testProtocol24,
        testRootJson: testRootJson,
        selfNodeId: NodeId.fromPublicKey(bobKeys),
        selfKeys: bobKeys,
        seeds: [entryAddress],
        socketFactory: entryOnly,
      );
      await useMemoryCryptoStore(bob);
      clients.addAll([alice, bob]);
    });

    tearDown(() async {
      // The nodes are stopped in `finally` (TD120): a disconnect that throws
      // must not leave them bound, or the @Retry attempt dies with
      // `could not bound to port` on this suite's own ports.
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

    test(
      'a dead garlic hop is survived by re-sending over fresh hops',
      () async {
        await alice.connect();
        expect(await waitForEncryption(alice), isTrue);
        await bob.connect();
        expect(await waitForEncryption(bob), isTrue);

        final channel = await Channel.generate('T45 Garlic-only');
        final bobOH = await bob.registerOutboundHandle(channelId: channel.id);
        final sinceRegistration = Stopwatch()..start();
        alice.addChannelKeys(
          channel.id,
          channel.encryptionKey,
          counterpartOhId: bobOH.ohId,
          counterpartOhSet: contactSet(bobOH),
          counterpartOhEndpoint: entryAddress,
          isChannelCreator: true,
        );
        bob.addChannelKeys(
          channel.id,
          channel.encryptionKey,
          isChannelCreator: false,
        );

        await waitForRelayCandidates(alice, allRelayAddresses, who: 'Alice');
        final relays = launchers.sublist(1);
        // On protocol 24 the ids are those of the bundles, not of peer lists.
        final relayKadIds = testProtocol24
            ? await waitForRelayIds(alice, relays)
            : {
                for (final peer in alice.getDebugPeerStats())
                  if (allRelayAddresses.contains(peer.address) &&
                      peer.nodeId != null)
                    int.parse(peer.address.split(':').last): peer.nodeId!,
              };
        final deadPort = chooseDeadRelay(relayKadIds);
        final deadRelay = relays.firstWhere((l) => l.port == deadPort);
        final liveRelays = relays.where((l) => l != deadRelay).toList();
        String prefix(int port) => relayKadIds[port]!.substring(0, 2);
        final survivors = [
          for (final l in liveRelays) '${l.port}:${prefix(l.port)}',
        ].join(' ');
        print(
          'T45: stopping relay $deadPort (prefix ${prefix(deadPort)}), '
          'survivors $survivors',
        );
        // The live relays must be connected to each other before any send:
        // until then a relay-to-relay hop can be dropped even on an all-live
        // path (T214, see waitForNodeMesh).
        await waitForNodeMesh(liveRelays);

        // Kill one relay AFTER Alice learned it: from now on it is a dead hop
        // that the selector may still pick.
        await deadRelay.stop();

        await waitForOhAnnounce(sinceRegistration);

        // Garlic delivery is fire-and-forget: re-send the SAME logical message
        // id until Bob's poll sees it. Every attempt picks fresh hops, so an
        // attempt that routed through the now-dead relay is repaired by a later
        // attempt that happens to pick three live relays (T41).
        // A message that arrives although no attempt of it went through the
        // dead relay shows nothing about that repair, so then a new message is
        // sent, until one arrives after at least one attempt over the dead hop.
        var messageNumber = 1;
        var content = 'garlic-only survives a dead hop #1';
        String? messageId;
        final received = DeliveryCollector(bob);
        addTearDown(received.cancel);

        // T214: [chooseDeadRelay] makes an attempt avoid the dead hop with
        // p between 1/4 and 1/2. The former 12 attempts left 0.75^12 = 3.2 %
        // of runs failing although nothing was wrong. The loop is bounded by
        // time, not by count, so a real routing defect fails a named
        // expectation below after ~4.5 min instead of eating the serial CI
        // e2e step: an attempt (send + 6 s wait) took ~6.3 s over 30 runs
        // under load, so 4 min allow ~38 attempts. A false failure needs no
        // attempt over the dead hop that is followed by a live one for the
        // same message, at p = 1/4 about 3e-5 (3e-4 at 8 s an attempt).
        // A late delivery of an earlier attempt is collected by a later wait.
        const sendBudget = Duration(minutes: 4);
        final sending = Stopwatch()..start();
        var attempts = 0;
        // Which attempts went through the dead relay.
        final sentEvents = <DiagEvent>[];
        RpDiag.sink = sentEvents.add;
        RpDiag.setEnabled(true);
        addTearDown(() {
          RpDiag.setEnabled(false);
          RpDiag.sink = null;
        });
        final deadId = relayKadIds[deadPort]!.toLowerCase();
        // Attempts of the current message through the dead relay.
        var deadForward = 0;
        bool arrived() => received.messages.any((x) => x.body.text == content);
        while (sending.elapsed < sendBudget) {
          if (arrived()) {
            // Arrived without an attempt over the dead hop: a new message.
            messageNumber++;
            content = 'garlic-only survives a dead hop #$messageNumber';
            messageId = null;
            deadForward = 0;
          }
          attempts++;
          sentEvents.clear();
          messageId = await alice.sendMessage(
            channel.id,
            MessageBody(text: content),
            messageId: messageId,
          );
          expect(
            alice.lastSendHopCount,
            greaterThan(0),
            reason:
                'the send must travel a garlic path, never a direct deposit',
          );
          for (final e in sentEvents.where(
            (e) => e.name == DiagEvt.sendAttempt,
          )) {
            final forward = '${e.attrs[DiagKey.hops]}'.contains(deadId);
            if (forward) deadForward++;
            print(
              'T45: attempt $attempts, message $messageNumber '
              '(${e.attrs[DiagKey.kind]}): dead relay '
              'in forward path: $forward',
            );
          }
          await received.waitUntil(
            (m) => arrived(),
            timeout: const Duration(seconds: 6),
          );
          if (arrived() && deadForward > 0) break;
        }
        // The last attempt had only 6 s for three hops, the deposit and Bob's
        // poll: give it the former 12 s window once more (returns at once
        // when the message is already there).
        await received.waitUntil(
          (m) => arrived(),
          timeout: const Duration(seconds: 12),
        );
        print(
          'T45: $attempts send attempt(s) for $messageNumber message(s) in '
          '${sending.elapsed.inSeconds} s (budget ${sendBudget.inSeconds} s); '
          'dead relay in the forward path of $deadForward attempt(s) of the '
          'last message',
        );

        expect(
          received.messages.map((m) => m.body.text),
          contains(content),
          reason:
              'the garlic-routed message must reach Bob despite the dead hop',
        );
        expect(
          received.messages.firstWhere((m) => m.body.text == content).id,
          equals(messageId),
        );
        expect(
          deadForward,
          greaterThan(0),
          reason:
              'no message was delivered after an attempt over the dead hop '
              'within the budget',
        );
      },
      skip: jarAvailable ? null : 'RedPanda JAR not found',
    );
  });
}

/// Picks the relay port to stop from the relays' KadIds (hex, keyed by port).
///
/// `HopSelector.selectHops` is not uniform: it shuffles the candidates, then
/// takes one per distinct first KadId byte and only then tops up with the
/// candidates it skipped. A dead relay that is the ONLY holder of its prefix
/// while the four relays show just two or three prefixes is therefore in
/// EVERY selection, and the test would fail after its full budget although
/// nothing is broken (~1.2 % of runs with random KadIds). So:
/// - four distinct prefixes: any choice avoids the dead hop with p = 1/4;
///   stop the highest port (deterministic, the former fixed choice);
/// - otherwise stop a relay that SHARES its prefix (highest such port). With
///   one shared pair the survivors have distinct prefixes and an attempt
///   avoids the dead hop with p = 1/2; with two pairs (no survivor set can be
///   prefix-distinct) p = 1/4; with a triple p = 1/3; with one prefix for
///   all four the selection is uniform, p = 1/4.
int chooseDeadRelay(Map<int, String> kadIdsByPort) {
  String prefix(int port) => kadIdsByPort[port]!.substring(0, 2);
  final ports = kadIdsByPort.keys.toList()..sort();
  final shared = [
    for (final port in ports)
      if (ports.where((p) => prefix(p) == prefix(port)).length > 1) port,
  ];
  return shared.isEmpty ? ports.last : shared.last;
}
