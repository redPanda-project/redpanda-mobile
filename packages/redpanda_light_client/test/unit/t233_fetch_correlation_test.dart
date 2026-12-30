// Fetch and registration answers carry no request id (T233): they are matched
// per connection, and a connection that left one of those requests unanswered
// is dropped before anything is asked again. A node that stays silent is
// asked less often; the redial stays immediate.

import 'package:redpanda_light_client/src/domain/message_body.dart';
import 'dart:async';
import 'dart:io';

import 'package:fixnum/fixnum.dart' as fixnum;
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/crypto/channel_message.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/oh_id.dart';
import 'package:redpanda_light_client/src/crypto/oh_keypair.dart';
import 'package:redpanda_light_client/src/crypto/ratchet.dart';
import 'package:redpanda_light_client/src/diagnostics/diag_catalogue.dart';
import 'package:redpanda_light_client/src/diagnostics/rp_diag.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';
import 'package:redpanda_light_client/src/domain/oh_descriptor.dart';
import 'package:redpanda_light_client/src/domain/oh_fetch_status.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:redpanda_light_client/src/generated/outbound.pb.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';

import '../helpers/scripted_node.dart';
import '../helpers/wait_for.dart';

const _channel = 'chan';
final _channelKey = List<int>.generate(32, (i) => i + 1);

/// For tests that wait out several of the client's timeouts and redials.
const _longTimeout = Timeout(Duration(seconds: 90));

Future<OHRegistration> _mailbox(
  ScriptedNode node, {
  String channelId = _channel,
  String? endpoint,
}) async {
  final keypair = await OHKeypair.generate();
  return OHRegistration(
    ohId: OhId.derive(keypair.publicKeyBytes),
    keypair: keypair,
    expiresAtMs: DateTime.now()
        .add(const Duration(days: 7))
        .millisecondsSinceEpoch,
    channelId: channelId,
    serverEndpoint: endpoint ?? node.endpoint,
  );
}

Future<ScriptedNetwork> _network({
  int nodes = 1,
  Duration fetchTimeout = const Duration(milliseconds: 500),
  Duration ohResponseTimeout = const Duration(seconds: 1),
}) async {
  final net = await ScriptedNetwork.start(
    nodeCount: nodes,
    fetchResponseTimeout: fetchTimeout,
    ohResponseTimeout: ohResponseTimeout,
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

    expect((await second).map((m) => m.body.text), ['for B']);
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
    await _partner(net);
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
    // With the client's own answer timeout: the lost connection has to end the
    // wait long before.
    final net = await _network(
      nodes: 2,
      ohResponseTimeout: const Duration(seconds: 10),
    );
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

    // An ack still waiting ends with its connection.
    final lost = net.client.ackFetch(a, 2);
    await _held(first, 2);
    final watch = Stopwatch()..start();
    first.destroy();
    expect(await lost, isFalse);
    expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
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
    // Our own drop does not count against the node.
    expect(net.directory.getPeer(node.endpoint)!.failureCount, 0);

    node.hold.clear();
    node.mailbox.add(item);
    final received = [
      ...await net.client.fetchMessages(a),
      ...await net.client.fetchMessages(a),
    ];
    expect(received.map((m) => m.body.text), ['hello']);
  });

  group('a silent node', () {
    const short = Duration(milliseconds: 100);

    /// Fetches [ohs] once, then moves the clock on by [step].
    Future<void> pass(
      ScriptedNetwork net,
      List<OHRegistration> ohs,
      Duration step,
    ) async {
      // A dropped connection is waited for, so that the next one is asked.
      Future<void> back() async {
        if (net.client.activePeerAddresses.length < net.nodes.length) {
          await _connected(net);
        }
      }

      for (final oh in ohs) {
        await back();
        await net.client.fetchMessages(oh);
      }
      await back();
      net.elapsedOffset += step;
    }

    test('one mailbox answered and another never: few redials', () async {
      final net = await _network(fetchTimeout: short);
      final node = net.nodes.single;
      final a = await _mailbox(node);
      final b = await _mailbox(node);
      node.answersFetchIf = (r) =>
          OhId.derive(a.keypair.publicKeyBytes).toString() == r.ohId.toString();
      final before = node.connections;

      // One hour.
      for (var i = 0; i < 360; i++) {
        await pass(net, [a, b], const Duration(seconds: 10));
      }

      int asksFor(OHRegistration oh) => node.fetches
          .where((r) => r.ohId.toString() == oh.ohId.toString())
          .length;
      expect(asksFor(a), 360);
      // Three in a row, then after 30, 60, 120, 240 and 300 s each.
      expect(node.connections - before, inInclusiveRange(10, 20));
    }, timeout: _longTimeout);

    for (final mailboxes in [1, 5]) {
      test('with $mailboxes mailbox(es): few redials, sending stays '
          'possible', () async {
        final net = await _network(fetchTimeout: short);
        final node = net.nodes.single..answersFetch = false;
        await _partner(net);
        final ohs = [for (var i = 0; i < mailboxes; i++) await _mailbox(node)];
        final before = node.connections;

        // Ten minutes.
        for (var i = 0; i < 120; i++) {
          await pass(net, ohs, const Duration(seconds: 5));
          // No backoff: the connection is back without the clock moving.
          await waitFor(
            () => net.client.activePeerAddresses.isNotEmpty,
            description: 'connection back',
          );
        }

        expect(node.connections - before, inInclusiveRange(5, 13));
        await net.client.sendMessage(
          _channel,
          const MessageBody(text: 'still sending'),
        );
      }, timeout: _longTimeout);

      test('with $mailboxes mailbox(es): the failover is reached', () async {
        final net = await _network(nodes: 2, fetchTimeout: short);
        final node = net.nodes.first..answersFetch = false;
        await _partner(net);
        final ohs = [for (var i = 0; i < mailboxes; i++) await _mailbox(node)];
        for (final oh in ohs) {
          await net.client.restoreOutboundHandle(oh);
        }

        bool moved() =>
            !ohs.every(net.client.registeredOutboundHandles.contains);
        for (var i = 0; i < 4 && !moved(); i++) {
          // One mailbox alone pauses after its second unanswered fetch.
          await pass(net, ohs, Duration(seconds: mailboxes == 1 ? 20 : 5));
        }

        await waitFor(moved, description: 'failover');
      }, timeout: _longTimeout);
    }

    test('a skipped fetch counts once per unanswered fetch of the host, and '
        'the mailbox is asked before it moves', () async {
      final net = await _network(nodes: 2, fetchTimeout: short);
      final node = net.nodes.first..answersFetch = false;
      await _partner(net);
      // Without a channel of their own, these two never move.
      final others = [
        await _mailbox(node, channelId: 'x'),
        await _mailbox(node, channelId: 'y'),
      ];
      await pass(net, [...others, others.first], Duration.zero);
      final a = await _mailbox(node);
      await net.client.restoreOutboundHandle(a);
      bool holds() => net.client.registeredOutboundHandles.contains(a);
      bool asked() =>
          node.fetches.any((r) => r.ohId.toString() == a.ohId.toString());

      for (var i = 0; i < 5; i++) {
        await net.client.fetchMessages(a);
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(holds(), isTrue);
      expect(asked(), isFalse);

      for (final oh in others) {
        net.elapsedOffset += const Duration(seconds: 61);
        await pass(net, [oh], Duration.zero);
        await net.client.fetchMessages(a);
        await net.client.fetchMessages(a);
        // Not asked before it is one short of moving and counts once more.
        if (identical(oh, others.first)) expect(asked(), isFalse);
      }

      await waitFor(() => !holds(), description: 'failover');
      expect(asked(), isTrue);
    });

    for (final (silent, poll) in [(25, 5), (45, 30)]) {
      test('one mailbox stays through $silent s of silence at a $poll s '
          'poll', () async {
        final net = await _network(nodes: 2, fetchTimeout: short);
        final node = net.nodes.first;
        await _partner(net);
        final a = await _mailbox(node);
        Duration now() => net.elapsedOffset;
        node.answersFetchIf = (r) {
          final answered = now() >= Duration(seconds: silent);
          // An unanswered fetch takes the client's real 10 s.
          if (!answered) net.elapsedOffset += const Duration(seconds: 10);
          return answered;
        };
        await net.client.restoreOutboundHandle(a);

        // Asked again after each reconnect, then at the poll times.
        await pass(net, [a, a, a], Duration.zero);
        for (var i = 0; i < 4; i++) {
          net.elapsedOffset = Duration(
            seconds: (now().inSeconds ~/ poll + 1) * poll,
          );
          await pass(net, [a], Duration.zero);
        }
        await Future<void>.delayed(const Duration(milliseconds: 300));

        expect(net.client.registeredOutboundHandles, contains(a));
        expect(net.nodes.last.registrations, isEmpty);
      });
    }

    test('a failover that is refused does not add redials, and happens once '
        'a node accepts', () async {
      final net = await _network(nodes: 2, fetchTimeout: short);
      final [node, other] = net.nodes;
      node.answersFetch = false;
      other.registerStatus = Status.RATE_LIMIT;
      await _partner(net);
      final ohs = [for (var i = 0; i < 4; i++) await _mailbox(node)];
      for (final oh in ohs) {
        await net.client.restoreOutboundHandle(oh);
      }
      bool moved() => !ohs.every(net.client.registeredOutboundHandles.contains);
      Future<void> passes(int count) async {
        for (var i = 0; i < count; i++) {
          for (final oh in ohs) {
            await pass(net, [oh], const Duration(seconds: 1));
            // The pause after a refused failover is over before each fetch.
            net.clockOffset += const Duration(seconds: 61);
          }
        }
      }

      // Five minutes until the counts are reached, then five more.
      await passes(60);
      final before = node.connections;
      await passes(60);

      expect(node.connections - before, inInclusiveRange(1, 8));
      expect(other.registrations, isNotEmpty);
      expect(moved(), isFalse);

      other.registerStatus = Status.OK;
      for (var i = 0; i < 40 && !moved(); i++) {
        await passes(1);
      }
      await waitFor(moved, description: 'failover');
    }, timeout: _longTimeout);

    test('a group mailbox is skipped while its host pauses', () async {
      final net = await _network(nodes: 2, fetchTimeout: short);
      final node = net.nodes.first..answersFetch = false;
      net.client.registerGroup(
        GroupRegistration(
          groupId: 'group',
          label: 'group',
          isAdmin: false,
          myMemberIdHex: '00' * 32,
          mySignSeed: List.filled(32, 1),
          myX25519Priv: List.filled(32, 2),
          keyEpoch: 0,
          members: const [],
        ),
      );
      final others = [
        await _mailbox(node, channelId: 'x'),
        await _mailbox(node, channelId: 'y'),
      ];
      await pass(net, [...others, others.first], Duration.zero);
      final g = await _mailbox(node, channelId: 'group');
      await net.client.restoreOutboundHandle(g);

      await net.client.fetchMessages(g);
      for (final oh in others) {
        net.elapsedOffset += const Duration(seconds: 61);
        await pass(net, [oh], Duration.zero);
        await net.client.fetchMessages(g);
        await net.client.fetchMessages(g);
      }

      expect(
        node.fetches.where((r) => r.ohId.toString() == g.ohId.toString()),
        isEmpty,
      );
    });

    test('its own unanswered fetch is not counted again by a skip', () async {
      final events = <DiagEvent>[];
      RpDiag.sink = events.add;
      RpDiag.setEnabled(true);
      addTearDown(() {
        RpDiag.setEnabled(false);
        RpDiag.sink = null;
      });
      final net = await _network(nodes: 2, fetchTimeout: short);
      final node = net.nodes.first..answersFetch = false;
      await _partner(net);
      final x = await _mailbox(node, channelId: 'x');
      final a = await _mailbox(node);
      await pass(net, [x, x, a], Duration.zero);

      await net.client.fetchMessages(a);

      expect(
        events.where(
          (e) =>
              e.name == DiagEvt.ohUnreachable &&
              e.attrs[DiagKey.channel] == _channel,
        ),
        hasLength(1),
      );
    });

    test('a silent node does not limit the batch size', () async {
      final net = await _network(fetchTimeout: short);
      final node = net.nodes.single..answersFetch = false;
      final a = await _mailbox(node);
      final b = await _mailbox(node);
      await pass(net, [a, b], Duration.zero);
      node.fetches.clear();
      node.answersFetch = true;

      await pass(net, [b, b, b, b, b], Duration.zero);

      expect(node.fetches.map((r) => r.limit), [1, 2, 4, 8, 16]);
    });

    /// Four mailboxes on the first node for 200 s; [answers] says which of
    /// their fetches that node answers. Returns those that stayed.
    Future<List<bool>> stayed(
      bool Function(ScriptedNetwork net, int mailbox, FetchRequest r) answers,
    ) async {
      final net = await _network(nodes: 2, fetchTimeout: short);
      final node = net.nodes.first;
      await _partner(net);
      final ohs = [for (var i = 0; i < 4; i++) await _mailbox(node)];
      final ids = [for (final oh in ohs) oh.ohId.toString()];
      node.answersFetchIf = (r) {
        final answered = answers(net, ids.indexOf(r.ohId.toString()), r);
        // An unanswered fetch takes the client's real 10 s.
        if (!answered) net.elapsedOffset += const Duration(seconds: 10);
        return answered;
      };
      for (final oh in ohs) {
        await net.client.restoreOutboundHandle(oh);
      }
      for (var i = 0; i < 40; i++) {
        await pass(net, ohs, const Duration(seconds: 5));
      }
      return [
        for (final oh in ohs) net.client.registeredOutboundHandles.contains(oh),
      ];
    }

    test('a link too slow for a full batch: no mailbox moves', () async {
      expect(
        await stayed((net, mailbox, r) => r.limit <= 5),
        everyElement(isTrue),
      );
    }, timeout: _longTimeout);

    test('a node silent for 30 s: no mailbox moves', () async {
      expect(
        await stayed(
          (net, mailbox, r) => net.elapsedOffset >= const Duration(seconds: 30),
        ),
        everyElement(isTrue),
      );
    }, timeout: _longTimeout);

    test('three silent mailboxes: the answered one stays', () async {
      final result = await stayed((net, mailbox, r) => mailbox == 3);

      expect(result.last, isTrue);
      expect(result.take(3), contains(isFalse));
    }, timeout: _longTimeout);

    test('mailboxes with fewer unanswered fetches are asked first', () async {
      final net = await _network(fetchTimeout: short);
      final node = net.nodes.single..answersFetch = false;
      final a = await _mailbox(node);
      final b = await _mailbox(node);
      await pass(net, [a, a, b], Duration.zero);
      node.fetches.clear();
      node.answersFetchIf = (r) => r.ohId.toString() == b.ohId.toString();
      net.elapsedOffset += const Duration(seconds: 61);

      await net.client.restoreOutboundHandle(a);
      await net.client.restoreOutboundHandle(b);

      await waitFor(
        () => node.fetches.isNotEmpty,
        timeout: const Duration(seconds: 10),
        description: 'the cycle',
      );
      expect(node.fetches.first.ohId.toString(), b.ohId.toString());
    });

    test('a Notify ends the pause of the mailbox it names', () async {
      final net = await _network(fetchTimeout: short);
      final node = net.nodes.single..answersFetch = false;
      final a = await _mailbox(node);
      await pass(net, [a, a], const Duration(seconds: 20));
      await pass(net, [a], Duration.zero);
      await net.client.restoreOutboundHandle(a);
      // Past the first poll cycle, which finds the mailbox pausing.
      await Future<void>.delayed(const Duration(milliseconds: 2500));
      expect(node.fetches, hasLength(3));

      node.sendNotify(a.ohId);

      await waitFor(
        () => node.fetches.length == 4,
        timeout: const Duration(seconds: 3),
        description: 'the notified fetch',
      );
      // Still unanswered: it pauses again at once.
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await _connected(net);
      await net.client.fetchMessages(a);
      expect(node.fetches, hasLength(4));
    });
  });

  for (final (earlier, again) in [(0, 1), (2, 0)]) {
    test(
      'the mailbox whose fetch dropped the connection in a cycle is asked '
      '${again == 1 ? 'again after the reconnect' : 'later if it pauses'}',
      () async {
        final net = await _network(nodes: 2, fetchTimeout: _twoSeconds);
        final [first, other] = net.nodes;
        final a = await _mailbox(first);
        final b = await _mailbox(other);
        first.answersFetch = other.answersFetch = false;
        for (var i = 0; i < earlier; i++) {
          for (final oh in [a, b]) {
            await net.client.fetchMessages(oh);
            await _connected(net);
          }
        }
        // Past the pause after a second unanswered fetch.
        net.elapsedOffset += const Duration(seconds: 20);
        first.fetches.clear();
        first.hold.add(152);
        other.hold.add(152);
        await net.client.restoreOutboundHandle(a);
        await net.client.restoreOutboundHandle(b);

        // The cycle: A goes unanswered, B takes a while.
        await waitFor(
          () => other.held.isNotEmpty,
          timeout: const Duration(seconds: 20),
          description: 'the fetch of B',
        );
        await _connected(net);
        expect(first.fetches, hasLength(1));
        other.held.single.answer(_answer());

        await waitFor(
          () => first.fetches.length >= 1 + again,
          description: 'the follow-up fetch of A',
        );
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        expect(first.fetches, hasLength(1 + again));
      },
      timeout: _longTimeout,
    );
  }

  test('a mailbox host is redialed before other nodes', () async {
    final net = await ScriptedNetwork.start(
      nodeCount: 8,
      connected: RedPandaLightClient.maxConnections,
      fetchResponseTimeout: const Duration(milliseconds: 200),
    );
    addTearDown(net.client.disconnect);
    final host = net.nodes.firstWhere(
      (n) => net.client.activePeerAddresses.contains(n.endpoint),
    );
    final a = await _mailbox(host);
    await net.client.restoreOutboundHandle(a);

    for (var i = 0; i < 6; i++) {
      host.answersFetch = false;
      await net.client.fetchMessages(a);
      await waitFor(
        () => net.client.activePeerAddresses.contains(host.endpoint),
        timeout: const Duration(seconds: 1),
        description: 'host back, round $i',
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      host.answersFetch = true;
      await net.client.fetchMessages(a);
    }
  });

  test('a mailbox skipped during a redial is fetched once its host is back, '
      'also while a cycle runs', () async {
    final net = await _network(nodes: 2, fetchTimeout: _twoSeconds * 2);
    final [first, other] = net.nodes;
    final a = await _mailbox(first);
    final b = await _mailbox(first);
    final c = await _mailbox(other);
    first.hold.add(152);
    other.hold.add(152);
    for (final oh in [a, b, c]) {
      await net.client.restoreOutboundHandle(oh);
    }
    bool asked(OHRegistration oh) =>
        first.fetches.any((r) => r.ohId.toString() == oh.ohId.toString());

    // The cycle: A goes unanswered, B finds its host away, C takes a while.
    await waitFor(
      () => first.held.isNotEmpty,
      timeout: const Duration(seconds: 40),
      description: 'the cycle',
    );
    first.reachable = false;
    first.hold.clear();
    await waitFor(
      () => other.held.isNotEmpty,
      timeout: const Duration(seconds: 10),
      description: 'the fetch of C',
    );
    expect(asked(b), isFalse);
    first.reachable = true;
    await waitFor(
      () => net.client.activePeerAddresses.contains(first.endpoint),
      timeout: const Duration(seconds: 10),
      description: 'host back',
    );
    other.hold.clear();
    other.held.single.answer(_answer());

    await waitFor(
      () => asked(b),
      timeout: const Duration(seconds: 3),
      description: 'the fetch of B',
    );
  }, timeout: _longTimeout);

  test('the redial grace holds for a host connected under another '
      'name', () async {
    final events = <DiagEvent>[];
    RpDiag.sink = events.add;
    RpDiag.setEnabled(true);
    addTearDown(() {
      RpDiag.setEnabled(false);
      RpDiag.sink = null;
    });
    final net = await ScriptedNetwork.start(
      nodeCount: 2,
      fetchResponseTimeout: const Duration(milliseconds: 200),
      lookup: (host) async => [
        InternetAddress(host == 'node0' ? '127.0.0.1' : '127.0.0.2'),
      ],
    );
    addTearDown(net.client.disconnect);
    final node = net.nodes.first..answersFetch = false;
    final a = await _mailbox(node, endpoint: '127.0.0.1:5000');
    await net.client.restoreOutboundHandle(a);
    node.reachable = false;

    for (var i = 0; i < 4; i++) {
      await net.client.fetchMessages(a);
    }

    expect(events.where((e) => e.name == DiagEvt.ohUnreachable), hasLength(1));
  });

  test('an ack that is never answered does not take the next answer', () async {
    final net = await _network();
    final node = net.nodes.single..hold.add(156);
    final a = await _mailbox(node);

    expect(await net.client.ackFetch(a, 1), isFalse);
    // Past the time a late answer is waited for.
    net.elapsedOffset += const Duration(seconds: 31);
    node.hold.clear();

    expect(await net.client.ackFetch(a, 2), isTrue);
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

  test('after a timeout fewer items are asked for, then more again', () async {
    final net = await _network();
    final node = net.nodes.single..answersFetch = false;
    final a = await _mailbox(node);
    final b = await _mailbox(node);

    Future<void> unanswered() async {
      await net.client.fetchMessages(a);
      await _connected(net);
    }

    await unanswered();
    node.answersFetch = true;
    await net.client.fetchMessages(b);
    node.answersFetch = false;
    await unanswered();
    // Past the pause after the second unanswered fetch.
    net.elapsedOffset += const Duration(seconds: 20);
    node.answersFetch = true;
    for (var i = 0; i < 7; i++) {
      await net.client.fetchMessages(a);
    }

    // The other mailbox of the host asks for less meanwhile, too.
    expect(node.fetches.map((r) => r.limit), [
      50,
      5,
      5,
      1,
      2,
      4,
      8,
      16,
      32,
      // Not up to the 50 that failed.
      32,
    ]);
    net.elapsedOffset += const Duration(minutes: 10);
    await net.client.fetchMessages(a);
    await net.client.fetchMessages(a);
    expect(node.fetches.skip(10).map((r) => r.limit), [32, 50]);
  });

  test('a size that failed again is not asked for until later', () async {
    final net = await _network();
    final node = net.nodes.single..answersFetchIf = (r) => r.limit <= 5;
    final a = await _mailbox(node);

    Future<List<int>> fetch(int times) async {
      final from = node.fetches.length;
      for (var i = 0; i < times; i++) {
        await net.client.fetchMessages(a);
        await _connected(net);
      }
      return [for (final r in node.fetches.skip(from)) r.limit];
    }

    expect(await fetch(6), [50, 5, 10, 5, 5, 5]);
    net.elapsedOffset += const Duration(minutes: 10);
    expect(await fetch(2), [5, 10]);
  });

  test('a full reduced batch is followed up at once', () async {
    final net = await _network();
    await _partner(net);
    final node = net.nodes.single;
    final a = await _mailbox(node);
    await net.client.restoreOutboundHandle(a);
    node.answersFetch = false;
    await net.client.fetchMessages(a);
    await _connected(net);
    node.answersFetch = true;
    // Past the catch-up poll of the reconnect.
    await Future<void>.delayed(const Duration(seconds: 2));
    // Past a pause, if the poll left a second fetch unanswered.
    net.elapsedOffset += const Duration(seconds: 20);
    node.fetches.clear();
    node.hold.add(152);

    final fetch = net.client.fetchMessages(a);
    await _held(node, 1);
    final limit = node.fetches.single.limit;
    expect(limit, lessThan(50));
    node.hold.clear();
    node.held.single.answer(
      _answer(
        cursor: limit,
        items: [
          for (var i = 0; i < limit; i++) MailItem(payload: [i]),
        ],
      ),
    );
    await fetch;

    await waitFor(
      () => node.fetches.length > 1,
      timeout: const Duration(seconds: 3),
      description: 'the follow-up fetch',
    );
    expect(node.fetches[1].limit, limit * 2);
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

  test('an unanswered registration drops the connection; a waiting fetch '
      'ends without a second redial', () async {
    final events = <DiagEvent>[];
    RpDiag.sink = events.add;
    RpDiag.setEnabled(true);
    addTearDown(() {
      RpDiag.setEnabled(false);
      RpDiag.sink = null;
    });
    final net = await _network(nodes: 2, fetchTimeout: _longFetch);
    final node = net.nodes.first
      ..answersRegistration = false
      ..hold.add(152);
    await _partner(net);
    final a = await _mailbox(node);
    await net.client.restoreOutboundHandle(a);
    final before = node.connections;

    final registration = net.client.registerOutboundHandle(channelId: 'x');
    await waitFor(
      () => node.registrations.isNotEmpty,
      description: 'the registration',
    );
    final watch = Stopwatch()..start();
    final fetch = net.client.fetchMessages(a);
    await _held(node, 1);
    node.hold.clear();
    await registration;
    await fetch;
    expect(watch.elapsed, lessThan(_longFetch));
    // Our own drop does not count towards the mailbox failover.
    expect(events.where((e) => e.name == DiagEvt.ohUnreachable), isEmpty);
    await _connected(net);
    expect(node.connections, before + 1);

    await net.client.fetchMessages(a);
    expect(node.fetches.last.limit, 50);
  }, timeout: _longTimeout);

  test('a sweep does not ask a node for a new mailbox after it left a renewal '
      'unanswered', () async {
    final net = await _network(nodes: 2);
    final [silent, other] = net.nodes;
    silent.answersRegistration = false;
    await _partner(net);
    // Expired, of another channel: only its renewal concerns the silent node.
    final old = await _mailbox(silent, channelId: 'other');
    old.expiresAtMs = DateTime.now().millisecondsSinceEpoch - 1000;
    await net.client.restoreOutboundHandle(old);
    await net.client.restoreOutboundHandle(await _mailbox(other));
    // A second expired one elsewhere, settled next: its answer is held until
    // the silent node is connected again.
    final slow = await _mailbox(other, channelId: 'slow');
    slow.expiresAtMs = old.expiresAtMs;
    await net.client.restoreOutboundHandle(slow);
    other.hold.add(150);
    final before = silent.connections;

    final sweep = net.client.sweepOhRedundancy();
    await waitFor(
      () => other.held.isNotEmpty,
      timeout: const Duration(seconds: 15),
      description: 'the renewal elsewhere',
    );
    await _connected(net);
    other.hold.clear();
    other.held.single.answer(
      (RegisterOhResponse()..status = Status.OK).writeToBuffer(),
    );
    await sweep;

    expect(silent.registrations, hasLength(1));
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
