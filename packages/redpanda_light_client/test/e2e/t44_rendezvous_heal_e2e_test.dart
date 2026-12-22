@Tags(['e2e'])
// No @Retry: the 7-minute in-test recovery deadline already absorbs the known
// slow-but-successful path (a dropped first record_store is only healed by the
// 3-minute periodic republish, see _rendezvousRepublishInterval), so a genuine
// failure would just burn another full loop. Budget: setUp ~1 min + 7-min
// recovery loop + delivery ~2 min. The merge-state wait exists only on the
// in-band adoption path (the race below, adoption ~3.3 min after Alice's
// registration): it overlaps the delivery and runs to [_mergeWaitCutoff]
// into the test, so that a miss fails on the merge-state expectation, not on
// this timeout.
@Timeout(Duration(minutes: 10))
library;

import 'dart:async';
import 'dart:convert';

import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/client/rendezvous_timing.dart';
import 'package:redpanda_light_client/src/domain/channel.dart';
import 'package:redpanda_light_client/src/domain/counterpart_oh_update.dart';
import 'package:redpanda_light_client/src/domain/rendezvous_state_update.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';
import 'package:redpanda_light_client/src/logging/logger.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import '../helpers/wait_for.dart';
import 'redpanda_node_launcher.dart';
import 'test_helpers.dart';

/// T44 acceptance, end to end against the reference JAR: a channel heals purely
/// over the DHT rendezvous record when there is NO in-band path between the
/// peers.
///
/// Bob shares a v4 QR (only the channel secret) with Alice. Neither side is
/// ever told the other's OH in band — the only way Bob can learn where to
/// deposit for Alice is the rendezvous record Alice publishes into the DHT.
///
/// Topology: three local nodes A/B/C seeded together (isolated from the public
/// testnet). Alice's mailbox is on node A; she publishes the rendezvous record
/// on registration (`record_store`, garlic-wrapped to a remote node). Bob is on
/// node C, holds the same channel secret but no counterpart OH. His first send finds
/// no counterpart mailbox and triggers a rendezvous recovery (`record_lookup`,
/// garlic-wrapped; the answer returns via reverse garlic into Bob's own OH
/// mailbox). Bob adopts Alice's OH from the decrypted record and his next send
/// is delivered — the channel bootstrapped itself over the DHT alone.
///
/// Bob adopts Alice's mailbox on one of two paths, told apart by the client's
/// log line for this channel (see [_AdoptionPath]).
///
/// The second test covers the heal in the other direction: the record holds
/// only Bob, Alice finds him when she reads before her own write, and she
/// announces her mailbox to him in-band.
void main() async {
  final jarAvailable = e2eJarAvailable();

  const portA = 20651; // Alice's mailbox host
  const portB = 20652; // relay / DHT replica
  const portC = 20653; // Bob's mailbox host
  const nodeA = '127.0.0.1:$portA';
  const nodeB = '127.0.0.1:$portB';
  const nodeC = '127.0.0.1:$portC';

  group('E2E T44: channel heals over the DHT rendezvous record', () {
    late RedPandaNodeLauncher launcherA;
    late RedPandaNodeLauncher launcherB;
    late RedPandaNodeLauncher launcherC;
    late RedPandaLightClient alice;
    late RedPandaLightClient bob;
    late DateTime testStartedAt;

    // Each client is seeded with one node; [connectClients] adds the others.
    Future<RedPandaLightClient> newClient(
      String seed, {
      RendezvousTiming? rendezvousTiming,
    }) async {
      final keys = await KeyPair.generate();
      return RedPandaLightClient(
        selfNodeId: NodeId.fromPublicKey(keys),
        selfKeys: keys,
        seeds: [seed],
        rendezvousTiming: rendezvousTiming,
      );
    }

    setUp(() async {
      testStartedAt = DateTime.now();
      launcherA = RedPandaNodeLauncher(port: portA, seeds: [nodeB, nodeC]);
      launcherB = RedPandaNodeLauncher(port: portB, seeds: [nodeA, nodeC]);
      launcherC = RedPandaNodeLauncher(port: portC, seeds: [nodeA, nodeB]);
      await startNodes([launcherA, launcherB, launcherC]);

      // Garlic hops are REQUIRED here: record_store/record_lookup travel
      // garlic-wrapped to a remote node, so (unlike the T42 direct-deposit
      // test) hop candidates must stay enabled.
      alice = await newClient(nodeA);
      bob = await newClient(nodeC);
    });

    tearDown(() async {
      // Stop the nodes in `finally`: if setUp failed before the clients were
      // assigned, disconnect throws and the started nodes would leak.
      try {
        await alice.disconnect();
        await bob.disconnect();
      } finally {
        await stopNodes([launcherA, launcherB, launcherC]);
      }
    });

    Future<void> waitConnected(RedPandaLightClient c, String endpoint) =>
        waitFor(
          () => c.activePeerAddresses.contains(endpoint),
          timeout: const Duration(seconds: 60),
          interval: const Duration(milliseconds: 50),
          description: 'client connected to $endpoint',
        );

    Future<void> connectClients() async {
      await alice.connect();
      expect(await waitForEncryption(alice), isTrue);
      await bob.connect();
      expect(await waitForEncryption(bob), isTrue);

      // Give both clients the full node set so garlic routing has hops.
      await alice.addPeer(nodeB);
      await alice.addPeer(nodeC);
      await bob.addPeer(nodeA);
      await bob.addPeer(nodeB);
      await waitConnected(alice, nodeB);
      await waitConnected(alice, nodeC);
      await waitConnected(bob, nodeA);
      await waitConnected(bob, nodeB);

      // The record and the lookups for it travel over the links between the
      // nodes, and a node asks or stores to a peer only once it has been
      // linked to it for 10 s (redpandaj `Peer.isIntegrated`). Publishing
      // earlier can lose the record until it is republished 3 minutes later.
      // A time bound, because the nodes do not report when their links get
      // there.
      await waitForNodeMesh([launcherA, launcherB, launcherC]);
      await Future.delayed(const Duration(seconds: 10));
    }

    Future<void> expectDelivery(String channelId) async {
      final aliceInbox = DeliveryCollector(alice);
      addTearDown(aliceInbox.cancel);
      const hello = 'hello over the healed channel';
      String? id;
      for (var attempt = 0; attempt < 8; attempt++) {
        id = await bob.sendMessage(channelId, hello, messageId: id);
        await aliceInbox.waitUntil(
          (m) => m.any((x) => x.content == hello),
          timeout: const Duration(seconds: 12),
        );
        if (aliceInbox.messages.any((x) => x.content == hello)) break;
      }
      expect(
        aliceInbox.messages.map((m) => m.content),
        contains(hello),
        reason: 'delivery must succeed over the DHT-discovered mailbox',
      );
    }

    test(
      'Bob discovers Alice\'s OH purely from the DHT record and delivers',
      () async {
        await connectClients();

        // Both hold the SAME channel secret (v4 QR); Alice is the creator.
        final channel = await Channel.generate('T44 Rendezvous Heal');
        final joiner = await Channel.fromJson(channel.toJson());
        expect(joiner.channelSecret, channel.channelSecret);

        // Alice registers her mailbox (on node A) and publishes the rendezvous
        // record. Crucially, addChannelKeys carries the channel secret so the
        // publish path is armed before the OH registration fires it.
        final adoptionLogs = _AdoptionLog(channel.id);
        addTearDown(adoptionLogs.restore);
        alice.addChannelKeys(
          channel.id,
          channel.encryptionKey,
          channelSecret: channel.channelSecret,
          ownDisplayName: 'Alice',
          isChannelCreator: true,
        );
        final aliceOH = await alice.registerOutboundHandle(
          channelId: channel.id,
        );
        expect(aliceOH.serverEndpoint, nodeA);
        // Bob joins once Alice's record is out, as after scanning her QR
        // code. Joining in the same instant lets both sides write the
        // channel's one record before either has seen the other's, and only
        // Alice's republish 3 minutes later repairs that.
        // (Building the record puts her own entry into the merge state.)
        await waitFor(
          () => alice.rendezvousMergeStateOf(channel.id) != null,
          timeout: const Duration(seconds: 30),
          interval: const Duration(milliseconds: 50),
          description: 'Alice published the rendezvous record',
        );

        // Bob knows the secret but NOT Alice's OH — no in-band path exists.
        bob.addChannelKeys(
          channel.id,
          channel.encryptionKey,
          channelSecret: channel.channelSecret,
          ownDisplayName: 'Bob',
          isChannelCreator: false,
        );
        // Subscribe BEFORE Bob registers: since T160 the joiner looks the
        // record up on its own from the join on (read before write, pairing
        // lookups), so the adoption can land within the first seconds — a
        // subscription made after the propagation delay below missed it and
        // then waited 7 minutes for a second one.
        //
        // TD117: the merge state behind that adoption must leave the worker,
        // otherwise a respawn loses the counterpart's entry_ts (newest-wins
        // guard) and republishes a record without Alice in it. ONE listener
        // for both update types, so the lists see Bob's emit order.
        final counterpartOhMoves = <CounterpartOhUpdate>[];
        final mergeStates = <RendezvousStateUpdate>[];
        _AdoptionPath? path;
        var mergeStateWithAdoption = false;
        // Whether the in-band line was already logged when the first snapshot
        // carrying Alice's mailbox reached the listener (null: no such
        // snapshot yet).
        bool? inBandBeforeMergeState;
        var recordLookupLineSeen = false;
        final sub = bob.stateUpdates.listen((update) {
          if (update is RendezvousStateUpdate) {
            mergeStates.add(update);
            if (inBandBeforeMergeState == null &&
                update.channelId == channel.id &&
                update.mergeStateJson.contains(nodeA)) {
              inBandBeforeMergeState = adoptionLogs.inBandSeen;
            }
          } else if (update is CounterpartOhUpdate &&
              update.channelId == channel.id) {
            if (counterpartOhMoves.isEmpty) {
              path = adoptionLogs.inBandSeen
                  ? _AdoptionPath.inBand
                  : _AdoptionPath.recordLookup;
              recordLookupLineSeen = adoptionLogs.recordLookupSeen;
              mergeStateWithAdoption = mergeStates.any(
                (m) =>
                    m.channelId == channel.id &&
                    m.mergeStateJson.contains(nodeA),
              );
            }
            counterpartOhMoves.add(update);
          }
        });
        addTearDown(sub.cancel);
        // Bob needs his own mailbox to receive the record_lookup answer.
        await bob.registerOutboundHandle(channelId: channel.id);

        // Returns as soon as Bob adopted a mailbox, and after [window] at the
        // latest without failing: the loop below then goes on.
        Future<void> adoptionWithin(Duration window) async {
          final elapsed = Stopwatch()..start();
          while (counterpartOhMoves.isEmpty && elapsed.elapsed < window) {
            await Future.delayed(const Duration(milliseconds: 100));
          }
        }

        // Alice's record_store needs a moment to propagate through the DHT.
        await adoptionWithin(const Duration(seconds: 8));

        // Bob's own pairing lookups (T160) usually adopted Alice's OH by now;
        // if not, a send that finds no counterpart OH triggers a rendezvous
        // recovery. Retry: the lookup + reverse-garlic answer + fetch cycle
        // takes a few poll intervals, and each failed send re-arms the
        // recovery.
        final deadline = DateTime.now().add(const Duration(minutes: 7));
        while (counterpartOhMoves.isEmpty) {
          try {
            await bob.sendMessage(channel.id, 'heal me over the DHT');
          } catch (_) {
            // Expected until the counterpart OH is recovered from the DHT record.
          }
          if (DateTime.now().isAfter(deadline)) {
            fail('Bob never recovered Alice\'s OH from the rendezvous record');
          }
          await adoptionWithin(const Duration(seconds: 5));
        }

        // Bob adopted Alice's mailbox purely from the decrypted DHT record.
        expect(
          counterpartOhMoves.last.descriptors.map((d) => d.serverEndpoint),
          contains(nodeA),
          reason: 'Bob must learn Alice\'s node-A mailbox from the DHT record',
        );
        // Parsed by the flake-run scripts; keep the prefix stable.
        print(
          'T44 adoption path: ${path!.name} '
          '(merge state with the adoption: $mergeStateWithAdoption)',
        );
        if (path == _AdoptionPath.recordLookup) {
          // Positive check of the path: the record-lookup answer logs its
          // adoption line synchronously right after the emit, so it is there
          // by the time the update reaches the listener. Without it (and
          // without the in-band line) the log wording or level changed and
          // the path classification below is blind.
          expect(
            recordLookupLineSeen,
            isTrue,
            reason:
                'Bob adopted Alice\'s mailbox but neither the in-band nor the '
                'record-lookup adoption line was logged for this channel: '
                'the client\'s log wording or level changed, update '
                '_AdoptionLog',
          );
          // The record-lookup answer emits the merge state and THEN the
          // adoption, in one synchronous call: on Bob's stream the snapshot
          // carrying Alice's mailbox must precede the CounterpartOhUpdate. A
          // later snapshot does not count — a worker dying in between keeps
          // Alice's OH but loses her entry_ts.
          expect(
            mergeStateWithAdoption,
            isTrue,
            reason:
                'record-lookup adoption: a RendezvousStateUpdate carrying '
                'Alice\'s mailbox must be emitted before the '
                'CounterpartOhUpdate',
          );
        } else if (mergeStateWithAdoption) {
          // In-band, but a snapshot carrying Alice's mailbox came first. The
          // lookup answer that puts her entry into the merge state adopts her
          // mailbox in the same synchronous call (her entry is new, so the
          // record advances it, and Bob's counterpart set is still empty), so
          // that is only legitimate when Bob's in-band handler logged its
          // line between that call and the delivery to this listener — the
          // adoption is then really the record lookup's. A snapshot that
          // reached the listener BEFORE any in-band line means Bob resolved
          // Alice's record and did not adopt from it: the joiner-side
          // record-lookup adoption is broken and only Alice's in-band
          // announce (after she read Bob's record) healed the channel.
          expect(
            inBandBeforeMergeState,
            isTrue,
            reason:
                'Bob resolved Alice\'s record (a merge state carrying her '
                'mailbox) before any in-band adoption but did not adopt her '
                'mailbox from it',
          );
        }

        // And the channel now works: Bob's send reaches Alice.
        await expectDelivery(channel.id);

        // The merge state must leave the worker too (TD117): one snapshot per
        // resolved record, carrying Alice's participant entry. On the in-band
        // path it comes later: Bob adopted Alice's mailbox from her in-band
        // oh_update (Alice's first record_store was lost, Bob wrote a record
        // with only himself, Alice read it on her 3-minute republish and
        // announced herself, T161), and that path carries no merge state —
        // Bob's state only learns Alice's entry from the record afterwards.
        // The lookup the in-band update triggers is throttled (30 s) and may
        // be swallowed; usually the read before Bob's next republish brings
        // it (one republish interval of 3 min plus sweep and lookup round
        // trip). That lookup is best effort too, so wait for the next one as
        // well, up to [_mergeWaitCutoff]: a miss still fails on the
        // expectations below, not on the test timeout.
        if (path == _AdoptionPath.inBand) {
          final mergeDeadline = testStartedAt.add(_mergeWaitCutoff);
          while (mergeStates.isEmpty ||
              !mergeStates.last.mergeStateJson.contains(nodeA)) {
            if (DateTime.now().isAfter(mergeDeadline)) break;
            await Future.delayed(const Duration(milliseconds: 100));
          }
        }
        expect(mergeStates, isNotEmpty);
        expect(
          mergeStates.last.channelId,
          channel.id,
          reason: 'the snapshot must name the channel it belongs to',
        );
        expect(
          mergeStates.last.mergeStateJson,
          contains(nodeA),
          reason: 'the snapshot must carry the mailbox Bob just adopted',
        );
      },
      skip: jarAvailable ? null : 'RedPanda JAR not found',
    );

    test(
      'Alice finds Bob alone in the record and announces herself to him',
      () async {
        // No pairing lookups after the first one: Bob has no other way to
        // Alice's mailbox than her announce.
        bob = await newClient(
          nodeC,
          rendezvousTiming: RendezvousTiming(pairingLookupDelays: const []),
        );
        await connectClients();
        final channel = await Channel.generate('T44 Creator Heal');

        // Bob is first: his record holds nobody but him.
        bob.addChannelKeys(
          channel.id,
          channel.encryptionKey,
          channelSecret: channel.channelSecret,
          ownDisplayName: 'Bob',
          isChannelCreator: false,
        );
        final bobOH = await bob.registerOutboundHandle(channelId: channel.id);
        // Complete his mailbox set now, so that it stays unchanged while
        // Alice joins: a change would make him read the record again.
        await bob.ensureOhRedundancy(channel.id);
        await waitFor(
          () =>
              bob.registeredOutboundHandles.length >=
                  RedPandaLightClient.ohRedundancy &&
              bob.rendezvousMergeStateOf(channel.id) != null,
          timeout: const Duration(seconds: 60),
          interval: const Duration(milliseconds: 50),
          description: 'Bob published the rendezvous record',
        );

        final aliceLearned = <CounterpartOhUpdate>[];
        final aliceSub = alice.stateUpdates.of<CounterpartOhUpdate>().listen(
          aliceLearned.add,
        );
        addTearDown(aliceSub.cancel);
        final adoptionLogs = _AdoptionLog(channel.id);
        addTearDown(adoptionLogs.restore);
        final bobLearned = <CounterpartOhUpdate>[];
        final mergeStates = <RendezvousStateUpdate>[];
        bool? learnedInBand;
        final bobSub = bob.stateUpdates.listen((update) {
          if (update is RendezvousStateUpdate) {
            mergeStates.add(update);
          } else if (update is CounterpartOhUpdate) {
            learnedInBand ??= adoptionLogs.inBandSeen;
            bobLearned.add(update);
          }
        });
        addTearDown(bobSub.cancel);

        // Alice's mailbox exists before the channel secret reaches the
        // client, as after a restart. Her publish is then not the one at
        // channel creation: she reads the record before she writes it.
        final aliceOH = await alice.registerOutboundHandle(
          channelId: channel.id,
        );
        alice.addChannelKeys(
          channel.id,
          channel.encryptionKey,
          channelSecret: channel.channelSecret,
          ownDisplayName: 'Alice',
          isChannelCreator: true,
        );

        // Her republish sweep runs every 30 s.
        await waitFor(
          () => aliceLearned.isNotEmpty,
          timeout: const Duration(seconds: 90),
          interval: const Duration(milliseconds: 100),
          description: 'Alice found Bob in the rendezvous record',
        );
        expect(
          aliceLearned.first.descriptors.map((d) => d.handleId),
          contains(equals(bobOH.ohId)),
        );

        await waitFor(
          () => bobLearned.isNotEmpty,
          timeout: const Duration(seconds: 60),
          interval: const Duration(milliseconds: 100),
          description: 'Bob received Alice\'s announce',
        );
        expect(learnedInBand, isTrue);
        expect(
          bobLearned.first.descriptors.map((d) => d.handleId),
          contains(equals(aliceOH.ohId)),
        );

        await expectDelivery(channel.id);

        // Bob's next change of his mailbox set reads the record first, and
        // the merge state then carries both participants: Alice wrote the
        // merged record, not one with only herself.
        await bob.registerOutboundHandle(channelId: channel.id);
        await waitFor(
          () =>
              mergeStates.isNotEmpty &&
              (jsonDecode(mergeStates.last.mergeStateJson) as List).length == 2,
          timeout: const Duration(seconds: 60),
          interval: const Duration(milliseconds: 100),
          description: 'Bob\'s merge state carries Alice',
        );
        expect(mergeStates.last.channelId, channel.id);
      },
      skip: jarAvailable ? null : 'RedPanda JAR not found',
    );
  });
}

/// The latest point into the test (setUp included) the in-band merge-state
/// wait may run to: the 10-minute timeout, which covers setUp and the test
/// body (tearDown gets a fresh one), minus a conservative margin for the
/// expectations after the wait.
const _mergeWaitCutoff = Duration(minutes: 9, seconds: 20);

/// How Bob adopted Alice's mailbox. The client has exactly two emit sites for
/// a [CounterpartOhUpdate]: the record-lookup answer (merge state first, same
/// synchronous call) and the in-band `oh_update` handler (no merge state).
enum _AdoptionPath { recordLookup, inBand }

/// Records which adoption lines the client logged for one channel. The
/// in-band handler logs its line synchronously right BEFORE it emits the
/// [CounterpartOhUpdate], the record-lookup answer right AFTER it (same
/// synchronous call), and the update reaches a listener only in a later
/// microtask, so at Bob's first adoption event the line of his path is
/// already there. The sink is shared by both clients (same isolate):
/// - in-band: Alice cannot log it for this channel before Bob's adoption, she
///   gets Bob's in-band announce only after Bob knows a mailbox of hers
///   (T161), so at Bob's first adoption it is Bob's line;
/// - record lookup: Alice logs the identical line when she adopts Bob's
///   mailbox from the record (on the in-band path she always has), and the
///   text carries nothing that tells the clients apart, so this flag only
///   proves the line still exists with this wording and level.
class _AdoptionLog {
  _AdoptionLog(String channelId) : _previous = RpLog.sink {
    final previous = _previous;
    RpLog.sink = (message, level) {
      if (message.contains('channel $channelId counterpart mailbox set') &&
          message.contains('(in-band oh_update)')) {
        inBandSeen = true;
      }
      if (message.contains('rendezvous recovery for $channelId adopted') &&
          message.contains('from the DHT record')) {
        recordLookupSeen = true;
      }
      previous(message, level);
    };
  }

  final void Function(String message, LogLevel level) _previous;
  bool inBandSeen = false;
  bool recordLookupSeen = false;

  void restore() => RpLog.sink = _previous;
}
