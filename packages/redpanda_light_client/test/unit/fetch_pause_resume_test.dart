// Unanswered fetches pause the asking. A lost connection to the node and
// opening the app (at most once in a while) end the pause; the counts stay, so
// one more unanswered fetch starts it again.

import 'dart:io';

import 'package:fixnum/fixnum.dart' as fixnum;
import 'package:hex/hex.dart';
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/crypto/oh_id.dart';
import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/crypto/oh_keypair.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:redpanda_light_client/src/generated/outbound.pb.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';

import '../helpers/scripted_node.dart';
import '../helpers/wait_for.dart';

/// Below the pause of [_pause] (30 s), above a redial and the catch-up poll.
const _soon = Duration(seconds: 15);

Future<ScriptedNetwork> _network({
  int nodes = 1,
  Duration timeout = const Duration(milliseconds: 250),
  Future<List<InternetAddress>> Function(String host)? lookup,
}) async {
  final net = await ScriptedNetwork.start(
    nodeCount: nodes,
    fetchResponseTimeout: timeout,
    relayCount: 0,
    lookup: lookup,
  );
  addTearDown(net.client.disconnect);
  return net;
}

Future<void> _connected(ScriptedNetwork net) async {
  await waitFor(
    () => net.client.activePeerAddresses.length == net.nodes.length,
    timeout: _soon,
    description: 'connected',
  );
  // The node ids arrive right after the magic.
  await Future<void>.delayed(const Duration(milliseconds: 50));
}

Future<OHRegistration> _mailbox(
  ScriptedNetwork net,
  ScriptedNode node, {
  String? endpoint,
}) async {
  final keypair = await OHKeypair.generate();
  final mailbox = OHRegistration(
    ohId: OhId.derive(keypair.publicKeyBytes),
    keypair: keypair,
    expiresAtMs: DateTime.now()
        .add(const Duration(days: 7))
        .millisecondsSinceEpoch,
    channelId: 'chan',
    serverEndpoint: endpoint ?? node.endpoint,
  );
  await net.client.restoreOutboundHandle(mailbox);
  return mailbox;
}

/// Asks for [mailbox] past every pause.
Future<void> _ask(ScriptedNetwork net, OHRegistration mailbox) async {
  net.elapsedOffset += const Duration(seconds: 301);
  await _connected(net);
  await net.client.fetchMessages(mailbox);
}

/// A mailbox at [node] whose fetches went unanswered often enough for a pause
/// of the mailbox and of the node.
Future<OHRegistration> _pause(
  ScriptedNetwork net,
  ScriptedNode node, {
  String? endpoint,
}) async {
  node.answersFetch = false;
  final mailbox = await _mailbox(net, node, endpoint: endpoint);
  await _leaveUnanswered(net, node, mailbox);
  return mailbox;
}

Future<void> _leaveUnanswered(
  ScriptedNetwork net,
  ScriptedNode node,
  OHRegistration mailbox,
) async {
  node.answersFetch = false;
  for (var i = 0; i < 3; i++) {
    await _ask(net, mailbox);
  }
  await _connected(net);
}

/// Asks for [mailbox] and expects the pause to keep the request back.
Future<void> _expectPaused(
  ScriptedNetwork net,
  ScriptedNode node,
  OHRegistration mailbox,
) async {
  final before = node.fetches.length;
  // A request that goes out has arrived by the time the call returns.
  await net.client.fetchMessages(mailbox);
  expect(node.fetches, hasLength(before));
}

Future<void> _fetched(ScriptedNode node, int before) => waitFor(
  () => node.fetches.length > before,
  timeout: _soon,
  description: 'the mailbox is fetched again',
);

int _fetchesOf(ScriptedNode node, OHRegistration mailbox) => node.fetches
    .where((f) => HEX.encode(f.ohId) == HEX.encode(mailbox.ohId))
    .length;

/// Redials [node] now instead of after the backoff and the next check.
Future<void> _redial(ScriptedNetwork net, ScriptedNode node) async {
  // The loss has been handled, and with it the backoff set.
  await Future<void>.delayed(const Duration(milliseconds: 50));
  net.clockOffset += const Duration(minutes: 1);
  await net.client.addPeer(node.endpoint);
}

/// The node closes the connection.
Future<void> _lose(ScriptedNetwork net, ScriptedNode node) async {
  final connections = node.connections;
  node.destroy();
  await _redial(net, node);
  await waitFor(
    () => node.connections > connections,
    timeout: _soon,
    description: 'redialed',
  );
}

void main() {
  setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
  tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

  test('a connection the node closed ends the pause', () async {
    final net = await _network();
    final node = net.nodes.single;
    final mailbox = await _pause(net, node);
    await _expectPaused(net, node, mailbox);

    final before = node.fetches.length;
    node.answersFetch = true;
    await _lose(net, node);

    await _fetched(node, before);
  });

  test('opening the app ends the pause', () async {
    final net = await _network();
    final node = net.nodes.single;
    final mailbox = await _pause(net, node);
    await _expectPaused(net, node, mailbox);

    final before = node.fetches.length;
    node.answersFetch = true;
    net.client.onResume();

    await _fetched(node, before);
  });

  test('opening the app again soon keeps the pause', () async {
    final net = await _network();
    final node = net.nodes.single;
    net.client.onResume();
    final mailbox = await _pause(net, node);
    await _expectPaused(net, node, mailbox);

    final before = node.fetches.length;
    net.clockOffset += const Duration(seconds: 30);
    net.client.onResume();

    // Covers the catch-up poll a second after opening.
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    expect(node.fetches, hasLength(before));
    await _expectPaused(net, node, mailbox);
  });

  test('opening the app again soon does not spare the connection a '
      'pause', () async {
    final net = await _network();
    final node = net.nodes.single;
    net.client.onResume();
    final mailbox = await _pause(net, node);

    net.clockOffset += const Duration(seconds: 30);
    net.client.onResume();
    final before = node.fetches.length;
    final open = node.connections;
    await _ask(net, mailbox);
    await waitFor(
      () => node.connections > open,
      timeout: _soon,
      description: 'redialed',
    );
    await _connected(net);
    // Covers the catch-up poll after the reconnect.
    await Future<void>.delayed(const Duration(milliseconds: 1500));

    expect(node.fetches, hasLength(before + 1));
    await _expectPaused(net, node, mailbox);
  });

  test('opening the app every 30 s ends the pause once a minute', () async {
    final net = await _network();
    final node = net.nodes.single;
    final mailbox = await _pause(net, node);

    for (final (at, ends) in [
      (0, true),
      (30, false),
      (60, true),
      (90, false),
      (120, true),
    ]) {
      await _expectPaused(net, node, mailbox);
      final before = node.fetches.length;
      node.answersFetch = true;
      if (at > 0) net.clockOffset += const Duration(seconds: 30);
      net.client.onResume();

      if (ends) {
        await _fetched(node, before);
        // The answer ended the count; build up the next pause.
        if (at < 120) await _leaveUnanswered(net, node, mailbox);
      } else {
        // Covers the catch-up poll a second after opening.
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        expect(node.fetches, hasLength(before), reason: 'opened at $at s');
      }
    }
  });

  // The device slept: the wall clock went on, the monotonic one did not.
  for (final (name, step) in [
    ('after a while', RedPandaLightClient.resumeLiftInterval),
    ('after the clock was set back', -const Duration(hours: 1)),
  ]) {
    test('opening the app again $name ends the pause', () async {
      final net = await _network();
      final node = net.nodes.single;
      net.client.onResume();
      final mailbox = await _pause(net, node);
      await _expectPaused(net, node, mailbox);

      final before = node.fetches.length;
      node.answersFetch = true;
      net.clockOffset += step;
      net.client.onResume();

      await _fetched(node, before);
    });
  }

  test('a fetch waiting while the app is opened does not pause', () async {
    final net = await _network();
    final node = net.nodes.single;
    final mailbox = await _pause(net, node);
    final before = node.fetches.length;
    final waiting = _ask(net, mailbox);
    await _fetched(node, before);

    // The node answers again, but not what it was asked before.
    node.answersFetch = true;
    net.client.onResume();
    await waiting;

    await _fetched(node, before + 1);
  });

  test('a connection found half open on opening the app does not '
      'pause', () async {
    final net = await _network();
    final node = net.nodes.single;
    await _pause(net, node);
    await _connected(net);

    final before = node.fetches.length;
    final open = node.connections;
    node.answersFetchIf = (_) => node.connections > open;
    net.client.onResume();

    // Once in vain, once on the new connection.
    await _fetched(node, before + 1);
  });

  test('a silent node is asked once per ended pause', () async {
    final net = await _network();
    final node = net.nodes.single;
    // Our own redials did not end the pause.
    final mailbox = await _pause(net, node);
    await _expectPaused(net, node, mailbox);
    await _pause(net, node);
    await _expectPaused(net, node, mailbox);

    Future<void> openRepeatedly() async {
      for (var i = 0; i < 3; i++) {
        net.client.onResume();
      }
    }

    // Opening the app also asks once more over the connection from before,
    // which may be half open.
    for (final (end, requests) in [
      (() => _lose(net, node), 1),
      (openRepeatedly, 2),
    ]) {
      final before = node.fetches.length;
      final connections = node.connections;
      await end();
      await _fetched(node, before + requests - 1);
      // The unanswered fetch drops the connection once more.
      await waitFor(
        () => node.connections >= connections + requests,
        timeout: _soon,
        description: 'redialed',
      );
      await _connected(net);
      // Covers the catch-up poll a second after a reconnect.
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(node.fetches, hasLength(before + requests));
      await _expectPaused(net, node, mailbox);
    }
  });

  test('silent mailboxes of an answering node do not pause it', () async {
    final net = await _network();
    final node = net.nodes.single;
    final healthy = await _mailbox(net, node);
    final healthyId = HEX.encode(healthy.ohId);
    node.answersFetchIf = (f) => HEX.encode(f.ohId) == healthyId;
    final silent = [for (var i = 0; i < 3; i++) await _mailbox(net, node)];
    for (var i = 0; i < 3; i++) {
      for (final mailbox in silent) {
        await _ask(net, mailbox);
        await _ask(net, healthy);
      }
    }

    final before = _fetchesOf(node, healthy);
    net.client.onResume();

    // Opening the app ends all pauses at once; the next two cycles both ask.
    await waitFor(
      () => _fetchesOf(node, healthy) >= before + 2,
      timeout: _soon,
      description: 'the answered mailbox is fetched at the normal rate',
    );
  });

  test('a Notify of a node that stays silent does not stop it from being '
      'paused', () async {
    final net = await _network();
    final node = net.nodes.single;
    node.answersFetch = false;
    final silent = [for (var i = 0; i < 4; i++) await _mailbox(net, node)];
    for (var i = 0; i < 2; i++) {
      for (final mailbox in silent) {
        await _ask(net, mailbox);
      }
    }
    await _connected(net);

    node.sendNotify(silent.first.ohId);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    for (final mailbox in silent.take(3)) {
      await _ask(net, mailbox);
    }
    await _connected(net);

    await _expectPaused(net, node, silent.last);
  });

  test('a dial that fails does not end the pause', () async {
    final net = await _network();
    final node = net.nodes.single;
    node.answersFetch = false;
    final mailbox = await _mailbox(net, node);
    await _ask(net, mailbox);
    await _connected(net);

    // The second unanswered fetch pauses the mailbox, not yet the node, and
    // our own redial after it finds nobody.
    node.reachable = false;
    final dials = net.dialled.length;
    await _ask(net, mailbox);
    await waitFor(
      () => net.dialled.length > dials,
      timeout: _soon,
      description: 'dialled in vain',
    );
    final before = node.fetches.length;
    node.reachable = true;
    await _redial(net, node);
    await _connected(net);

    await _expectPaused(net, node, mailbox);
    expect(node.fetches, hasLength(before));
  });

  test('a mailbox a running cycle passed over is fetched after the '
      'reconnect', () async {
    // Long enough to hold a cycle while the first node is redialed.
    final net = await _network(nodes: 2, timeout: const Duration(seconds: 2));
    final [node, slow] = net.nodes;
    await _pause(net, node);
    // Asked in this order: fewer unanswered fetches first.
    final passed = await _mailbox(net, node);
    await _mailbox(net, slow);

    // A reconnected mailbox host starts a cycle, which waits for [slow].
    slow.hold.add(152);
    await _lose(net, slow);
    await waitFor(
      () => slow.held.isNotEmpty,
      timeout: _soon,
      description: 'the cycle waits',
    );
    expect(_fetchesOf(node, passed), 0);

    node.answersFetch = true;
    await _lose(net, node);
    slow.held.single.answer(
      (FetchResponse()
            ..status = Status.OK
            ..nextCursor = fixnum.Int64.ZERO)
          .writeToBuffer(),
    );

    await waitFor(
      () => _fetchesOf(node, passed) > 0,
      timeout: _soon,
      description: 'the passed mailbox is fetched',
    );
  });

  test('a mailbox known by IP, its node connected under a name', () async {
    const ip = '10.9.0.1';
    final net = await _network(
      lookup: (host) async => [if (host == 'node0') InternetAddress(ip)],
    );
    final node = net.nodes.single;
    final mailbox = await _pause(net, node, endpoint: '$ip:5000');
    await _expectPaused(net, node, mailbox);

    final before = node.fetches.length;
    node.answersFetch = true;
    await _lose(net, node);

    await _fetched(node, before);
  });

  test('losing another node does not end the pause', () async {
    final net = await _network(nodes: 2);
    final [node, other] = net.nodes;
    final mailbox = await _pause(net, node);
    await _expectPaused(net, node, mailbox);

    final fetches = node.fetches.length;
    await _lose(net, other);
    await _connected(net);

    await _expectPaused(net, node, mailbox);
    // Also the catch-up poll after the reconnect.
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    expect(node.fetches, hasLength(fetches));
  });
}
