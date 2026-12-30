@Tags(['e2e'])
// No @Retry. Budget: setUp ~1 min, then waits that each name what is missing;
// the passing path takes well under a minute per test.
@Timeout(Duration(minutes: 10))
library;

import 'package:redpanda_light_client/src/domain/message_body.dart';
import 'dart:async';
import 'dart:convert';

import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/client/rendezvous_timing.dart';
import 'package:redpanda_light_client/src/domain/channel.dart';
import 'package:redpanda_light_client/src/domain/counterpart_oh_update.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:redpanda_light_client/src/domain/rendezvous_state_update.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';
import 'package:redpanda_light_client/src/logging/logger.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import '../helpers/memory_crypto_store.dart';
import '../helpers/protocol24_env.dart';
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
/// The second test covers the heal in the other direction: the record holds
/// only Bob, Alice finds him when she reads before her own write, announces
/// her mailbox to him in-band and writes a record that holds both of them.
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

    // Each client is seeded with one node; [connectClients] adds the others.
    Future<RedPandaLightClient> newClient(
      String seed, {
      RendezvousTiming? rendezvousTiming,
    }) async {
      final keys = await KeyPair.generate();
      final client = RedPandaLightClient(
        protocol24: testProtocol24,
        testRootJson: testRootJson,
        selfNodeId: NodeId.fromPublicKey(keys),
        selfKeys: keys,
        seeds: [seed],
        rendezvousTiming: rendezvousTiming,
      );
      await useMemoryCryptoStore(client);
      return client;
    }

    setUp(() async {
      launcherA = RedPandaNodeLauncher(port: portA, seeds: [nodeB, nodeC]);
      launcherB = RedPandaNodeLauncher(port: portB, seeds: [nodeA, nodeC]);
      launcherC = RedPandaNodeLauncher(port: portC, seeds: [nodeA, nodeB]);
      await startNodes([launcherA, launcherB, launcherC]);

      // Garlic hops are REQUIRED here: record_store/record_lookup travel
      // garlic-wrapped to a remote node, so (unlike the T42 direct-deposit
      // test) hop candidates must stay enabled.
      alice = await newClient(nodeA);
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

    // For a client that must not write the record before it has read it: the
    // hold outlasts the test, and a joiner asks every 2 s. Not every lookup
    // gets an answer in a network of three nodes.
    RendezvousTiming readFirst() => RendezvousTiming(
      prePublishHoldMax: const Duration(minutes: 10),
      pairingLookupDelays: List.filled(30, const Duration(seconds: 2)),
    );

    Future<void> waitConnected(RedPandaLightClient c, String endpoint) =>
        waitFor(
          () => c.activePeerAddresses.contains(endpoint),
          timeout: const Duration(seconds: 60),
          interval: const Duration(milliseconds: 50),
          description: 'client connected to $endpoint',
        );

    Future<void> connectClient(
      RedPandaLightClient client,
      List<String> otherNodes,
    ) async {
      await client.connect();
      expect(await waitForEncryption(client), isTrue);
      // The other nodes give garlic routing its hops.
      for (final node in otherNodes) {
        await client.addPeer(node);
      }
      for (final node in otherNodes) {
        await waitConnected(client, node);
      }
    }

    Future<void> waitForIntegratedNodes() async {
      // The record and the lookups for it travel over the links between the
      // nodes, and a node asks or stores to a peer only once it has been
      // linked to it for 10 s (redpandaj `Peer.isIntegrated`). Publishing
      // earlier can lose the record until it is republished 3 minutes later.
      // A time bound, because the nodes do not report when their links get
      // there.
      await waitForNodeMesh([launcherA, launcherB, launcherC]);
      await Future.delayed(const Duration(seconds: 10));
    }

    Future<void> connectClients() async {
      await connectClient(alice, [nodeB, nodeC]);
      await connectClient(bob, [nodeA, nodeB]);
      await waitForIntegratedNodes();
    }

    Future<void> expectDelivery(String channelId) async {
      final aliceInbox = DeliveryCollector(alice);
      addTearDown(aliceInbox.cancel);
      const hello = 'hello over the healed channel';
      String? id;
      for (var attempt = 0; attempt < 8; attempt++) {
        id = await bob.sendMessage(
          channelId,
          MessageBody(text: hello),
          messageId: id,
        );
        await aliceInbox.waitUntil(
          (m) => m.any((x) => x.body.text == hello),
          timeout: const Duration(seconds: 12),
        );
        if (aliceInbox.messages.any((x) => x.body.text == hello)) break;
      }
      expect(
        aliceInbox.messages.map((m) => m.body.text),
        contains(hello),
        reason: 'delivery must succeed over the DHT-discovered mailbox',
      );
    }

    // Bob joins [channel] first, so that its record holds nobody but him.
    Future<OHRegistration> joinAlone(
      RedPandaLightClient joiner,
      Channel channel,
    ) async {
      joiner.addChannelKeys(
        channel.id,
        channel.encryptionKey,
        channelSecret: channel.channelSecret,
        ownDisplayName: 'Bob',
        isChannelCreator: false,
      );
      final oh = await joiner.registerOutboundHandle(channelId: channel.id);
      // Complete his mailbox set now, so that it stays unchanged while Alice
      // joins: a change would make him read the record again.
      await joiner.ensureOhRedundancy(channel.id);
      await waitFor(
        () =>
            joiner.registeredOutboundHandles.length >=
                RedPandaLightClient.ohRedundancy &&
            joiner.rendezvousMergeStateOf(channel.id) != null,
        timeout: const Duration(seconds: 60),
        interval: const Duration(milliseconds: 50),
        description: 'Bob published the rendezvous record',
      );
      return oh;
    }

    // Alice joins [channel] as after a restart: her mailbox exists before the
    // channel secret reaches the client. Her publish is then not the one at
    // channel creation, she reads the record before she writes it. She asks
    // once and, with [readFirst], writes nothing while unanswered; so another
    // client of hers takes over until one gets the answer. [alice] is that
    // client afterwards.
    Future<({CounterpartOhUpdate found, OHRegistration ownOh})> aliceFinds(
      Channel channel,
    ) async {
      for (var client = 0; client < 6; client++) {
        await alice.disconnect();
        alice = await newClient(nodeA, rendezvousTiming: readFirst());
        await connectClient(alice, [nodeB, nodeC]);
        final learned = <CounterpartOhUpdate>[];
        final sub = alice.stateUpdates.of<CounterpartOhUpdate>().listen(
          learned.add,
        );
        addTearDown(sub.cancel);
        final ownOh = await alice.registerOutboundHandle(channelId: channel.id);
        alice.addChannelKeys(
          channel.id,
          channel.encryptionKey,
          channelSecret: channel.channelSecret,
          ownDisplayName: 'Alice',
          isChannelCreator: true,
        );
        // Her republish sweep comes with the first poll, 2 s after the
        // registration.
        final elapsed = Stopwatch()..start();
        while (learned.isEmpty && elapsed.elapsed.inSeconds < 10) {
          await Future.delayed(const Duration(milliseconds: 100));
        }
        if (learned.isNotEmpty) return (found: learned.first, ownOh: ownOh);
      }
      fail('Alice never found Bob in the rendezvous record');
    }

    test(
      'Bob discovers Alice\'s OH purely from the DHT record and delivers',
      () async {
        bob = await newClient(nodeC, rendezvousTiming: readFirst());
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
        // then waited for a second one.
        //
        // TD117: the merge state behind that adoption must leave the worker,
        // otherwise a respawn loses the counterpart's entry_ts (newest-wins
        // guard) and republishes a record without Alice in it. ONE listener
        // for both update types, so the lists see Bob's emit order.
        final counterpartOhMoves = <CounterpartOhUpdate>[];
        final mergeStates = <RendezvousStateUpdate>[];
        var mergeStateWithAdoption = false;
        var adoptedInBand = false;
        final sub = bob.stateUpdates.listen((update) {
          if (update is RendezvousStateUpdate) {
            mergeStates.add(update);
          } else if (update is CounterpartOhUpdate &&
              update.channelId == channel.id) {
            if (counterpartOhMoves.isEmpty) {
              adoptedInBand = adoptionLogs.inBandSeen;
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
        final deadline = DateTime.now().add(const Duration(minutes: 2));
        while (counterpartOhMoves.isEmpty) {
          try {
            await bob.sendMessage(
              channel.id,
              const MessageBody(text: 'heal me over the DHT'),
            );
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
        expect(
          adoptedInBand,
          isFalse,
          reason: 'Alice has no way to Bob before he adopted her mailbox',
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
              'a RendezvousStateUpdate carrying Alice\'s mailbox must be '
              'emitted before the CounterpartOhUpdate',
        );

        // And the channel now works: Bob's send reaches Alice.
        await expectDelivery(channel.id);

        // The merge state must leave the worker too (TD117): one snapshot per
        // resolved record, carrying Alice's participant entry.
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
        RendezvousTiming quietJoiner() =>
            RendezvousTiming(pairingLookupDelays: const []);
        bob = await newClient(nodeC, rendezvousTiming: quietJoiner());
        await connectClient(bob, [nodeA, nodeB]);
        await waitForIntegratedNodes();
        // A second channel with a joiner who is gone before Alice reads it,
        // for the last check.
        final goneBob = await newClient(nodeC, rendezvousTiming: quietJoiner());
        addTearDown(goneBob.disconnect);
        await connectClient(goneBob, [nodeA, nodeB]);
        final channel = await Channel.generate('T44 Creator Heal');
        final left = await Channel.generate('T44 Joiner Gone');
        final (bobOH, _) = await (
          joinAlone(bob, channel),
          joinAlone(goneBob, left),
        ).wait;

        final adoptionLogs = _AdoptionLog(channel.id);
        addTearDown(adoptionLogs.restore);
        final bobLearned = <CounterpartOhUpdate>[];
        bool? learnedInBand;
        final bobSub = bob.stateUpdates.of<CounterpartOhUpdate>().listen((
          update,
        ) {
          learnedInBand ??= adoptionLogs.inBandSeen;
          bobLearned.add(update);
        });
        addTearDown(bobSub.cancel);

        final alices = await aliceFinds(channel);
        expect(
          alices.found.descriptors.map((d) => d.handleId),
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
          contains(equals(alices.ownOh.ohId)),
        );

        await expectDelivery(channel.id);

        // Alice writes the merged record, not one with only herself. Shown on
        // the second channel: nobody but her writes that record after its
        // joiner left. A client that knows nothing but the channel secret
        // then reads it: its first snapshot is what the record holds.
        // He leaves only now: the merge state above shows that his record is
        // built, not that it has left the client.
        await goneBob.disconnect();
        await aliceFinds(left);

        final reader = await newClient(nodeB, rendezvousTiming: readFirst());
        addTearDown(reader.disconnect);
        await connectClient(reader, [nodeA, nodeC]);
        final snapshots = <RendezvousStateUpdate>[];
        final readerSub = reader.stateUpdates
            .of<RendezvousStateUpdate>()
            .listen(snapshots.add);
        addTearDown(readerSub.cancel);
        reader.addChannelKeys(
          left.id,
          left.encryptionKey,
          channelSecret: left.channelSecret,
          ownDisplayName: 'Reader',
          isChannelCreator: false,
        );
        await reader.registerOutboundHandle(channelId: left.id);
        await waitFor(
          () => snapshots.isNotEmpty,
          timeout: const Duration(seconds: 60),
          interval: const Duration(milliseconds: 100),
          description: 'the reader resolved the rendezvous record',
        );
        expect(snapshots.first.channelId, left.id);
        expect(
          (jsonDecode(snapshots.first.mergeStateJson) as List).map(
            (e) => (e as Map<String, dynamic>)['name'],
          ),
          unorderedEquals(['Alice', 'Bob']),
        );
      },
      skip: jarAvailable ? null : 'RedPanda JAR not found',
    );
  });
}

/// Records whether the client logged the in-band adoption line for one
/// channel. The handler logs it synchronously right BEFORE it emits the
/// [CounterpartOhUpdate] (the other emit site, the record-lookup answer, logs
/// another line), and the update reaches a listener only in a later
/// microtask. The sink is shared by both clients (same isolate): Alice cannot
/// log it for a channel before Bob's adoption there, she gets Bob's in-band
/// announce only after Bob knows a mailbox of hers (T161).
class _AdoptionLog {
  _AdoptionLog(String channelId) : _previous = RpLog.sink {
    final previous = _previous;
    RpLog.sink = (message, level) {
      if (message.contains('channel $channelId counterpart mailbox set') &&
          message.contains('(in-band oh_update)')) {
        inBandSeen = true;
      }
      previous(message, level);
    };
  }

  final void Function(String message, LogLevel level) _previous;
  bool inBandSeen = false;

  void restore() => RpLog.sink = _previous;
}
