import 'dart:async';

import 'package:test/test.dart';

import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:redpanda_light_client/src/generated/outbound.pb.dart'
    hide RoutingAck;
import 'package:redpanda_light_client/src/network/active_peer.dart';

import '../helpers/scripted_node.dart';
import '../helpers/t234_mailboxes.dart';
import '../helpers/wait_for.dart';

void main() {
  setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
  tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

  group('a node that refuses a registration', () {
    test('is not asked again in the same pass when the clock steps '
        'back', () async {
      final net = await network();
      final node = net.nodes.single..registerStatus = Status.OH_ID_MISMATCH;
      node.onRegistration = () {
        net.clockOffset -= const Duration(hours: 1);
        // Ends a loop that would not end by itself.
        if (node.registrations.length > 3) node.registerStatus = Status.OK;
      };
      net.client.addChannelKeys('chan', channelKey, isChannelCreator: true);
      await net.client.restoreOutboundHandle(
        await mailbox(derived: true, channelId: 'other'),
      );
      await net.client.sweepOhRedundancy();
      net.clockOffset = const Duration(minutes: 2);
      await net.client.sweepOhRedundancy();

      // One for 'chan'; 'other' has no channel here.
      expect(node.registrations, hasLength(1));
    });

    void channels(ScriptedNetwork net, int count) {
      for (var i = 0; i < count; i++) {
        net.client.addChannelKeys('chan$i', channelKey, isChannelCreator: true);
      }
    }

    Future<void> previousMailboxes(ScriptedNetwork net, int count) async {
      for (var i = 0; i < count; i++) {
        await net.client.restoreOutboundHandle(
          await mailbox(derived: false, channelId: 'chan$i', fill: i + 1),
        );
      }
    }

    int derived(ScriptedNetwork net, String channelId) => net
        .client
        .registeredOutboundHandles
        .where((oh) => oh.channelId == channelId && oh.isDerived)
        .length;

    for (final status in [Status.RATE_LIMIT, Status.INVALID_TIMESTAMP]) {
      test('with $status is passed over, in every channel of the sweep, and '
          'asked again on the next', () async {
        final net = await network(nodes: 3);
        net.nodes.first.registerStatus = status;
        channels(net, 4);
        await previousMailboxes(net, 4);

        await net.client.sweepOhRedundancy();

        expect(net.nodes.first.registrations, hasLength(1));
        for (var i = 0; i < 4; i++) {
          expect(derived(net, 'chan$i'), 2, reason: 'chan$i');
        }

        net.clockOffset = const Duration(minutes: 2);
        await net.client.sweepOhRedundancy();
        expect(net.nodes.first.registrations, hasLength(2));

        net.nodes.first.registerStatus = Status.OK;
        net.clockOffset = const Duration(minutes: 4);
        await net.client.sweepOhRedundancy();
        expect(derived(net, 'chan3'), 3);
      });
    }

    test('everywhere: one registration per node and sweep, however many '
        'channels', () async {
      final net = await network(nodes: 2);
      for (final node in net.nodes) {
        node.registerStatus = Status.RATE_LIMIT;
      }
      channels(net, 20);
      await previousMailboxes(net, 20);

      await net.client.sweepOhRedundancy();
      expect(net.registrationCount, 2);
      net.clockOffset = const Duration(minutes: 2);
      await net.client.sweepOhRedundancy();
      expect(net.registrationCount, 4);
    });
  });

  group('failover', () {
    Future<OHRegistration> channel(
      ScriptedNetwork net, {
      String endpoint = 'node0:5000',
    }) async {
      net.client.addChannelKeys(
        'chan',
        channelKey,
        counterpartOhSet: [await counterpart(derived: true)],
        isChannelCreator: true,
      );
      final oh = await mailbox(derived: true, endpoint: endpoint);
      await net.client.restoreOutboundHandle(oh);
      return oh;
    }

    Future<void> fetch(
      ScriptedNetwork net,
      OHRegistration oh,
      int times,
    ) async {
      for (var i = 0; i < times; i++) {
        await net.client.fetchMessages(oh);
      }
      await Future.delayed(const Duration(milliseconds: 500));
    }

    test('passes over a refusing node to the next one', () async {
      final net = await network(nodes: 3);
      final oh = await channel(net);
      net.nodes[0].fetchStatus = Status.INVALID_SIGNATURE;
      net.nodes[1].registerStatus = Status.BAD_REQUEST;
      await fetch(net, oh, 3);

      await waitFor(() => !holds(net.client, oh), description: 'moved');
      expect(net.nodes[1].registrations, hasLength(1));
      expect(net.nodes[2].registrations, hasLength(1));
      expect(
        net.client.registeredOutboundHandles.single.serverEndpoint,
        'node2:5000',
      );
    });

    test('with an unreachable host and a refused replacement is tried once a '
        'minute, not with every fetch', () async {
      final net = await network();
      final oh = await channel(net, endpoint: 'gone:1');
      net.nodes.single.registerStatus = Status.BAD_REQUEST;

      await fetch(net, oh, 12);
      await waitFor(() => net.registrationCount >= 1);
      expect(net.registrationCount, 1);
      net.clockOffset = const Duration(minutes: 2);
      await fetch(net, oh, 12);
      await waitFor(() => net.registrationCount >= 2);
      expect(net.registrationCount, 2);
      expect(holds(net.client, oh), isTrue);
    });

    test('keeps the old mailbox until a new node confirms', () async {
      final net = await network();
      final oh = await channel(net, endpoint: 'gone:1');
      final node = net.nodes.single..answersRegistration = false;
      final before = node.connections;

      await fetch(net, oh, 3);
      // Shorter than the time to the first poll, which would add a fourth
      // failure and so hide a higher threshold.
      await waitFor(
        () => node.registrations.isNotEmpty,
        timeout: const Duration(seconds: 1),
        description: 'the registration after the third failure',
      );
      expect(node.registrations, hasLength(1));
      // Until the client has given up waiting for the answer.
      await gaveUp(net, [node], [before]);
      expect(holds(net.client, oh), isTrue);

      node.answersRegistration = true;
      net.clockOffset = const Duration(minutes: 2);
      // The connection no longer waits for the lost answer.
      net.elapsedOffset = const Duration(seconds: 31);
      await fetch(net, oh, 1);
      await waitFor(() => !holds(net.client, oh), description: 'moved');
    });

    test('passes over a silent node to the next one', () async {
      final net = await network(nodes: 2);
      final oh = await channel(net, endpoint: 'gone:1');
      ScriptedNode? front;
      for (final node in net.nodes) {
        node.onRegistration = () {
          front ??= node;
          node.answersRegistration = node != front;
        };
      }

      await fetch(net, oh, 3);
      await waitFor(
        () => !holds(net.client, oh),
        timeout: const Duration(seconds: 20),
        description: 'moved',
      );
      expect(net.nodes.map((n) => n.registrations.length), [1, 1]);
      expect(
        net.client.registeredOutboundHandles.single.serverEndpoint,
        net.nodes.firstWhere((n) => n != front).endpoint,
      );
    });

    /// A derived mailbox of 'chan' on each of [endpoints]; the first is on the
    /// host that goes away.
    Future<List<OHRegistration>> mailboxes(
      ScriptedNetwork net,
      List<String> endpoints,
    ) async {
      final first = await channel(net, endpoint: endpoints.first);
      final rest = [
        for (final endpoint in endpoints.skip(1))
          await mailbox(derived: true, endpoint: endpoint),
      ];
      for (final oh in rest) {
        await net.client.restoreOutboundHandle(oh);
      }
      return [first, ...rest];
    }

    String movedTo(ScriptedNetwork net, List<OHRegistration> before) => net
        .client
        .registeredOutboundHandles
        .singleWhere((oh) => !before.contains(oh))
        .serverEndpoint!;

    test('takes the node without a mailbox of the channel', () async {
      final net = await network(nodes: 3);
      final all = await mailboxes(net, ['gone:1', 'node0:5000', 'node1:5000']);
      await fetch(net, all.first, 3);

      await waitFor(() => !holds(net.client, all.first), description: 'moved');
      expect(movedTo(net, all), 'node2:5000');
      expect(net.registrationCount, 1);
    });

    test('takes an occupied node when no other one is left', () async {
      final net = await network(nodes: 2);
      final all = await mailboxes(net, ['gone:1', 'node0:5000', 'node1:5000']);
      await fetch(net, all.first, 3);

      await waitFor(() => !holds(net.client, all.first), description: 'moved');
      expect(net.registrationCount, 1);
    });

    // Three mailboxes a channel below: the sweep has none to add, so every
    // registration is a failover's.

    /// One minute later, a further failing fetch of each of [old].
    Future<void> later(ScriptedNetwork net, List<OHRegistration> old) async {
      net.clockOffset += const Duration(minutes: 2);
      net.elapsedOffset += const Duration(minutes: 2);
      for (final oh in old) {
        await net.client.fetchMessages(oh);
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }

    test('takes an occupied node when the free one keeps refusing', () async {
      final net = await network(nodes: 2);
      final all = await mailboxes(net, ['gone:1', 'node0:5000', 'node0:5000']);
      net.nodes.last.registerStatus = Status.BAD_REQUEST;
      await fetch(net, all.first, 3);
      for (var i = 0; i < 4; i++) {
        await later(net, [all.first]);
      }
      expect(holds(net.client, all.first), isTrue);
      await waitFor(() => net.nodes.last.registrations.length >= 5);
      expect(net.nodes.map((n) => n.registrations.length), [0, 5]);

      await later(net, [all.first]);
      await waitFor(() => !holds(net.client, all.first), description: 'moved');
      expect(movedTo(net, all), 'node0:5000');
      expect(net.nodes.map((n) => n.registrations.length), [1, 6]);
    });

    test('counts the refusals of the free node anew once the old mailbox '
        'answers a fetch', () async {
      final net = await network(nodes: 3);
      final host = net.nodes.first;
      final all = await mailboxes(net, [
        'node0:5000',
        'node1:5000',
        'node1:5000',
      ]);
      net.nodes.last.registerStatus = Status.BAD_REQUEST;
      Future<void> hostAway() async {
        host
          ..reachable = false
          ..destroy();
        await waitFor(() => net.client.activePeerAddresses.length == 2);
        await fetch(net, all.first, 3);
        await later(net, [all.first]);
        await later(net, [all.first]);
      }

      await hostAway();
      host.reachable = true;
      net.clockOffset += const Duration(minutes: 2);
      await net.client.addPeer(host.endpoint);
      await waitFor(() => net.client.activePeerAddresses.length == 3);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await net.client.fetchMessages(all.first);
      net.clockOffset += const Duration(minutes: 2);
      await hostAway();

      await waitFor(() => net.nodes.last.registrations.length >= 6);
      expect(net.nodes.last.registrations, hasLength(6));
      expect(net.client.registeredOutboundHandles, all);
    });

    test('waits for the free node that left a registration '
        'unanswered', () async {
      final net = await network(nodes: 2);
      final free = net.nodes.last..answersRegistration = false;
      final all = await mailboxes(net, ['gone:1', 'node0:5000', 'node0:5000']);
      final before = free.connections;
      await fetch(net, all.first, 3);
      // Until the client has given up waiting for the answer.
      await gaveUp(net, [free], [before]);
      expect(holds(net.client, all.first), isTrue);

      free.answersRegistration = true;
      await later(net, [all.first]);
      await waitFor(() => !holds(net.client, all.first), description: 'moved');
      expect(movedTo(net, all), 'node1:5000');
      expect(net.nodes.map((n) => n.registrations.length), [0, 2]);
    });

    /// A further channel [id] with a mailbox on a host that is gone and two
    /// on node0; returns the former.
    Future<OHRegistration> furtherChannel(
      ScriptedNetwork net,
      String id,
    ) async {
      net.client.addChannelKeys(
        id,
        channelKey,
        counterpartOhSet: [await counterpart(derived: true)],
        isChannelCreator: true,
      );
      final all = [
        for (final endpoint in ['gone:1', 'node0:5000', 'node0:5000'])
          await mailbox(derived: true, channelId: id, endpoint: endpoint),
      ];
      for (final oh in all) {
        await net.client.restoreOutboundHandle(oh);
      }
      return all.first;
    }

    test('of several channels wait for the free node that drops the '
        'connection at a registration', () async {
      final net = await network(nodes: 2);
      final free = net.nodes.last;
      var dropped = false;
      free.onRegistration = () {
        if (!dropped) free.destroy();
        dropped = true;
      };
      final dead = [
        for (var i = 0; i < 4; i++) await furtherChannel(net, 'chan$i'),
      ];
      for (var i = 0; i < 3; i++) {
        for (final oh in dead) {
          await net.client.fetchMessages(oh);
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(dead.where((oh) => holds(net.client, oh)), hasLength(4));

      net.clockOffset += const Duration(minutes: 2);
      await net.client.addPeer(free.endpoint);
      await redialed(net);
      await later(net, dead);
      await waitFor(
        () => !dead.any((oh) => holds(net.client, oh)),
        description: 'moved',
      );
      expect(net.nodes.map((n) => n.registrations.length), [0, 5]);
    });

    test('is put off once by many failing fetches within a minute', () async {
      final net = await network(nodes: 2);
      net.nodes.last.registerStatus = Status.BAD_REQUEST;
      final first = await furtherChannel(net, 'chan0');
      final second = await furtherChannel(net, 'chan1');
      await fetch(net, first, 3);
      // The free node is pausing now, so it is not asked.
      for (var i = 0; i < 12; i++) {
        await net.client.fetchMessages(second);
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(holds(net.client, second), isTrue);
      await waitFor(() => net.nodes.last.registrations.isNotEmpty);
      expect(net.nodes.map((n) => n.registrations.length), [0, 1]);

      // Four more put-offs are left.
      for (var i = 0; i < 4; i++) {
        await later(net, [second]);
      }
      expect(holds(net.client, second), isTrue);
      await later(net, [second]);
      await waitFor(() => !holds(net.client, second), description: 'moved');
      expect(net.nodes.map((n) => n.registrations.length), [1, 6]);
    });

    test('waits for the free node again after a failover that moved the '
        'mailbox', () async {
      final net = await network(nodes: 3);
      final all = await mailboxes(net, ['gone:1', 'node0:5000', 'node0:5000']);
      final target = net.nodes[1];
      target.registerStatus = Status.BAD_REQUEST;
      net.nodes[2].registerStatus = Status.BAD_REQUEST;
      await fetch(net, all.first, 3);
      for (var i = 0; i < 4; i++) {
        await later(net, [all.first]);
      }
      target.registerStatus = Status.OK;
      await later(net, [all.first]);
      await waitFor(() => !holds(net.client, all.first), description: 'moved');
      expect(movedTo(net, all), target.endpoint);

      final replacement = net.client.registeredOutboundHandles.singleWhere(
        (oh) => !all.contains(oh),
      );
      target
        ..reachable = false
        ..destroy();
      await waitFor(() => net.client.activePeerAddresses.length == 2);
      net.clockOffset += const Duration(minutes: 2);
      await fetch(net, replacement, 3);
      expect(holds(net.client, replacement), isTrue);
      expect(net.nodes.first.registrations, isEmpty);
    });

    test('of more channels than the free node takes in a minute all end on '
        'it', () async {
      final net = await network(nodes: 2);
      final free = net.nodes.last;
      var inWindow = 0;
      free.onRegistration = () {
        free.registerStatus = ++inWindow > 5 ? Status.RATE_LIMIT : Status.OK;
      };
      final dead = <OHRegistration>[];
      for (var i = 0; i < 7; i++) {
        net.client.addChannelKeys(
          'chan$i',
          channelKey,
          counterpartOhSet: [await counterpart(derived: true)],
          isChannelCreator: true,
        );
        for (final endpoint in ['gone:1', 'node0:5000', 'node0:5000']) {
          final oh = await mailbox(
            derived: true,
            channelId: 'chan$i',
            endpoint: endpoint,
          );
          await net.client.restoreOutboundHandle(oh);
          if (endpoint == 'gone:1') dead.add(oh);
        }
      }
      for (final oh in dead) {
        await fetch(net, oh, 3);
      }
      await waitFor(
        () => dead.where((oh) => holds(net.client, oh)).length <= 2,
      );
      expect(dead.where((oh) => holds(net.client, oh)), hasLength(2));

      inWindow = 0;
      await later(net, dead.where((oh) => holds(net.client, oh)).toList());
      await waitFor(
        () => !dead.any((oh) => holds(net.client, oh)),
        description: 'all moved',
      );
      expect(net.nodes.first.registrations, isEmpty);
    });

    test('does not count a mailbox of an earlier app version as '
        'occupying its node', () async {
      final net = await network(nodes: 2);
      final all = await mailboxes(net, ['gone:1', 'node0:5000', 'node0:5000']);
      all.add(await mailbox(derived: false, endpoint: 'node1:5000'));
      await net.client.restoreOutboundHandle(all.last);
      await fetch(net, all.first, 3);

      await waitFor(() => !holds(net.client, all.first), description: 'moved');
      expect(movedTo(net, all), 'node1:5000');
    });

    test('of several channels asks each silent node once', () async {
      final net = await network(nodes: 2);
      for (final node in net.nodes) {
        node.answersRegistration = false;
      }
      final all = <OHRegistration>[];
      for (var i = 0; i < 5; i++) {
        net.client.addChannelKeys(
          'chan$i',
          channelKey,
          counterpartOhSet: [await counterpart(derived: true)],
          isChannelCreator: true,
        );
        all.add(
          await mailbox(derived: true, channelId: 'chan$i', endpoint: 'gone:1'),
        );
        await net.client.restoreOutboundHandle(all.last);
      }
      final before = [for (final node in net.nodes) node.connections];
      for (final oh in all) {
        for (var i = 0; i < 3; i++) {
          await net.client.fetchMessages(oh);
        }
      }
      // Until the client has given up waiting for both answers, one after the
      // other.
      await gaveUp(net, net.nodes, before);
      // Most of the minute later, neither is asked again.
      net.clockOffset += const Duration(seconds: 40);
      for (final oh in all) {
        await net.client.fetchMessages(oh);
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));

      expect(net.nodes.map((n) => n.registrations.length), [1, 1]);
      expect(net.client.registeredOutboundHandles, all);
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('does not take over once the old mailbox answers a fetch '
        'again', () async {
      // The registration is answered only after the old host is back: it must
      // not time out before.
      final net = await network(
        nodes: 2,
        ohResponseTimeout: const Duration(seconds: 10),
      );
      final host = net.nodes.first;
      final other = net.nodes.last;
      final oh = await channel(net);
      host
        ..reachable = false
        ..destroy();
      await waitFor(() => net.client.activePeerAddresses.length == 1);
      var back = false;
      other.onRegistration = () {
        other.answersRegistration = false;
        final expiry = other.registrations.last.requestedExpiresAt;
        () async {
          host.reachable = true;
          net.clockOffset += const Duration(minutes: 2);
          await net.client.addPeer(host.endpoint);
          await waitFor(() => net.client.activePeerAddresses.length == 2);
          await Future<void>.delayed(const Duration(milliseconds: 200));
          await net.client.fetchMessages(oh);
          other.answerRegistration(Status.OK, expiresAtMs: expiry);
          back = true;
        }();
      };

      await fetch(net, oh, 3);
      await waitFor(() => back, description: 'the old host answered');
      await Future<void>.delayed(const Duration(milliseconds: 300));

      expect(host.fetches, isNotEmpty);
      expect(net.client.registeredOutboundHandles, [oh]);
    });

    test(
      'follows renewals that stay refused although fetching works',
      () async {
        final net = await network(nodes: 2);
        final oh = await channel(net);
        net.nodes.first.registerStatus = Status.INVALID_SIGNATURE;
        for (var i = 0; i < 3; i++) {
          expect(await net.client.renewOutboundHandle(oh), isFalse);
          await net.client.fetchMessages(oh);
        }

        await waitFor(() => !holds(net.client, oh), description: 'moved');
        expect(net.nodes.last.registrations, hasLength(1));
      },
    );
  });
}
