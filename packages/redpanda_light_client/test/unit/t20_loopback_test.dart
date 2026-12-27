import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart' as fixnum;
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/crypto/channel_message.dart';
import 'package:redpanda_light_client/src/crypto/message_crypto_v3.dart';
import 'package:redpanda_light_client/src/domain/channel.dart';
import 'package:redpanda_light_client/src/domain/decrypted_message.dart';
import 'package:hex/hex.dart';
import 'package:redpanda_light_client/src/generated/outbound.pb.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import 'package:redpanda_light_client/src/peer_repository.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';

import '../helpers/garlic_test_utils.dart';
import '../helpers/scripted_socket.dart';

/// Client wired to a [ScriptedSocket] with a peer repository pre-seeded with
/// relay candidates (so the garlic-only loopback can build a real route);
/// waits until the peer is verified.
Future<(RedPandaLightClient, ScriptedSocket, List<TestHop>)>
connectedClient() async {
  final socket = ScriptedSocket(acksSubscribe: true);
  final repo = InMemoryPeerRepository();
  final relays = <TestHop>[];
  for (var i = 0; i < 3; i++) {
    final hop = await TestHop.generate(i + 1);
    relays.add(hop);
    repo.updatePeer(
      '10.3.0.$i:5000',
      nodeId: HEX.encode(hop.nodeId),
      encryptionPublicKey: HEX.encode(hop.keys.publicKey),
    );
  }
  final keys = await KeyPair.generate();
  final client = RedPandaLightClient(
    selfNodeId: NodeId.fromPublicKey(keys),
    selfKeys: keys,
    seeds: ['scripted:1'],
    peerRepository: repo,
    // Only the scripted node is dialable; the relays are KNOWN peers (garlic
    // hop candidates), never open connections.
    socketFactory: (h, p) async {
      if (h != 'scripted') {
        throw const SocketException('test: only the scripted node is dialable');
      }
      return socket;
    },
  );
  await client.connect();
  final deadline = DateTime.now().add(const Duration(seconds: 15));
  while (client.activePeerAddresses.isEmpty) {
    if (DateTime.now().isAfter(deadline)) {
      fail('peer never became handshake-verified');
    }
    await Future.delayed(const Duration(milliseconds: 10));
  }
  return (client, socket, relays);
}

/// Scripted node behavior for the loopback flow: answers OH registrations
/// (150) with OK; peels each garlic deposit (142) with the known relay keys
/// and captures its payload (T45: the loopback is garlic-only now — no direct
/// 141 deposit); and answers fetches (152) with every payload deposited so far
/// (delivered once, while [deliverOnFetch] is true). The R-ACK return path of
/// the deposit is ignored — the loopback proves delivery via the fetch round
/// trip, not the R-ACK.
class LoopbackNodeScript {
  final ScriptedSocket socket;
  final List<TestHop> relays;
  bool deliverOnFetch;
  int deposits = 0;
  final _mailbox = <List<int>>[];
  var _cursor = 0;

  LoopbackNodeScript(this.socket, this.relays, {required this.deliverOnFetch}) {
    socket.onCommandFrame = _handle;
  }

  /// Pre-seeds the mailbox with a payload, as if deposited earlier (e.g. a
  /// stale self-test replayed by a T40 cursor heal).
  void seed(List<int> content) => _mailbox.add(content);

  void _handle(int command, Uint8List payload) {
    if (command == 150) {
      final response = RegisterOhResponse()..status = Status.OK;
      socket.replyCommand(151, response.writeToBuffer());
    } else if (command == 142) {
      deposits++;
      // Peel asynchronously; the loopback schedules its fetch 1 s later, well
      // after this fast crypto peel completes.
      unawaited(() async {
        final deposit = await peelGarlicDeposit(payload, relays);
        if (deposit != null) _mailbox.add(deposit.payload);
      }());
    } else if (command == 152) {
      final response = FetchResponse()..status = Status.OK;
      if (deliverOnFetch) {
        for (final content in _mailbox) {
          _cursor++;
          response.items.add(
            MailItem()
              ..payload = content
              ..receivedAtMs = fixnum.Int64(
                DateTime.now().millisecondsSinceEpoch,
              ),
          );
        }
        _mailbox.clear();
      }
      response.nextCursor = fixnum.Int64(_cursor);
      socket.replyCommand(153, response.writeToBuffer());
    }
  }
}

void main() {
  // Plaintext scripted-socket suite: the key exchange never completes, so
  // let commands flow right after the magic (T156 test seam).
  setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
  tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

  group('T20 runLoopbackTest', () {
    test('round trip: deposit comes back via fetch, never surfaces as a '
        'chat message', () async {
      final (client, socket, relays) = await connectedClient();
      addTearDown(client.disconnect);
      LoopbackNodeScript(socket, relays, deliverOnFetch: true);

      final channel = await Channel.generate('Test');
      client.addChannelKeys(
        channel.id,
        channel.encryptionKey,
        isChannelCreator: true,
      );
      await client.registerOutboundHandle(channelId: channel.id);

      final incoming = <DecryptedMessage>[];
      final sub = client.incomingMessages.listen(incoming.add);
      addTearDown(sub.cancel);

      final result = await client.runLoopbackTest(channel.id);

      expect(result.success, isTrue, reason: 'error: ${result.error}');
      expect(result.roundtripMs, isNotNull);
      // The deposit travels a real garlic route (T45: never direct).
      expect(result.hopCount, greaterThan(0));

      // The test message must have been swallowed by the fetch pipeline.
      await Future.delayed(const Duration(milliseconds: 100));
      expect(incoming, isEmpty);
    });

    test('a re-delivered self-test without a pending entry is swallowed, '
        'not surfaced as a chat message', () async {
      final (client, socket, relays) = await connectedClient();
      addTearDown(client.disconnect);
      final node = LoopbackNodeScript(socket, relays, deliverOnFetch: true);

      final channel = await Channel.generate('Test');
      client.addChannelKeys(
        channel.id,
        channel.encryptionKey,
        isChannelCreator: true,
      );
      await client.registerOutboundHandle(channelId: channel.id);

      // A stale self-test deposit from a previous app run: same payload
      // content, but its message id has no pending completer (e.g. replayed
      // after a T40 cursor heal on the node).
      final stale = await MessageCryptoV3.encrypt(
        ChannelMessage(
          messageId: Uint8List.fromList(List<int>.generate(16, (i) => i)),
          timestampMs: DateTime.now().millisecondsSinceEpoch,
          content: 'loopback self-test',
        ),
        channel.encryptionKey,
        channel.id,
      );
      node.seed(stale);

      final incoming = <DecryptedMessage>[];
      final sub = client.incomingMessages.listen(incoming.add);
      addTearDown(sub.cancel);

      // The fresh loopback run flushes both the stale and the fresh item.
      final result = await client.runLoopbackTest(channel.id);
      expect(result.success, isTrue, reason: 'error: ${result.error}');

      await Future.delayed(const Duration(milliseconds: 100));
      expect(incoming, isEmpty);
    });

    test('no own mailbox → failure result, nothing sent', () async {
      final (client, socket, relays) = await connectedClient();
      addTearDown(client.disconnect);
      final node = LoopbackNodeScript(socket, relays, deliverOnFetch: true);

      final channel = await Channel.generate('Test');
      client.addChannelKeys(
        channel.id,
        channel.encryptionKey,
        isChannelCreator: true,
      );
      // No registerOutboundHandle — the channel has no own mailbox.

      final result = await client.runLoopbackTest(channel.id);

      expect(result.success, isFalse);
      expect(result.error, contains('no own mailbox'));
      expect(node.deposits, equals(0));
    });

    test('message never comes back → timeout failure; a late arrival is '
        'still swallowed', () async {
      final (client, socket, relays) = await connectedClient();
      addTearDown(client.disconnect);
      // Deposits are accepted but fetches return an empty mailbox.
      final node = LoopbackNodeScript(socket, relays, deliverOnFetch: false);

      final channel = await Channel.generate('Test');
      client.addChannelKeys(
        channel.id,
        channel.encryptionKey,
        isChannelCreator: true,
      );
      await client.registerOutboundHandle(channelId: channel.id);

      final incoming = <DecryptedMessage>[];
      final sub = client.incomingMessages.listen(incoming.add);
      addTearDown(sub.cancel);

      final result = await client.runLoopbackTest(
        channel.id,
        timeout: const Duration(milliseconds: 500),
      );
      expect(result.success, isFalse);
      expect(result.error, contains('not received within'));

      // The node starts delivering only after the test already timed out:
      // the late test message must be swallowed, not shown as a chat
      // message. The second loopback run triggers the poll that flushes
      // both the stale and the fresh test message.
      node.deliverOnFetch = true;
      final missed = await client.runLoopbackTest(
        channel.id,
        timeout: const Duration(seconds: 10),
      );
      expect(missed.success, isTrue);
      await Future.delayed(const Duration(milliseconds: 100));
      expect(incoming, isEmpty);
    });
  });
}
