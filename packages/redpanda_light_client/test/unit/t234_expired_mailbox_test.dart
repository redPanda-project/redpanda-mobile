import 'dart:async';

import 'package:fixnum/fixnum.dart' as fixnum;
import 'package:hex/hex.dart';
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/domain/oh_mailbox_update.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';
import 'package:redpanda_light_client/src/generated/outbound.pb.dart'
    hide RoutingAck;
import 'package:redpanda_light_client/src/network/active_peer.dart';

import '../helpers/scripted_node.dart';
import '../helpers/t234_mailboxes.dart';
import '../helpers/wait_for.dart';

void main() {
  setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
  tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

  group('an expired derived mailbox', () {
    Future<(ScriptedNetwork, List<OHRegistration>)> expired(
      List<String> endpoints, {
      int nodes = 3,
      bool coupled = false,
      // Expired already when restored; else it expires while the client runs.
      bool atRestore = false,
      Duration ohResponseTimeout = const Duration(seconds: 1),
    }) async {
      final net = await network(
        nodes: nodes,
        ohResponseTimeout: ohResponseTimeout,
      );
      net.client.addChannelKeys(
        'chan',
        channelKey,
        counterpartOhSet: coupled ? [await counterpart(derived: true)] : null,
        isChannelCreator: true,
      );
      final handles = [
        for (final endpoint in endpoints)
          await mailbox(
            derived: true,
            endpoint: endpoint,
            lifetime: Duration(hours: atRestore ? -1 : 1),
          ),
      ];
      for (final oh in handles) {
        await net.client.restoreOutboundHandle(oh);
        oh.expiresAtMs = DateTime.now()
            .subtract(const Duration(hours: 1))
            .millisecondsSinceEpoch;
      }
      return (net, handles);
    }

    Set<String> ids(Iterable<List<int>> all) => {
      for (final id in all) HEX.encode(id),
    };

    /// One sweep, [after] the previous one.
    Future<void> sweep(
      ScriptedNetwork net, {
      Duration after = const Duration(minutes: 2),
    }) async {
      net.clockOffset += after;
      net.elapsedOffset += after;
      await net.client.sweepOhRedundancy();
      await pumpEventQueue();
    }

    const beyondGrace = Duration(minutes: 11);

    List<String> removals(ScriptedNetwork net) {
      final removed = <String>[];
      net.client.stateUpdates.listen((update) {
        if (update is OwnOhRemovedUpdate) {
          removed.add(HEX.encode(update.ohId));
        }
      });
      return removed;
    }

    test('on a dead host is removed and replaced', () async {
      final (net, handles) = await expired([
        'gone:1',
        'node0:5000',
        'node1:5000',
      ]);
      final removed = removals(net);
      await sweep(net);
      expect(removed, isEmpty);
      await sweep(net, after: beyondGrace);

      expect(removed, [HEX.encode(handles.first.ohId)]);
      final own = net.client.registeredOutboundHandles;
      expect(own.map((oh) => oh.serverEndpoint).toSet(), {
        'node0:5000',
        'node1:5000',
        'node2:5000',
      });
      expect(own, hasLength(3));
      expect(holds(net.client, handles.first), isFalse);
      expect(net.registrationCount, 3); // two renewals, one replacement
    });

    test('alone on a dead host is replaced in the same pass', () async {
      final (net, handles) = await expired(['gone:1']);
      await sweep(net);
      await sweep(net, after: beyondGrace);
      expect(holds(net.client, handles.single), isFalse);
      expect(net.client.registeredOutboundHandles, hasLength(3));
    });

    test('on a live host is renewed, and none is added', () async {
      final (net, handles) = await expired([
        'node0:5000',
        'node1:5000',
        'node2:5000',
      ]);
      await net.client.sweepOhRedundancy();

      expect(
        ids(net.client.registeredOutboundHandles.map((oh) => oh.ohId)),
        ids(handles.map((oh) => oh.ohId)),
      );
      expect(net.registrationCount, 3);
      for (final oh in net.client.registeredOutboundHandles) {
        expect(
          oh.expiresAtMs,
          greaterThan(DateTime.now().millisecondsSinceEpoch),
        );
      }
    });

    test('renewed by another path during the sweep is kept', () async {
      final (net, handles) = await expired(['node0:5000'], nodes: 1);
      final node = net.nodes.single;
      node.answersRegistration = false;
      node.onRegistration = () {
        if (node.registrations.length < 2) return;
        node.answerRegistration(
          Status.OK,
          expiresAtMs: node.registrations.first.requestedExpiresAt,
        );
        node.answerRegistration(Status.RATE_LIMIT);
      };
      final removed = removals(net);
      final renewal = net.client.renewOutboundHandle(handles.single);
      await sweep(net);
      expect(await renewal, isTrue);
      expect(removed, isEmpty);
      expect(holds(net.client, handles.single), isTrue);
    });

    for (final status in [Status.INVALID_TIMESTAMP, Status.RATE_LIMIT]) {
      test('stays while its host answers $status', () async {
        final (net, handles) = await expired([
          'node0:5000',
          'node1:5000',
          'node2:5000',
        ]);
        for (final node in net.nodes) {
          node.registerStatus = status;
        }
        final removed = removals(net);
        await sweep(net);
        await sweep(net, after: beyondGrace);
        expect(removed, isEmpty);
        expect(net.client.registeredOutboundHandles, hasLength(handles.length));
      });
    }

    test('an answer of the host starts the grace period anew', () async {
      final (net, handles) = await expired(['node0:5000'], nodes: 2);
      final host = net.nodes.first..answersRegistration = false;
      await sweep(net);
      host
        ..answersRegistration = true
        ..registerStatus = Status.RATE_LIMIT;
      await sweep(net);
      host.answersRegistration = false;
      await sweep(net, after: beyondGrace);
      expect(holds(net.client, handles.single), isTrue);
    });

    test('stays while its host is out of reach for less than the grace '
        'period', () async {
      final (net, handles) = await expired(['gone:1']);
      final removed = removals(net);
      await sweep(net);
      await sweep(net, after: const Duration(minutes: 8));
      expect(removed, isEmpty);
      expect(holds(net.client, handles.single), isTrue);
    });

    test('expired already at restore, on a dead host, is replaced after a '
        'minute', () async {
      final (net, handles) = await expired(['gone:1'], atRestore: true);
      final removed = removals(net);
      await sweep(net);
      expect(removed, isEmpty);
      await sweep(net);
      expect(removed, [HEX.encode(handles.single.ohId)]);
    });

    test('expired again after a renewal gets the full grace period', () async {
      // Four nodes: one stays free for a replacement.
      final (net, handles) = await expired(
        ['node0:5000'],
        nodes: 4,
        atRestore: true,
      );
      final removed = removals(net);
      await sweep(net); // renewed
      handles.single.expiresAtMs = DateTime.now()
          .subtract(const Duration(hours: 1))
          .millisecondsSinceEpoch;
      net.nodes.first
        ..reachable = false
        ..destroy();
      await waitFor(() => net.client.activePeerAddresses.length == 3);
      await sweep(net);
      await sweep(net);
      expect(removed, isEmpty);
      expect(holds(net.client, handles.single), isTrue);
    });

    test('valid again after an expired restore gets the full grace '
        'period', () async {
      final (net, handles) = await expired(
        ['gone:1'],
        nodes: 4,
        atRestore: true,
      );
      final removed = removals(net);
      handles.single.expiresAtMs = DateTime.now()
          .add(const Duration(days: 1))
          .millisecondsSinceEpoch;
      await sweep(net);
      handles.single.expiresAtMs = DateTime.now()
          .subtract(const Duration(hours: 1))
          .millisecondsSinceEpoch;
      await sweep(net);
      await sweep(net);
      expect(removed, isEmpty);
      expect(holds(net.client, handles.single), isTrue);
    });

    test('stays while no other node can take over', () async {
      final (net, handles) = await expired(['node0:5000'], nodes: 1);
      net.nodes.single.answersRegistration = false;
      final removed = removals(net);
      await sweep(net);
      await sweep(net, after: beyondGrace);
      expect(removed, isEmpty);
      expect(holds(net.client, handles.single), isTrue);
    });

    test('a silent host is asked once per sweep, and its mailboxes move to '
        'other nodes', () async {
      final (net, handles) = await expired([
        'node0:5000',
        'node0:5000',
      ], nodes: 4);
      final host = net.nodes.first
        ..answersRegistration = false
        ..answersFetch = false;
      await sweep(net);
      expect(host.registrations, hasLength(1));
      // The dropped connection is redialed.
      await waitFor(
        () => net.client.activePeerAddresses.contains(host.endpoint),
        description: 'host back',
      );
      await sweep(net, after: beyondGrace);
      expect(host.registrations, hasLength(2));
      for (final oh in handles) {
        expect(holds(net.client, oh), isFalse);
      }
      expect(
        net.client.registeredOutboundHandles.map((oh) => oh.serverEndpoint),
        unorderedEquals(['node1:5000', 'node2:5000', 'node3:5000']),
      );
    });

    for (final silent in [false, true]) {
      test('on a dead host stays while every other node '
          '${silent ? 'does not answer' : 'refuses the time'}', () async {
        final (net, handles) = await expired(['gone:1'], nodes: 2);
        for (final node in net.nodes) {
          node.registerStatus = Status.INVALID_TIMESTAMP;
        }
        final removed = removals(net);
        await sweep(net);
        for (final node in net.nodes) {
          node.answersRegistration = !silent;
        }
        await sweep(net, after: beyondGrace);

        expect(removed, isEmpty);
        expect(net.client.registeredOutboundHandles, [handles.single]);
        // Each node was asked once.
        expect(net.nodes.map((n) => n.registrations.length), [1, 1]);
        for (final node in net.nodes) {
          node
            ..registerStatus = Status.OK
            ..answersRegistration = true;
        }
        await redialed(net);
        await sweep(net);
        expect(removed, [HEX.encode(handles.single.ohId)]);
        expect(net.client.registeredOutboundHandles, hasLength(2));
      });
    }

    test(
      'refused for an hour stays once the top-up used the free node',
      () async {
        final (net, handles) = await expired(['node0:5000'], nodes: 2);
        net.nodes.first.registerStatus = Status.RATE_LIMIT;
        net.nodes.last.registerStatus = Status.RATE_LIMIT;
        final removed = removals(net);
        await sweep(net);
        net.nodes.last.registerStatus = Status.OK;
        await sweep(net, after: const Duration(minutes: 59));
        // The top-up took the free node meanwhile.
        expect(removed, isEmpty);
        expect(net.client.registeredOutboundHandles, hasLength(2));
      },
    );

    test('refused for an hour gives way to one on a free node', () async {
      final (net, handles) = await expired(['node0:5000'], nodes: 2);
      for (final node in net.nodes) {
        node.registerStatus = Status.RATE_LIMIT;
      }
      final removed = removals(net);
      await sweep(net);
      await sweep(net, after: const Duration(minutes: 57));
      net.nodes.last.registerStatus = Status.OK;
      expect(removed, isEmpty);
      await sweep(net, after: const Duration(minutes: 4));
      await sweep(net);

      expect(removed, [HEX.encode(handles.single.ohId)]);
      expect(
        net.client.registeredOutboundHandles.single.serverEndpoint,
        'node1:5000',
      );
    });

    test('refused for an hour stays when the others refuse too', () async {
      final (net, handles) = await expired(['node0:5000'], nodes: 2);
      for (final node in net.nodes) {
        node.registerStatus = Status.INVALID_TIMESTAMP;
      }
      await sweep(net);
      await sweep(net, after: const Duration(minutes: 61));
      expect(net.client.registeredOutboundHandles, [handles.single]);
    });

    test('whose host answers fetches but no renewal is replaced once, after an '
        'hour', () async {
      final (net, handles) = await expired(['node0:5000'], nodes: 4);
      final host = net.nodes.first..answersRegistration = false;
      final others = net.nodes.skip(1);
      int elsewhere() =>
          others.fold(0, (sum, node) => sum + node.registrations.length);
      final removed = removals(net);
      for (final after in [2, 59]) {
        await redialed(net);
        await net.client.fetchMessages(handles.single);
        await sweep(net, after: Duration(minutes: after));
      }
      expect(removed, isEmpty);
      // The top-up to three, no replacement.
      expect(elsewhere(), 2);

      await redialed(net);
      await net.client.fetchMessages(handles.single);
      await sweep(net);
      expect(removed, [HEX.encode(handles.single.ohId)]);
      expect(elsewhere(), 3);
      expect(net.client.registeredOutboundHandles, hasLength(3));
      expect(host.fetches, isNotEmpty);
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('is taken by the next node when the first one asked for its '
        'replacement answers unreadably', () async {
      final (net, handles) = await expired(['gone:1'], nodes: 2);
      ScriptedNode? front;
      for (final node in net.nodes) {
        node.onRegistration = () {
          front ??= node;
          node.answersRegistration = node != front;
          if (node == front) node.sendRegisterAnswer([0xff, 0xff, 0xff]);
        };
      }
      final removed = removals(net);
      await sweep(net);
      await sweep(net, after: beyondGrace);
      expect(removed, [HEX.encode(handles.single.ohId)]);
      expect(net.nodes.map((n) => n.registrations.length), [1, 1]);
      expect(
        net.client.registeredOutboundHandles.single.serverEndpoint,
        net.nodes.firstWhere((n) => n != front).endpoint,
      );
    });

    test(
      'gets a new hour for its renewal after an outage of our own',
      () async {
        final (net, handles) = await expired(['node0:5000'], nodes: 2);
        final host = net.nodes.first..answersRegistration = false;
        final other = net.nodes.last..registerStatus = Status.RATE_LIMIT;
        final removed = removals(net);
        await sweep(net);
        for (final node in net.nodes) {
          node
            ..reachable = false
            ..destroy();
        }
        await waitFor(() => net.client.activePeerAddresses.isEmpty);
        await sweep(net);
        other
          ..reachable = true
          ..registerStatus = Status.OK;
        await waitFor(
          () => net.client.activePeerAddresses.isNotEmpty,
          timeout: const Duration(seconds: 60),
        );
        await Future<void>.delayed(const Duration(milliseconds: 200));
        await sweep(net, after: const Duration(hours: 1));

        expect(host.reachable, isFalse);
        expect(removed, isEmpty);
        expect(net.client.registeredOutboundHandles, contains(handles.single));
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test('gets a new hour for its renewal when it expires again', () async {
      final (net, handles) = await expired(['node0:5000'], nodes: 2);
      for (final node in net.nodes) {
        node.registerStatus = Status.RATE_LIMIT;
      }
      final removed = removals(net);
      await sweep(net);
      // Valid again without an OK: the clock was set right.
      final oh = handles.single;
      oh.expiresAtMs = DateTime.now()
          .add(const Duration(days: 1))
          .millisecondsSinceEpoch;
      await sweep(net);
      // Days later it expires while its host is away for a moment.
      oh.expiresAtMs = DateTime.now()
          .subtract(const Duration(hours: 1))
          .millisecondsSinceEpoch;
      net.nodes.first
        ..reachable = false
        ..destroy();
      net.nodes.last.registerStatus = Status.OK;
      await waitFor(() => net.client.activePeerAddresses.length == 1);
      await sweep(net, after: const Duration(days: 2));

      expect(removed, isEmpty);
      expect(net.client.registeredOutboundHandles, contains(oh));
    });

    test('that is renewed starts from the first item again', () async {
      final (net, handles) = await expired(['node0:5000'], nodes: 1);
      handles.single.lastCursor = 2;
      final cursors = <int>[];
      net.client.stateUpdates.listen((u) {
        if (u is OhMailboxUpdate) cursors.add(u.lastCursor);
      });
      await sweep(net);
      expect(handles.single.lastCursor, 0);
      expect(cursors, contains(0));
    });

    test('time without any other node does not count', () async {
      final (net, handles) = await expired(['gone:1'], nodes: 1);
      final node = net.nodes.single..answersRegistration = false;
      await sweep(net);
      node
        ..reachable = false
        ..destroy();
      await waitFor(() => net.client.activePeerAddresses.isEmpty);
      await sweep(net);
      node
        ..reachable = true
        ..answersRegistration = true;
      await waitFor(
        () => net.client.activePeerAddresses.isNotEmpty,
        timeout: const Duration(seconds: 60),
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await sweep(net, after: const Duration(hours: 1));
      expect(net.client.registeredOutboundHandles, contains(handles.single));
    });

    test('an unreadable answer does not end the sweep', () async {
      final (net, handles) = await expired(['node0:5000'], nodes: 2);
      final host = net.nodes.first;
      host.onRegistration = () {
        final broken =
            HEX.encode(host.registrations.last.ohId) ==
            HEX.encode(handles.single.ohId);
        host.answersRegistration = !broken;
        if (broken) host.sendRegisterAnswer([0xff, 0xff, 0xff]);
      };
      net.client.addChannelKeys('other', channelKey, isChannelCreator: true);
      await sweep(net);
      await sweep(net);
      expect(
        net.client.registeredOutboundHandles.where(
          (oh) => oh.channelId == 'other',
        ),
        isNotEmpty,
      );
    });

    test('a sweep made while the clock ran ahead does not hold up the '
        'next ones', () async {
      final net = await network();
      net.client.addChannelKeys('chan', channelKey, isChannelCreator: true);
      net.clockOffset = const Duration(days: 8);
      await net.client.sweepOhRedundancy();
      net.clockOffset = Duration.zero;
      await net.client.sweepOhRedundancy();
      expect(net.registrationCount, 1);
    });

    /// A sweep that is about to replace a mailbox of node0 on node1;
    /// [meanwhile] runs before node1 answers.
    Future<(ScriptedNetwork, OHRegistration, List<String>)> interrupted(
      Future<void> Function(ScriptedNetwork net, OHRegistration oh) meanwhile, {
      bool coupled = false,
    }) async {
      final (net, handles) = await expired(
        ['node0:5000'],
        nodes: 2,
        coupled: coupled,
        // node1 answers only after [meanwhile]: it must not time out before.
        ohResponseTimeout: const Duration(seconds: 10),
      );
      final host = net.nodes.first..registerStatus = Status.RATE_LIMIT;
      final other = net.nodes.last..registerStatus = Status.RATE_LIMIT;
      final removed = removals(net);
      await sweep(net);
      other
        ..registerStatus = Status.OK
        ..answersRegistration = false;
      var asked = false;
      other.onRegistration = () {
        if (asked) return;
        asked = true;
        host.registerStatus = Status.OK;
        final expiry = other.registrations.last.requestedExpiresAt;
        meanwhile(
          net,
          handles.single,
        ).then((_) => other.answerRegistration(Status.OK, expiresAtMs: expiry));
      };
      await sweep(net, after: const Duration(minutes: 61));
      expect(asked, isTrue);
      return (net, handles.single, removed);
    }

    test('renewed while its replacement is asked for stays alone', () async {
      final (net, oh, removed) = await interrupted(
        (net, oh) => net.client.renewOutboundHandle(oh),
      );
      expect(removed, isEmpty);
      expect(net.client.registeredOutboundHandles, [oh]);
    });

    test('is left to a failover that started while its replacement was asked '
        'for', () async {
      final (net, oh, removed) = await interrupted((net, oh) async {
        net.nodes.first.fetchStatus = Status.INVALID_SIGNATURE;
        for (var i = 0; i < 3; i++) {
          await net.client.fetchMessages(oh);
        }
      }, coupled: true);
      expect(removed, isEmpty);
      expect(net.client.registeredOutboundHandles, [oh]);
    });
  });

  group('a lifetime in the answer that is not in the future', () {
    Future<ScriptedNetwork> answering() async {
      final net = await network();
      final node = net.nodes.single;
      node.answersRegistration = false;
      node.onRegistration = () =>
          node.answerRegistration(Status.OK, expiresAtMs: fixnum.Int64(1));
      return net;
    }

    int inSixDays() =>
        DateTime.now().add(const Duration(days: 6)).millisecondsSinceEpoch;

    test('leaves a new mailbox the requested one', () async {
      final net = await answering();
      final oh = await net.client.registerOutboundHandle(channelId: 'chan');
      expect(oh.expiresAtMs, greaterThan(inSixDays()));
    });

    test('leaves a renewed mailbox the requested one', () async {
      final net = await answering();
      final oh = await mailbox(derived: true, lifetime: Duration.zero);
      expect(await net.client.renewOutboundHandle(oh), isTrue);
      expect(oh.expiresAtMs, greaterThan(inSixDays()));
    });
  });
}
