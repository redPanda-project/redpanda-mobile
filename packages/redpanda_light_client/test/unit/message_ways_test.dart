import 'dart:typed_data';

import 'package:hex/hex.dart';
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/attempt_ways.dart';
import 'package:redpanda_light_client/src/domain/message_body.dart';
import 'package:redpanda_light_client/src/domain/message_way.dart';
import 'package:redpanda_light_client/src/domain/oh_descriptor.dart';
import 'package:redpanda_light_client/src/domain/reverse_garlic_block.dart';
import 'package:redpanda_light_client/src/domain/routing_ack.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';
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
      expect(second.asksReceipt, isFalse);
      final sent = await net.peeled();
      final copy = sent.singleWhere((p) => p.ackTag != null);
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

    final result = await one<MessageWayResult>(updates);
    expect((result.index, result.status, result.serverTimeMs), (0, null, null));
    expect(result.attemptId, (await one<MessageWaysUpdate>(updates)).attemptId);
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
}
