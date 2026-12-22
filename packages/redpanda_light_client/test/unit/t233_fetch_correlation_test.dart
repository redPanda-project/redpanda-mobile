// Fetch and registration answers carry no request id (T233): they are matched
// per connection, and a connection that left one of those requests unanswered
// is dropped before anything is asked again.

import 'dart:async';

import 'package:fixnum/fixnum.dart' as fixnum;
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/crypto/channel_message.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/oh_id.dart';
import 'package:redpanda_light_client/src/crypto/oh_keypair.dart';
import 'package:redpanda_light_client/src/crypto/ratchet.dart';
import 'package:redpanda_light_client/src/domain/oh_descriptor.dart';
import 'package:redpanda_light_client/src/domain/oh_fetch_status.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:redpanda_light_client/src/generated/outbound.pb.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';

import '../helpers/scripted_node.dart';
import '../helpers/wait_for.dart';

const _channel = 'chan';
final _channelKey = List<int>.generate(32, (i) => i + 1);

/// Real timeouts of the client are 10 s.
const _longTimeout = Timeout(Duration(seconds: 90));

Future<OHRegistration> _mailbox(
  ScriptedNode node, {
  String channelId = _channel,
}) async {
  final keypair = await OHKeypair.generate();
  return OHRegistration(
    ohId: OhId.derive(keypair.publicKeyBytes),
    keypair: keypair,
    expiresAtMs: DateTime.now()
        .add(const Duration(days: 7))
        .millisecondsSinceEpoch,
    channelId: channelId,
    serverEndpoint: node.endpoint,
  );
}

Future<ScriptedNetwork> _network({
  int nodes = 1,
  Duration fetchTimeout = const Duration(milliseconds: 500),
}) async {
  final net = await ScriptedNetwork.start(
    nodeCount: nodes,
    fetchResponseTimeout: fetchTimeout,
  );
  addTearDown(net.client.disconnect);
  return net;
}

Future<void> _connected(ScriptedNetwork net, {int? nodes}) async {
  await waitFor(
    () => net.client.activePeerAddresses.length == (nodes ?? net.nodes.length),
    timeout: const Duration(seconds: 20),
    description: 'connected',
  );
  // The node ids arrive right after the magic.
  await Future<void>.delayed(const Duration(milliseconds: 100));
}

Future<void> _held(ScriptedNode node, int count) => waitFor(
  () => node.held.length == count,
  description: 'request $count held at ${node.endpoint}',
);

/// The counterpart side of [_channel]: what it sends arrives decryptable.
Future<RatchetSession> _partner(ScriptedNetwork net) async {
  final keypair = await OHKeypair.generate();
  net.client.addChannelKeys(
    _channel,
    _channelKey,
    counterpartOhSet: [
      OHDescriptor(
        serverEndpoint: net.nodes.first.endpoint,
        handleId: OhId.derive(keypair.publicKeyBytes),
        authPublicKey: keypair.publicKeyBytes,
      ),
    ],
    isChannelCreator: false,
  );
  return RatchetSession.create(channelKey: _channelKey, isChannelCreator: true);
}

Future<MailItem> _item(RatchetSession partner, String content) async {
  final payload = await partner.encrypt(
    ChannelMessage(
      messageId: crypto.random.bytes(16),
      timestampMs: DateTime.now().millisecondsSinceEpoch,
      content: content,
    ),
    _channel,
  );
  return MailItem(
    payload: payload,
    receivedAtMs: fixnum.Int64(DateTime.now().millisecondsSinceEpoch),
  );
}

List<int> _answer({
  Status status = Status.OK,
  int cursor = 0,
  List<MailItem> items = const [],
}) =>
    (FetchResponse()
          ..status = status
          ..nextCursor = fixnum.Int64(cursor)
          ..items.addAll(items))
        .writeToBuffer();

List<String> _failures(ScriptedNetwork net) {
  final failures = <String>[];
  final sub = net.client.stateUpdates.listen((s) {
    if (s is OhFetchStatus && !s.success) failures.add('${s.detail}');
  });
  addTearDown(sub.cancel);
  return failures;
}

void main() {
  setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
  tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

  test('a delayed answer is not taken for another mailbox', () async {
    final net = await _network();
    final node = net.nodes.single;
    final partner = await _partner(net);
    final a = await _mailbox(node);
    final b = await _mailbox(node);
    node.hold.addAll([152, 156]);

    expect(await net.client.fetchMessages(a), isEmpty);
    await _connected(net);
    final second = net.client.fetchMessages(b);
    await _held(node, 2);
    node.held[0].answer(
      _answer(cursor: 7, items: [await _item(partner, 'for A')]),
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
    node.held[1].answer(
      _answer(cursor: 3, items: [await _item(partner, 'for B')]),
    );

    expect((await second).map((m) => m.content), ['for B']);
    expect(a.lastCursor, 0);
    expect(b.lastCursor, 3);
    await waitFor(
      () => node.held.any((h) => h.command == 156),
      description: 'the ack',
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final acks = [
      for (final h in node.held)
        if (h.command == 156) AckFetchRequest.fromBuffer(h.payload),
    ];
    expect(acks.map((r) => r.ohId), [b.ohId]);
    expect(acks.single.ackedSequenceId.toInt(), 3);
  });

  test('an answer of one node does not complete a fetch on another', () async {
    final net = await _network(nodes: 2, fetchTimeout: _twoSeconds);
    final [first, other] = net.nodes;
    final a = await _mailbox(first);
    final b = await _mailbox(other);
    other.hold.add(152);

    final fetch = net.client.fetchMessages(b);
    await _held(other, 1);
    first.sendFetchAnswer(_answer(cursor: 9));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    other.held.single.answer(_answer(cursor: 4));
    await fetch;

    expect(b.lastCursor, 4);
    expect(a.lastCursor, 0);
  });

  test('ack answers are matched per connection', () async {
    final net = await _network(nodes: 2);
    final [first, other] = net.nodes;
    final a = await _mailbox(first);
    final b = await _mailbox(other);
    first.hold.add(156);
    other.hold.add(156);

    final ackA = net.client.ackFetch(a, 1);
    await _held(first, 1);
    final ackB = net.client.ackFetch(b, 1);
    await _held(other, 1);
    other.held.single.answer(
      (AckFetchResponse()..status = Status.NOT_FOUND).writeToBuffer(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
    first.held.single.answer(
      (AckFetchResponse()..status = Status.OK).writeToBuffer(),
    );

    expect(await ackA, isTrue);
    expect(await ackB, isFalse);
  }, timeout: _longTimeout);

  test('the first timeout redials at once and the item arrives once', () async {
    final net = await _network();
    final node = net.nodes.single;
    final partner = await _partner(net);
    final a = await _mailbox(node);
    final item = await _item(partner, 'hello');
    node.hold.add(152);
    final before = node.connections;

    expect(await net.client.fetchMessages(a), isEmpty);
    final watch = Stopwatch()..start();
    await _connected(net);
    expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    expect(node.connections, before + 1);

    node.hold.clear();
    node.mailbox.add(item);
    final received = [
      ...await net.client.fetchMessages(a),
      ...await net.client.fetchMessages(a),
    ];
    expect(received.map((m) => m.content), ['hello']);
  });

  test('a node that never answers fetches is redialed with growing '
      'pauses', () async {
    final net = await _network(fetchTimeout: const Duration(milliseconds: 200));
    final node = net.nodes.single..answersFetch = false;
    final a = await _mailbox(node);
    final before = node.connections;

    final watch = Stopwatch()..start();
    while (watch.elapsed < const Duration(seconds: 9)) {
      await net.client.fetchMessages(a);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }

    // At once, after 2 s, after 4 more seconds.
    expect(node.connections - before, inInclusiveRange(2, 3));
  }, timeout: _longTimeout);

  group('mailbox failover', () {
    Future<(ScriptedNetwork, OHRegistration)> channelOnFirstNode() async {
      final net = await _network(nodes: 2);
      await _partner(net);
      final a = await _mailbox(net.nodes.first);
      await net.client.restoreOutboundHandle(a);
      return (net, a);
    }

    bool holds(ScriptedNetwork net, OHRegistration oh) =>
        net.client.registeredOutboundHandles.contains(oh);

    test('is not triggered by a short stall', () async {
      final (net, a) = await channelOnFirstNode();
      final node = net.nodes.first..answersFetch = false;
      node.reachable = false;

      await net.client.fetchMessages(a); // times out, counts
      for (var i = 0; i < 10; i++) {
        await net.client.fetchMessages(a); // being redialed
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));

      expect(holds(net, a), isTrue);
      expect(net.nodes.last.registrations, isEmpty);
    });

    test('still happens for a node that is gone', () async {
      final (net, a) = await channelOnFirstNode();
      final node = net.nodes.first..answersFetch = false;
      node.reachable = false;

      await net.client.fetchMessages(a);
      // Past the 10 s a redial is excused for.
      net.elapsedOffset += const Duration(seconds: 10);
      await net.client.fetchMessages(a);
      await net.client.fetchMessages(a);

      await waitFor(() => !holds(net, a), description: 'failover');
      expect(net.nodes.last.registrations, isNotEmpty);
    });
  });

  test('a smaller batch is asked for until a fetch is answered', () async {
    final net = await _network();
    final node = net.nodes.single..answersFetch = false;
    final a = await _mailbox(node);
    final b = await _mailbox(node);

    await net.client.fetchMessages(a);
    await _connected(net);
    node.answersFetch = true;
    await net.client.fetchMessages(b);
    await net.client.fetchMessages(a);
    await net.client.fetchMessages(a);

    expect(node.fetches.map((r) => r.limit), [50, 50, 5, 50]);
  });

  test('a late registration answer does not confirm another mailbox', () async {
    final net = await _network();
    final node = net.nodes.single..hold.add(150);

    expect(await net.client.renewOutboundHandle(await _mailbox(node)), isFalse);
    // Past the time a late answer is waited for.
    net.elapsedOffset += const Duration(seconds: 31);
    await _connected(net);
    final renewal = net.client.renewOutboundHandle(await _mailbox(node));
    await _held(node, 2);
    node.held[0].answer(
      (RegisterOhResponse()..status = Status.OK).writeToBuffer(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
    node.held[1].answer(
      (RegisterOhResponse()..status = Status.BAD_REQUEST).writeToBuffer(),
    );

    expect(await renewal, isFalse);
  }, timeout: _longTimeout);

  test('a fetch waiting on a connection dropped for a renewal ends without a '
      'second redial', () async {
    final net = await _network(nodes: 2, fetchTimeout: _longFetch);
    final node = net.nodes.first
      ..answersRegistration = false
      ..hold.add(152);
    await _partner(net);
    final a = await _mailbox(node);
    await net.client.restoreOutboundHandle(a);
    final before = node.connections;

    final renewal = net.client.renewOutboundHandle(await _mailbox(node));
    final watch = Stopwatch()..start();
    final fetch = net.client.fetchMessages(a);
    expect(await renewal, isFalse);
    await fetch;
    expect(watch.elapsed, lessThan(_longFetch));
    await _connected(net);
    expect(node.connections, before + 1);

    node.hold.clear();
    await net.client.fetchMessages(a);
    expect(node.fetches.last.limit, 50);
    expect(net.client.registeredOutboundHandles, [a]);
  }, timeout: _longTimeout);

  test('a sweep does not ask a node for a new mailbox after it left a renewal '
      'unanswered', () async {
    final net = await _network(nodes: 3);
    final silent = net.nodes.first..answersRegistration = false;
    await _partner(net);
    final a = await _mailbox(silent);
    a.expiresAtMs = DateTime.now().millisecondsSinceEpoch - 1000;
    await net.client.restoreOutboundHandle(a);
    final before = silent.connections;

    await net.client.sweepOhRedundancy();
    await _connected(net);

    expect(silent.registrations, hasLength(1));
    expect(net.registrationCount, greaterThan(1));
    expect(silent.connections, before + 1);
  }, timeout: _longTimeout);

  test('a node that leaves renewals unanswered is asked once per pass and '
      'does not disturb a mailbox elsewhere', () async {
    final net = await _network(nodes: 2);
    final [silent, other] = net.nodes;
    silent.answersRegistration = false;
    for (final node in [silent, silent, other]) {
      final oh = await _mailbox(node);
      oh.expiresAtMs = DateTime.now()
          .add(const Duration(hours: 1))
          .millisecondsSinceEpoch;
      await net.client.restoreOutboundHandle(oh);
    }
    final failures = _failures(net);
    final before = silent.connections;

    await net.client.checkAndRenewExpiringHandles();
    await _connected(net);

    expect(silent.registrations, hasLength(1));
    expect(other.registrations, hasLength(1));
    expect(silent.connections, before + 1);
    expect(failures, isEmpty);
  }, timeout: _longTimeout);
}

const _twoSeconds = Duration(seconds: 2);
const _longFetch = Duration(seconds: 30);
