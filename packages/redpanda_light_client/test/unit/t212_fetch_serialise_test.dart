// Overlapping fetches (T212): a client instance runs its `fetchMessages`
// calls one after the other. Overlapping calls — for the same or for different
// mailboxes — each get their own response as long as every response arrives
// within its timeout, none of them waits out the response timeout, and the time
// a call spends queued behind another one does not count against its own
// response timeout. After a timeout nothing more is sent on that connection
// (see t233_fetch_correlation_test.dart).
//
// Drives the real fetch path against the scripted node of the T20 loopback
// suite (plaintext transport).

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart' as fixnum;
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/crypto/channel_message.dart';
import 'package:redpanda_light_client/src/crypto/oh_keypair.dart';
import 'package:redpanda_light_client/src/crypto/ratchet.dart';
import 'package:redpanda_light_client/src/domain/oh_fetch_status.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:redpanda_light_client/src/generated/outbound.pb.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';
import 'package:redpanda_light_client/src/peer_repository.dart';

import '../helpers/scripted_socket.dart';

/// Short enough to keep the suite fast, long enough that a scripted answer
/// (delayed by [_answerDelay]) always arrives in time.
const _fetchTimeout = Duration(milliseconds: 1500);
const _answerDelay = Duration(milliseconds: 50);

/// One receiving mailbox of its own 1:1 channel, with the counterpart side
/// of that channel's ratchet.
class _Mailbox {
  _Mailbox(this.oh, this.partner);

  final OHRegistration oh;
  final RatchetSession partner;
  String get channelId => oh.channelId!;
}

/// Scripted node: answers each fetch (152) for a mailbox with that
/// mailbox's queued items (once), after [_answerDelay]. Mailboxes listed in
/// [silent] get no answer; mailboxes listed in [garbage] get an undecodable
/// response body. Records the mailbox and the cursor of every fetch request.
class _Node {
  _Node(this.socket) {
    socket.onCommandFrame = _handle;
  }

  final ScriptedSocket socket;
  final items = <String, List<MailItem>>{};
  Duration answerDelay = _answerDelay;
  final silent = <String>{};
  final garbage = <String>{};
  final fetchedOhs = <String>[];
  final fetchedCursors = <int>[];

  void _handle(int command, Uint8List payload) {
    if (command == 152) {
      final request = FetchRequest.fromBuffer(payload);
      final key = _key(request.ohId);
      fetchedOhs.add(key);
      fetchedCursors.add(request.cursor.toInt());
      if (silent.contains(key)) return;
      final batch = items.remove(key) ?? <MailItem>[];
      final body = garbage.contains(key)
          ? <int>[0xff, 0xff, 0xff, 0xff]
          : (FetchResponse()
                  ..status = Status.OK
                  ..nextCursor = fixnum.Int64(
                    request.cursor.toInt() + batch.length,
                  )
                  ..items.addAll(batch))
                .writeToBuffer();
      Future<void>.delayed(answerDelay, () => socket.replyCommand(153, body));
    } else if (command == 156) {
      socket.replyCommand(
        157,
        (AckFetchResponse()..status = Status.OK).writeToBuffer(),
      );
    }
  }
}

String _key(List<int> ohId) => ohId.join(',');

Future<(RedPandaLightClient, _Node)> _connectedClient({
  PeerRepository? peerRepository,
}) async {
  final socket = ScriptedSocket(acksSubscribe: true);
  final keys = await KeyPair.generate();
  final client = RedPandaLightClient(
    selfNodeId: NodeId.fromPublicKey(keys),
    selfKeys: keys,
    seeds: ['scripted:1'],
    fetchResponseTimeout: _fetchTimeout,
    peerRepository: peerRepository,
    socketFactory: (h, p) async {
      if (h != 'scripted') {
        throw const SocketException('test: only the scripted node is dialable');
      }
      return socket;
    },
  );
  addTearDown(client.disconnect);
  final node = _Node(socket);
  await client.connect();
  final deadline = DateTime.now().add(const Duration(seconds: 15));
  while (client.activePeerAddresses.isEmpty) {
    if (DateTime.now().isAfter(deadline)) {
      fail('peer never became handshake-verified');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  return (client, node);
}

/// A receiving mailbox for channel [channelId] (not restored, so no poll
/// loop competes with the explicit fetches of the test).
Future<_Mailbox> _mailbox(
  RedPandaLightClient client,
  String channelId,
  int seed,
) async {
  final channelKey = List<int>.generate(32, (i) => seed + i);
  client.addChannelKeys(
    channelId,
    channelKey,
    counterpartOhId: Uint8List.fromList(
      List<int>.generate(20, (i) => seed + 100 + i),
    ),
    isChannelCreator: false,
  );
  final oh = OHRegistration(
    ohId: List<int>.generate(20, (i) => seed + i),
    keypair: await OHKeypair.generate(),
    expiresAtMs: DateTime.now()
        .add(const Duration(days: 7))
        .millisecondsSinceEpoch,
    channelId: channelId,
  );
  final partner = await RatchetSession.create(
    channelKey: channelKey,
    isChannelCreator: true,
  );
  return _Mailbox(oh, partner);
}

Future<void> _queue(_Node node, _Mailbox mailbox, String content) async {
  final message = ChannelMessage(
    messageId: Uint8List.fromList(
      List<int>.filled(16, content.codeUnits.first),
    ),
    timestampMs: DateTime.now().millisecondsSinceEpoch,
    content: content,
  );
  final payload = await mailbox.partner.encrypt(message, mailbox.channelId);
  node.items
      .putIfAbsent(_key(mailbox.oh.ohId), () => [])
      .add(
        MailItem(
          payload: payload,
          receivedAtMs: fixnum.Int64(DateTime.now().millisecondsSinceEpoch),
        ),
      );
}

/// Records every failed fetch the client reports.
List<String> _failures(RedPandaLightClient client) {
  final failures = <String>[];
  final sub = client.stateUpdates.listen((s) {
    if (s is OhFetchStatus && !s.success) {
      failures.add('${s.channelId}: ${s.detail}');
    }
  });
  addTearDown(sub.cancel);
  return failures;
}

void main() {
  setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
  tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

  // asking on while the cursor rises is for protocol 24 only
  test('a short answer to a full batch is not followed up', () async {
    final (client, node) = await _connectedClient();
    final a = await _mailbox(client, 'chan-a', 10);
    await client.restoreOutboundHandle(a.oh);
    await _queue(node, a, 'A message');

    expect(await client.fetchMessages(a.oh), hasLength(1));
    expect(a.oh.lastCursor, 1);
    expect(client.queuedFollowUpsForTesting, isEmpty);
  });

  test('two overlapping fetches for different mailboxes each return their own '
      'items without a timeout', () async {
    final (client, node) = await _connectedClient();
    final a = await _mailbox(client, 'chan-a', 10);
    final b = await _mailbox(client, 'chan-b', 40);
    await _queue(node, a, 'A message');
    await _queue(node, b, 'B message');
    final failures = _failures(client);

    final results = await Future.wait([
      client.fetchMessages(a.oh),
      client.fetchMessages(b.oh),
    ]);

    expect(results[0].map((m) => m.body.text), ['A message']);
    expect(results[1].map((m) => m.body.text), ['B message']);
    expect(failures, isEmpty);
    expect(a.oh.lastCursor, 1);
    expect(b.oh.lastCursor, 1);
  });

  test('two overlapping fetches for the same mailbox both complete without a '
      'timeout and surface the item once', () async {
    final (client, node) = await _connectedClient();
    final a = await _mailbox(client, 'chan-a', 10);
    await _queue(node, a, 'A message');
    final failures = _failures(client);

    final results = await Future.wait([
      client.fetchMessages(a.oh),
      client.fetchMessages(a.oh),
    ]);

    expect(results.expand((r) => r).map((m) => m.body.text), ['A message']);
    expect(failures, isEmpty);
    // The second request starts from the cursor the first one advanced.
    expect(node.fetchedCursors, [0, 1]);
    expect(a.oh.lastCursor, 1);
  });

  test('a fetch queued behind a slow one still gets its full response '
      'window', () async {
    final (client, node) = await _connectedClient();
    final a = await _mailbox(client, 'chan-a', 10);
    final b = await _mailbox(client, 'chan-b', 40);
    // Both answers together take longer than one timeout.
    node.answerDelay = _fetchTimeout * 0.7;
    await _queue(node, a, 'A message');
    await _queue(node, b, 'B message');
    final failures = _failures(client);

    final results = await Future.wait([
      client.fetchMessages(a.oh),
      client.fetchMessages(b.oh),
    ]);

    expect(results.expand((r) => r).map((m) => m.body.text), [
      'A message',
      'B message',
    ]);
    expect(failures, isEmpty);
  });

  test('a fetch queued behind one that times out is not sent on the dropped '
      'connection', () async {
    final (client, node) = await _connectedClient();
    final a = await _mailbox(client, 'chan-a', 10);
    final b = await _mailbox(client, 'chan-b', 40);
    node.silent.add(_key(a.oh.ohId));
    await _queue(node, b, 'B message');
    final failures = _failures(client);

    final results = await Future.wait([
      client.fetchMessages(a.oh),
      client.fetchMessages(b.oh),
    ]);

    expect(results[0], isEmpty);
    expect(results[1], isEmpty);
    await pumpEventQueue();
    expect(failures, ['chan-a: timeout', 'chan-b: no active peer']);
    expect(node.fetchedOhs, [_key(a.oh.ohId)]);
  });

  test('a fetch that fails reports the error to its own caller and does not '
      'block the next one', () async {
    final (client, node) = await _connectedClient();
    final a = await _mailbox(client, 'chan-a', 10);
    final b = await _mailbox(client, 'chan-b', 40);
    node.garbage.add(_key(a.oh.ohId));
    await _queue(node, b, 'B message');
    final failures = _failures(client);

    final first = client.fetchMessages(a.oh);
    final second = client.fetchMessages(b.oh);

    await expectLater(first, throwsA(isA<Exception>()));
    expect((await second).map((m) => m.body.text), ['B message']);
    expect(failures, isEmpty);
  });

  test('a fetch queued behind a running one when the client disconnects '
      'returns no items and sends no request', () async {
    final peers = InMemoryPeerRepository();
    final (client, node) = await _connectedClient(peerRepository: peers);
    final a = await _mailbox(client, 'chan-a', 10);
    final b = await _mailbox(client, 'chan-b', 40);
    // B is hosted on its own node, so a fetch for it that got as far as
    // looking up its host would ask for a connection to that node.
    final hostedB = OHRegistration(
      ohId: b.oh.ohId,
      keypair: b.oh.keypair,
      expiresAtMs: b.oh.expiresAtMs,
      channelId: b.channelId,
      serverEndpoint: 'other-host:1',
    );
    node.silent.add(_key(a.oh.ohId));
    await _queue(node, b, 'B message');

    final first = client.fetchMessages(a.oh);
    final second = client.fetchMessages(hostedB);
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (node.fetchedOhs.isEmpty) {
      if (DateTime.now().isAfter(deadline)) fail('A was never requested');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await client.disconnect();

    expect(await first, isEmpty);
    expect(await second, isEmpty);
    expect(node.fetchedOhs, [_key(a.oh.ohId)]);
    expect(peers.knownAddresses, isNot(contains('other-host:1')));
  });
}
