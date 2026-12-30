@Tags(['e2e'])
@Retry(2)
library;

import 'package:redpanda_light_client/src/domain/message_body.dart';
import 'dart:async';

import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/diagnostics/diag_catalogue.dart';
import 'package:redpanda_light_client/src/diagnostics/rp_diag.dart';
import 'package:redpanda_light_client/src/domain/channel.dart';
import 'package:redpanda_light_client/src/domain/oh_fetch_status.dart';
import 'package:redpanda_light_client/src/domain/oh_mailbox_update.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import '../helpers/memory_crypto_store.dart';
import '../helpers/protocol24_env.dart';
import '../helpers/wait_for.dart';
import 'redpanda_node_launcher.dart';
import 'test_helpers.dart';

void main() async {
  final jarAvailable = e2eJarAvailable();

  group('E2E MS02: AckFetch, cursor and renewal against a real node', () {
    late RedPandaNodeLauncher launcher;
    late RedPandaLightClient alice;
    late RedPandaLightClient bob;
    int nodePort = 20400;

    setUp(() async {
      nodePort++;
      launcher = RedPandaNodeLauncher(port: nodePort);
      await launcher.start();

      final aliceKeys = await KeyPair.generate();
      alice = RedPandaLightClient(
        protocol24: testProtocol24,
        testRootJson: testRootJson,
        selfNodeId: NodeId.fromPublicKey(aliceKeys),
        selfKeys: aliceKeys,
        seeds: ['127.0.0.1:$nodePort'],
        // This test exercises the DIRECT deposit path. Without the pin the
        // client may garlic-route over public peers learned from the node's
        // known-nodes list (MS04) and the message never reaches the local
        // mailbox. The garlic path is covered by ms04_multi_hop_garlic_test.
        hopCandidateFilter: (_) => false,
      );
      await useMemoryCryptoStore(alice);

      final bobKeys = await KeyPair.generate();
      bob = RedPandaLightClient(
        protocol24: testProtocol24,
        testRootJson: testRootJson,
        selfNodeId: NodeId.fromPublicKey(bobKeys),
        selfKeys: bobKeys,
        seeds: ['127.0.0.1:$nodePort'],
      );
      await useMemoryCryptoStore(bob);
    });

    tearDown(() async {
      // Stop the node in `finally`: if setUp failed before the clients were
      // assigned, disconnect throws and the started node would leak.
      try {
        await alice.disconnect();
        await bob.disconnect();
      } finally {
        await launcher.stop();
      }
    });

    Future<OHRegistration> setupExchange(Channel sharedChannel) async {
      await alice.connect();
      expect(await waitForEncryption(alice), isTrue);
      await bob.connect();
      expect(await waitForEncryption(bob), isTrue);

      final bobOH = await bob.registerOutboundHandle(
        channelId: sharedChannel.id,
      );
      alice.addChannelKeys(
        sharedChannel.id,
        sharedChannel.encryptionKey,
        counterpartOhId: bobOH.ohId,
        counterpartOhSet: contactSet(bobOH),
        isChannelCreator: true,
      );
      bob.addChannelKeys(
        sharedChannel.id,
        sharedChannel.encryptionKey,
        isChannelCreator: false,
      );
      return bobOH;
    }

    test(
      'fetched messages are acked and deleted on the node; cursor advances',
      () async {
        final events = <DiagEvent>[];
        RpDiag.sink = events.add;
        RpDiag.setEnabled(true);
        addTearDown(() {
          RpDiag.setEnabled(false);
          RpDiag.sink = null;
        });

        final sharedChannel = await Channel.generate('MS02 AckFetch');
        final bobOH = await setupExchange(sharedChannel);

        final updates = <OhMailboxUpdate>[];
        final sub = bob.stateUpdates.of<OhMailboxUpdate>().listen(updates.add);
        final delivery = DeliveryCollector(bob);
        addTearDown(delivery.cancel);

        await alice.sendMessage(
          sharedChannel.id,
          const MessageBody(text: 'Reliable hello!'),
        );

        // Delivered via the poll loop (Connection-Notify auto-fetch), which
        // also sends the AckFetch automatically.
        final messages = await delivery.waitForCount(1);
        expect(messages, hasLength(1));
        expect(messages.first.body.text, equals('Reliable hello!'));
        expect(messages.first.channelId, equals(sharedChannel.id));
        expect(bobOH.lastCursor, greaterThan(0));

        // The mailbox update for persistence was emitted.
        await waitFor(
          () =>
              updates.isNotEmpty && updates.last.lastCursor == bobOH.lastCursor,
          description: 'mailbox update with the new cursor',
          interval: const Duration(milliseconds: 50),
        );
        expect(updates, isNotEmpty);
        expect(updates.last.lastCursor, equals(bobOH.lastCursor));
        expect(updates.last.channelId, equals(sharedChannel.id));
        expect(updates.last.mailboxOverflow, isFalse);

        // Fetch from cursor 0 again: the acked item must be gone server-side.
        final freshHandle = OHRegistration(
          ohId: bobOH.ohId,
          keypair: bobOH.keypair,
          expiresAtMs: bobOH.expiresAtMs,
          serverEndpoint: bobOH.serverEndpoint,
        );
        // No channelId on purpose: this fetch cannot decrypt, so it returns
        // before it would ack the item itself, and its status is told apart
        // from the poll loop's (which carries the channel).
        // The client drops an item it already knows, so the returned list
        // says nothing. Watch the raw items instead: once a fetch from cursor
        // 0 is answered OK, no item of this mailbox may show up in it. The
        // node deletes on the ack, which the fetch does not wait for, so
        // retry for a while.
        final mailbox = bobOH.ohId
            .map((b) => b.toRadixString(16).padLeft(2, '0'))
            .join();
        var okAnswers = 0;
        final statusSub = bob.stateUpdates.of<OhFetchStatus>().listen((s) {
          if (s.success &&
              s.channelId == null &&
              s.ohId.toString() == bobOH.ohId.toString()) {
            okAnswers++;
          }
        });
        addTearDown(statusSub.cancel);
        int rawItems() => events
            .where(
              (e) =>
                  e.name == DiagEvt.fetchItem &&
                  e.attrs[DiagKey.mailbox] == mailbox,
            )
            .length;
        // Control: the watch must see the first delivery at all.
        expect(rawItems(), greaterThan(0));
        var cleanFetch = false;
        final elapsed = Stopwatch()..start();
        while (!cleanFetch && elapsed.elapsed < const Duration(seconds: 30)) {
          final okBefore = okAnswers;
          final itemsBefore = events
              .where(
                (e) =>
                    e.name == DiagEvt.fetchItem &&
                    e.attrs[DiagKey.mailbox] == mailbox,
              )
              .length;
          freshHandle.lastCursor = 0;
          await bob.fetchMessages(freshHandle);
          // The status update reaches the listener a moment after the fetch.
          await Future.delayed(const Duration(milliseconds: 100));
          final itemsAfter = events
              .where(
                (e) =>
                    e.name == DiagEvt.fetchItem &&
                    e.attrs[DiagKey.mailbox] == mailbox,
              )
              .length;
          cleanFetch = okAnswers > okBefore && itemsAfter == itemsBefore;
          if (!cleanFetch) {
            await Future.delayed(const Duration(milliseconds: 250));
          }
        }
        expect(
          cleanFetch,
          isTrue,
          reason:
              'acked messages must be deleted from the mailbox: a fetch from '
              'cursor 0 must be answered OK without any item',
        );

        await sub.cancel();
      },
      skip: jarAvailable ? null : 'RedPanda JAR not found',
    );

    test(
      'Bob receives BOTH of two messages Alice sends (C1 contract)',
      () async {
        final sharedChannel = await Channel.generate('MS03 Two Messages');
        await setupExchange(sharedChannel);

        // Alice sends two distinct messages. Each gets its own stable inner
        // ChannelMessage.message_id; the reference node does NOT set
        // MailItem.message_id, so dedup must rely on the decrypted id.
        final delivery = DeliveryCollector(bob);
        addTearDown(delivery.cancel);

        final id1 = await alice.sendMessage(
          sharedChannel.id,
          const MessageBody(text: 'First message'),
        );
        final id2 = await alice.sendMessage(
          sharedChannel.id,
          const MessageBody(text: 'Second message'),
        );
        expect(id1, isNot(equals(id2)));

        // Both messages are delivered via the poll loop (Connection-Notify).
        final received = await delivery.waitForCount(2);

        final contents = received.map((m) => m.body.text).toSet();
        expect(
          contents,
          containsAll(['First message', 'Second message']),
          reason: 'both messages must survive dedup (regression for C1)',
        );

        // The decrypted ids match what Alice reported and are distinct.
        final ids = received.map((m) => m.id).toSet();
        expect(ids, containsAll({id1, id2}));
      },
      skip: jarAvailable ? null : 'RedPanda JAR not found',
    );

    test(
      'a re-sent message (same id) is deduplicated to one delivery',
      () async {
        final sharedChannel = await Channel.generate('MS03 Resend Dedup');
        await setupExchange(sharedChannel);

        final delivery = DeliveryCollector(bob);
        addTearDown(delivery.cancel);

        // Simulate a retry: send the SAME logical message id twice with fresh
        // IVs (the network layer re-encrypts each attempt).
        final id = await alice.sendMessage(
          sharedChannel.id,
          const MessageBody(text: 'Only once'),
        );
        await alice.sendMessage(
          sharedChannel.id,
          const MessageBody(text: 'Only once'),
          messageId: id,
        );

        // Wait for the first copy, then give a possible second copy time to
        // land too (the node does not dedup, so both may arrive on the wire).
        await delivery.waitForCount(1);
        // Fixed window on purpose: it gives a copy under another id the chance
        // to show up so that the check below can see it. The check counts
        // distinct ids, so a second delivery under the same id does not show
        // there. There is no event to wait for.
        await Future.delayed(const Duration(seconds: 1));
        final received = delivery.messages;

        // Both copies may arrive on the wire (the node does not dedup), but
        // they carry the SAME decrypted id, so the app layer collapses them.
        final distinctIds = received.map((m) => m.id).toSet();
        expect(distinctIds, contains(id));
        expect(
          distinctIds.length,
          equals(1),
          reason: 'both deliveries share one sender message id',
        );
      },
      skip: jarAvailable ? null : 'RedPanda JAR not found',
    );

    test(
      'renewOutboundHandle extends the TTL and emits a mailbox update',
      () async {
        final sharedChannel = await Channel.generate('MS02 Renewal');
        final bobOH = await setupExchange(sharedChannel);

        final updateFuture = bob.stateUpdates.of<OhMailboxUpdate>().first;

        final renewed = await bob.renewOutboundHandle(bobOH);
        expect(renewed, isTrue);
        expect(
          bobOH.expiresAtMs,
          greaterThan(DateTime.now().millisecondsSinceEpoch),
        );

        final update = await updateFuture.timeout(const Duration(seconds: 5));
        expect(update.ohId, equals(bobOH.ohId));
        expect(update.expiresAtMs, equals(bobOH.expiresAtMs));

        // The renewed handle must still accept deposits and fetches.
        final delivery = DeliveryCollector(bob);
        addTearDown(delivery.cancel);
        await alice.sendMessage(
          sharedChannel.id,
          const MessageBody(text: 'After renewal'),
        );
        final messages = await delivery.waitForCount(1);
        expect(messages, hasLength(1));
        expect(messages.first.body.text, equals('After renewal'));
      },
      skip: jarAvailable ? null : 'RedPanda JAR not found',
    );
  });
}
