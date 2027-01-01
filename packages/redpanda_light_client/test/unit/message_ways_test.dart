import 'dart:typed_data';

import 'package:hex/hex.dart';
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/attempt_ways.dart';
import 'package:redpanda_light_client/src/client/lost_mailbox_search.dart';
import 'package:redpanda_light_client/src/crypto/ratchet.dart';
import 'package:redpanda_light_client/src/crypto/channel_message.dart';
import 'package:redpanda_light_client/src/domain/message_body.dart';
import 'package:redpanda_light_client/src/domain/message_way.dart';
import 'package:redpanda_light_client/src/domain/oh_descriptor.dart';
import 'package:redpanda_light_client/src/domain/reaction.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:redpanda_light_client/src/domain/reverse_garlic_block.dart';
import 'package:redpanda_light_client/src/domain/routing_ack.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';
import 'package:redpanda_light_client/src/garlic/garlic_builder.dart';
import 'package:redpanda_light_client/src/generated/outbound.pb.dart'
    show MailItem;
import 'package:redpanda_light_client/src/network/active_peer.dart';

import '../helpers/derived_registration.dart';
import '../helpers/scripted_node.dart';
import '../helpers/wait_for.dart';

final channelKey = List<int>.filled(32, 7);

void main() {
  setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
  tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

  /// One node, hosting the own mailbox and the first partner mailbox.
  Future<(ScriptedNetwork, List<StateUpdate>)> start({String? rgbHex}) async {
    final net = await ScriptedNetwork.start();
    addTearDown(net.client.disconnect);
    final updates = <StateUpdate>[];
    net.client.stateUpdates.listen(updates.add);
    net.client.addChannelKeys(
      'chan',
      channelKey,
      counterpartOhSet: [
        for (final (i, endpoint) in ['node0:5000', 'elsewhere:1'].indexed)
          OHDescriptor(
            serverEndpoint: endpoint,
            handleId: List<int>.filled(20, 9 + i),
            authPublicKey: Uint8List(32),
          ),
      ],
      pendingRgbHex: rgbHex,
      isChannelCreator: true,
    );
    await net.client.restoreOutboundHandle(
      await derivedRegistration(
        channelId: 'chan',
        serverEndpoint: 'node0:5000',
      ),
    );
    return (net, updates);
  }

  /// The one update of type [T], once it is there.
  Future<T> one<T extends StateUpdate>(List<StateUpdate> updates) async {
    await waitFor(() => updates.whereType<T>().isNotEmpty);
    return updates.whereType<T>().single;
  }

  Set<String> relayIds(ScriptedNetwork net) => {
    for (final hop in net.relays) HEX.encode(hop.nodeId),
  };

  test(
    'each copy is reported with its way, then what its receipt said',
    () async {
      final (net, updates) = await start();
      final node = net.nodes.single;
      final host = HEX.encode(node.hop.nodeId);

      final id = await net.client.sendMessage(
        'chan',
        const MessageBody(text: 'hello'),
      );
      await waitFor(() => node.garlic.length == 2);

      final ways = await one<MessageWaysUpdate>(updates);
      expect(ways.channelId, 'chan');
      expect(ways.messageIdHex, id);
      final [first, second] = ways.ways;
      expect((first.index, first.entryId), (0, host));
      expect(first.mailboxId, '09' * 20);
      expect((first.endsAtHost, first.hostId), (true, host));
      // relays only: the host is not among the stations
      expect(first.stationIds, isNotEmpty);
      expect(relayIds(net), containsAll(first.stationIds));
      expect((first.asksReceipt, first.viaReplyPath), (true, false));
      expect((second.index, second.mailboxId), (1, '0a' * 20));
      expect((second.endsAtHost, second.hostId), (false, null));
      expect(second.asksReceipt, isTrue);
      final sent = await net.peeled();
      final copy = sent.singleWhere((p) => p.ohId.first == 9);
      expect(copy.route, [...first.stationIds, host]);

      node.mailbox.add(
        MailItem(
          sessionTag: copy.ackTag,
          payload: const RoutingAck(
            timestampMs: 1234,
            status: RoutingAck.statusMailboxFull,
          ).encode(),
        ),
      );
      await net.client.fetchMessages(
        await derivedRegistration(
          channelId: 'chan',
          serverEndpoint: 'node0:5000',
        ),
      );

      final result = await one<MessageWayResult>(updates);
      expect(result.attemptId, ways.attemptId);
      expect(result.messageIdHex, id);
      expect(result.index, 0);
      expect(result.status, RoutingAck.statusMailboxFull);
      expect(result.serverTimeMs, 1234);
    },
  );

  test('a receipt which does not come is a result too', () async {
    final (net, updates) = await start();
    await net.client.sendMessage('chan', const MessageBody(text: 'hello'));

    net.client.reapExpiredAcksForTesting(
      DateTime.now().millisecondsSinceEpoch + 100000,
    );

    await waitFor(() => updates.whereType<MessageWayResult>().length == 2);
    final ways = await one<MessageWaysUpdate>(updates);
    for (final result in updates.whereType<MessageWayResult>()) {
      expect((result.status, result.serverTimeMs), (null, null));
      expect(result.attemptId, ways.attemptId);
    }
  });

  test('a copy over the reply block says so', () async {
    final (probe, _) = await start();
    final block = ReverseGarlicBlock(
      expiryTs: DateTime.now()
          .add(const Duration(hours: 1))
          .millisecondsSinceEpoch,
      sessionTag: List<int>.filled(16, 3),
      ohId: List<int>.filled(20, 9),
      hops: [for (final hop in probe.relays) hop.asGarlicHop],
    );
    final (net, updates) = await start(rgbHex: HEX.encode(block.serialize()));

    await net.client.sendMessage('chan', const MessageBody(text: 'hello'));

    final way = (await one<MessageWaysUpdate>(updates)).ways.single;
    expect((way.viaReplyPath, way.mailboxId), (true, '09' * 20));
    expect(way.entryId, HEX.encode(net.nodes.single.hop.nodeId));
    expect(way.stationIds, [
      for (final hop in block.hops) HEX.encode(hop.nodeId),
    ]);
    // Three hops, none of them the host: the last could be it.
    expect(way.endsAtHost, isNull);
  });

  test('a reply block ends at the host if longer than ours or known to', () {
    final reported = <StateUpdate>[];
    MessageWay replyOver(List<String> hops, String? host) {
      AttemptWays('chan', 'id', reported.add)
        ..addReply(
          entryId: 'e',
          hopIds: hops,
          mailboxId: 'm',
          hostId: host,
          ownLength: 3,
          asksReceipt: true,
        )
        ..handedOver();
      return (reported.removeLast() as MessageWaysUpdate).ways.single;
    }

    final long = replyOver(['a', 'b', 'c', 'd'], null);
    expect(long.stationIds, ['a', 'b', 'c']);
    expect((long.hostId, long.endsAtHost), ('d', true));
    final known = replyOver(['a', 'b', 'h'], 'h');
    expect(known.stationIds, ['a', 'b']);
    expect(known.endsAtHost, isTrue);
    final open = replyOver(['a', 'b', 'c'], 'h');
    expect(open.stationIds, ['a', 'b', 'c']);
    expect((open.hostId, open.endsAtHost), ('h', null));
  });

  test('a path whose only hop is the host has no station', () {
    final reported = <StateUpdate>[];
    AttemptWays('chan', 'id', reported.add)
      ..add(
        index: 1,
        entryId: 'h',
        hopIds: ['h'],
        mailboxId: 'm',
        hostId: 'h',
        closed: false,
        asksReceipt: false,
      )
      ..handedOver();

    final way = (reported.single as MessageWaysUpdate).ways.single;
    expect(way.stationIds, isEmpty);
    expect((way.hostId, way.endsAtHost), ('h', true));
  });

  test('a result which comes first waits for the ways', () {
    final reported = <StateUpdate>[];
    final attempt = AttemptWays('chan', 'id', reported.add)
      ..add(
        index: 0,
        entryId: 'e',
        hopIds: ['a'],
        mailboxId: 'm',
        hostId: null,
        closed: false,
        asksReceipt: true,
      );

    attempt.result(0, status: 0, serverTimeMs: 5);
    expect(reported, isEmpty);
    attempt.handedOver();

    expect(reported, [isA<MessageWaysUpdate>(), isA<MessageWayResult>()]);
    attempt.handedOver();
    expect(reported, hasLength(2));
  });

  test('the repeated search waits longer each time and gives up', () {
    var now = Duration.zero;
    final search = LostMailboxSearch(() => now)..open('chan');
    final at = <int>[];
    for (var second = 0; second < 8 * 24 * 3600; second += 30) {
      now = Duration(seconds: second);
      if (search.takeDue().isNotEmpty) {
        at.add(second);
        search.looked('chan');
      }
    }

    expect(at.take(5), [30, 90, 210, 450, 930]);
    expect(at[at.length - 1] - at[at.length - 2], 30 * 60);
    expect(at.last, lessThan(7 * 24 * 3600));

    search
      ..open('chan')
      ..close('chan');
    now += const Duration(hours: 1);
    expect(search.takeDue(), isEmpty);
  });

  group('side receipts:', () {
    /// A contact with three mailboxes; [ownCount] own ones on the one node.
    Future<_Chat> chatWith({int ownCount = 3}) async {
      final net = await ScriptedNetwork.start();
      addTearDown(net.client.disconnect);
      final updates = <StateUpdate>[];
      net.client.stateUpdates.listen(updates.add);
      net.client.addChannelKeys(
        'chan',
        channelKey,
        counterpartOhSet: [
          for (var i = 0; i < 3; i++)
            OHDescriptor(
              serverEndpoint: 'elsewhere$i:1',
              handleId: List<int>.filled(20, 9 + i),
              authPublicKey: Uint8List(32),
            ),
        ],
        isChannelCreator: true,
        // for the lookup of an expired mailbox
        channelSecret: List<int>.filled(32, 5),
      );
      final own = <OHRegistration>[];
      for (var i = 0; i < ownCount; i++) {
        own.add(
          await derivedRegistration(
            channelId: 'chan',
            serverEndpoint: 'node0:5000',
          ),
        );
        await net.client.restoreOutboundHandle(own.last);
      }
      return _Chat(net, own, updates);
    }

    test(
      'each copy of a text asks for a receipt into an own mailbox of its own',
      () async {
        final chat = await chatWith();

        await chat.send();

        final copies = await chat.copies();
        expect(
          [for (final copy in copies) copy.ackOhId],
          [for (final oh in chat.own) HEX.encode(oh.ohId)],
        );
      },
    );

    test('two own mailboxes take the receipts in turn', () async {
      final chat = await chatWith(ownCount: 2);

      await chat.send();

      final [first, second] = [for (final oh in chat.own) HEX.encode(oh.ohId)];
      expect(
        [for (final copy in await chat.copies()) copy.ackOhId],
        [first, second, first],
      );
    });

    test('an announcement of mailboxes asks for one receipt', () async {
      final net = await ScriptedNetwork.start(nodeCount: 3);
      addTearDown(net.client.disconnect);
      net.client.addChannelKeys(
        'chan',
        channelKey,
        counterpartOhSet: [
          for (var i = 0; i < 3; i++)
            OHDescriptor(
              serverEndpoint: 'elsewhere$i:1',
              handleId: List<int>.filled(20, 9 + i),
              authPublicKey: Uint8List(32),
            ),
        ],
        isChannelCreator: true,
      );
      await net.client.restoreOutboundHandle(
        await derivedRegistration(
          channelId: 'chan',
          serverEndpoint: 'node0:5000',
        ),
      );

      // further own mailboxes, which the contact is told
      await net.client.sweepOhRedundancy();

      var copies = <PeeledPacket>[];
      for (var i = 0; copies.length < 3 && i < 100; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        copies = [
          for (final p in await net.peeled())
            if (p.ohId.isNotEmpty && p.ohId.first >= 9 && p.ohId.first < 12) p,
        ];
      }
      expect(copies.length, greaterThanOrEqualTo(3));
      final asked = copies.where((p) => p.ackTag != null);
      expect({for (final p in asked) p.ohId.first}, {9});
      expect(net.client.outstandingAcksForTesting, asked.length);
    });

    test('the word comparison asks for none', () async {
      final chat = await chatWith();

      await chat.net.client.sendPairing(
        'chan',
        commit: List<int>.filled(32, 1),
      );

      expect((await chat.copies()).map((c) => c.ackTag), everyElement(isNull));
      expect(chat.net.client.outstandingAcksForTesting, 0);
    });

    /// The lookups of the contact sent so far.
    Future<int> lookups(_Chat chat) async => (await chat.net.peeled())
        .where((p) => p.cmd == GarlicBuilder.cmdRecordLookup)
        .length;

    /// A side copy stored, the first copy in an expired mailbox, and the
    /// first round of lookups, today's and yesterday's, unanswered.
    Future<_Chat> deadEnd({required bool storedFirst}) async {
      final chat = await chatWith();
      await chat.send();
      final copies = await chat.copies();
      final answers = [
        (copies[2], RoutingAck.statusStored),
        (copies[0], RoutingAck.statusHandleExpired),
      ];
      for (final (copy, status) in storedFirst ? answers : answers.reversed) {
        chat.answer(copy, status);
        await chat.fetch();
      }
      for (var sent = 0; sent < 2; sent = await lookups(chat)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      return chat;
    }

    /// Runs poll cycles, a minute on.
    Future<void> later(_Chat chat) async {
      chat.net.clockOffset += const Duration(minutes: 2);
      chat.net.elapsedOffset += const Duration(minutes: 2);
      await chat.net.client.runPollCycleForTesting();
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }

    for (final storedFirst in [true, false]) {
      test('a dead first mailbox is searched again '
          '(${storedFirst ? 'stored' : 'expired'} first)', () async {
        final chat = await deadEnd(storedFirst: storedFirst);
        // the first cycle also publishes, which reads the record itself
        await later(chat);
        final before = await lookups(chat);

        await later(chat);

        expect(await lookups(chat), greaterThan(before));
      });
    }

    test('and not once the set of the contact changed', () async {
      final chat = await deadEnd(storedFirst: true);
      expect(
        chat.net.client.learnCounterpartSetForTesting('chan', [
          OHDescriptor(
            serverEndpoint: 'moved:1',
            handleId: List<int>.filled(20, 20),
            authPublicKey: Uint8List(32),
          ),
        ]),
        isTrue,
      );
      await later(chat);
      final before = await lookups(chat);

      await later(chat);

      expect(await lookups(chat), before);
    });

    test('a turn without a lookup stays due', () async {
      final chat = await deadEnd(storedFirst: true);
      await later(chat);
      final before = await lookups(chat);

      // Due, but the last lookup is too recent for another one.
      chat.net.elapsedOffset += const Duration(minutes: 2);
      await chat.net.client.runPollCycleForTesting();
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(await lookups(chat), before);
      chat.net.clockOffset += const Duration(minutes: 1);
      await chat.net.client.runPollCycleForTesting();

      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(await lookups(chat), greaterThan(before));
    });

    test('a confirmation of the contact ends the search', () async {
      final chat = await deadEnd(storedFirst: true);
      await later(chat);
      final partner = await RatchetSession.create(
        channelKey: channelKey,
        isChannelCreator: false,
      );
      chat.net.nodes.single.mailbox.add(
        MailItem(
          payload: await partner.encrypt(
            ChannelMessage(
              messageId: Uint8List.fromList(List<int>.filled(16, 8)),
              timestampMs: 1,
              content: '',
              ackMessageId: Uint8List.fromList(List<int>.filled(16, 1)),
            ),
            'chan',
          ),
        ),
      );
      await chat.net.client.fetchMessages(chat.own.first);
      await waitFor(
        () => chat.updates.whereType<ChannelAckUpdate>().isNotEmpty,
      );
      final before = await lookups(chat);

      await later(chat);

      expect(await lookups(chat), before);
    });

    test('a removed chat takes its search with it', () async {
      final chat = await deadEnd(storedFirst: true);
      await later(chat);

      await chat.net.client.removeChannel('chan');
      // The same chat again, with everything a lookup needs.
      chat.net.client.addChannelKeys(
        'chan',
        channelKey,
        isChannelCreator: true,
        channelSecret: List<int>.filled(32, 5),
      );
      await chat.net.client.restoreOutboundHandle(chat.own.first);
      await later(chat);
      final before = await lookups(chat);
      await later(chat);

      expect(await lookups(chat), before);
    });

    test('with one own mailbox all receipts go there', () async {
      final chat = await chatWith(ownCount: 1);

      await chat.send();

      final copies = await chat.copies();
      expect(
        {for (final copy in copies) copy.ackOhId},
        {HEX.encode(chat.own.single.ohId)},
      );
    });

    test('a reaction asks for one receipt', () async {
      final chat = await chatWith();

      await chat.net.client.sendMessage(
        'chan',
        MessageBody(
          text: '',
          reaction: Reaction(
            target: '01' * 16,
            kind: ReactionKind.values.first,
          ),
        ),
      );

      final copies = await chat.copies();
      expect(
        [for (final copy in copies) copy.ackTag != null],
        [true, false, false],
      );
    });

    test('a text too large for a receipt goes without any', () async {
      final chat = await chatWith();
      var length = 100;
      // The largest text which still goes out.
      while (true) {
        await chat.send('a' * length);
        if (chat.net.client.outstandingAcksForTesting == 0) break;
        for (final copy in await chat.copies()) {
          chat.answer(copy, RoutingAck.statusStored);
        }
        await chat.fetch();
        chat.net.nodes.single.garlic.clear();
        length += 50;
      }

      final copies = await chat.copies();
      expect(copies, hasLength(3));
      expect(copies.map((c) => c.ackTag), everyElement(isNull));
    });

    test('a side receipt confirms the message, and the silence of the first '
        'copy re-sends it no more than the app decides', () async {
      final chat = await chatWith();
      final id = await chat.send();
      final copies = await chat.copies();

      chat.answer(copies[1], RoutingAck.statusStored);
      await chat.fetch();

      final ack = chat.acks.single;
      expect((ack.messageIdHex, ack.status), (id, RoutingAck.statusStored));
      expect(chat.results.single.index, 1);
      // Copy 2 stays silent as well as copy 0: only copy 0 says so.
      chat.expire();
      await waitFor(() => chat.results.length == 3);
      expect(chat.acks.where((a) => a.timedOut), hasLength(1));
    });

    test(
      'a side receipt which is missing re-sends nothing and blames no hop',
      () async {
        final chat = await chatWith();
        await chat.send();
        final copies = await chat.copies();
        chat.answer(copies[0], RoutingAck.statusStored);
        await chat.fetch();
        final before = chat.failures();

        chat.expire();

        await waitFor(() => chat.results.length == 3);
        expect(chat.acks, hasLength(1));
        expect(chat.failures(), before);
      },
    );

    for (final status in [
      RoutingAck.statusMailboxFull,
      RoutingAck.statusRejected,
      RoutingAck.statusHandleExpired,
    ]) {
      test(
        'status $status of a side copy is only a result of its way',
        () async {
          final chat = await chatWith();
          await chat.send();
          final copies = await chat.copies();

          chat.answer(copies[2], status);
          await chat.fetch();

          expect(
            (chat.results.single.index, chat.results.single.status),
            (2, status),
          );
          expect(chat.acks, isEmpty);
        },
      );
    }

    test(
      'an expired side mailbox is searched while nothing is stored',
      () async {
        final chat = await chatWith();
        await chat.send();
        final copies = await chat.copies();

        chat.answer(copies[1], RoutingAck.statusHandleExpired);
        await chat.fetch();

        await waitFor(() => chat.net.client.outstandingLookupsForTesting > 0);
      },
    );

    test('and not once a copy is stored', () async {
      final chat = await chatWith();
      await chat.send();
      final copies = await chat.copies();

      chat.answer(copies[0], RoutingAck.statusStored);
      chat.answer(copies[1], RoutingAck.statusHandleExpired);
      await chat.fetch();

      // The lookup would be started before the result is reported.
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(chat.results, hasLength(2));
      expect(chat.net.client.outstandingLookupsForTesting, 0);
    });
  });
}

class _Chat {
  _Chat(this.net, this.own, this.updates);

  final ScriptedNetwork net;
  final List<OHRegistration> own;
  final List<StateUpdate> updates;

  List<RoutingAckUpdate> get acks =>
      updates.whereType<RoutingAckUpdate>().toList();
  List<MessageWayResult> get results =>
      updates.whereType<MessageWayResult>().toList();

  Future<String> send([String text = 'hello']) =>
      net.client.sendMessage('chan', MessageBody(text: text));

  /// The three copies, in the order of the contact's mailboxes.
  Future<List<PeeledPacket>> copies() async {
    await waitFor(() => net.nodes.single.garlic.length >= 3);
    final all = await net.peeled();
    return [
      for (var i = 0; i < 3; i++)
        all.lastWhere((p) => p.ohId.isNotEmpty && p.ohId.first == 9 + i),
    ];
  }

  int _answered = 0;

  void answer(PeeledPacket copy, int status) {
    _answered++;
    net.nodes.single.mailbox.add(
      MailItem(
        sessionTag: copy.ackTag,
        payload: RoutingAck(timestampMs: 1234, status: status).encode(),
      ),
    );
  }

  /// Fetches the answers and waits until each is reported.
  Future<void> fetch() async {
    await net.client.fetchMessages(own.first);
    await waitFor(() => results.length >= _answered);
  }

  void expire() => net.client.reapExpiredAcksForTesting(
    DateTime.now().millisecondsSinceEpoch + 100000,
  );

  /// Failures counted against all relays.
  int failures() {
    final ids = {for (final hop in net.relays) HEX.encode(hop.nodeId)};
    return net.client.nodeScorerForTesting
        .snapshot()
        .where((s) => ids.contains(s.nodeIdHex))
        .fold(0, (sum, s) => sum + s.failureCount);
  }
}
