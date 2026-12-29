/// The mailbox and peer-list commands of the client against a real node with
/// the protocol-24 switch on, whatever `RP_PROTOCOL24` says about the run.
/// Skipped for a JAR without the switch or the mailbox formats (see
/// `protocol24FormatsSkip`); a node with both has to take these commands.
@Tags(['e2e'])
@Timeout(Duration(minutes: 5))
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/crypto/identity/identity.dart';
import 'package:redpanda_light_client/src/crypto/mailbox_auth_v24.dart';
import 'package:redpanda_light_client/src/network/v24/frame_type.dart';
import 'package:test/test.dart';

import '../helpers/memory_crypto_store.dart';
import '../helpers/policy_vectors.dart';
import '../helpers/socket_spy.dart';
import '../helpers/wait_for.dart';
import 'redpanda_node_launcher.dart';
import 'test_helpers.dart';

/// A protocol-24 client with one seed, and what it wrote.
class _Client {
  _Client._(this.client, this.spies);

  final RedPandaLightClient client;
  final List<SocketSpy> spies;

  static Future<_Client> start(int port) async {
    final keys = await KeyPair.generate();
    final spies = <SocketSpy>[];
    final client = RedPandaLightClient(
      selfNodeId: NodeId.fromPublicKey(keys),
      selfKeys: keys,
      seeds: ['127.0.0.1:$port'],
      protocol24: true,
      testRootJson: testnetRootJson,
      socketFactory: (host, port) async {
        final spy = SocketSpy(await Socket.connect(host, port));
        spies.add(spy);
        return spy;
      },
    );
    addTearDown(client.disconnect);
    await useMemoryCryptoStore(client);
    await client.connect();
    expect(await waitForEncryption(client), isTrue);
    return _Client._(client, spies);
  }

  int sent(Command24 command) => spies
      .expand((spy) => spy.types)
      .where((type) => type == command.byte)
      .length;
}

/// A second connection that sends commands by hand and collects the answers.
class _Hand {
  _Hand._(this._client, this._port);

  final _Client _client;
  final int _port;
  final List<(int, List<int>)> _answers = [];

  static Future<_Hand> open(int port) async {
    final hand = _Hand._(await _Client.start(port), port);
    hand._client.client.peerForTesting('127.0.0.1:$port')!.onCommandResponse =
        (command, payload) => hand._answers.add((command, payload));
    return hand;
  }

  /// The body of the [answer] to [command] with [body].
  Future<List<int>> ask(
    Command24 command,
    Uint8List body,
    Command24 answer,
  ) async {
    _answers.clear();
    _client.client
        .peerForTesting('127.0.0.1:$_port')!
        .sendCommand(command.byte, body);
    await waitFor(
      () => _answers.any((a) => a.$1 == answer.byte),
      description: answer.name,
    );
    return _answers.firstWhere((a) => a.$1 == answer.byte).$2;
  }

  Future<void> deposit(OHRegistration oh, List<int> content) async {
    final put = FlaschenpostPut()
      ..content = content
      ..ohId = oh.ohId
      ..wantResponse = true;
    final answer = await ask(
      Command24.flaschenpostPut,
      put.writeToBuffer(),
      Command24.flaschenpostPutRes,
    );
    expect(FlaschenpostPutResponse.fromBuffer(answer).status, Status.OK);
  }

  Future<Status> revoke(OHRegistration oh) async {
    final random = Random.secure();
    final nonce = List<int>.generate(16, (_) => random.nextInt(256));
    final now = DateTime.now().millisecondsSinceEpoch;
    final signer = MailboxRequestSigner(
      await DirectSigner.fromSeed(crypto.registry, oh.keypair.privateKeyBytes),
    );
    final host = _client.client.peerForTesting('127.0.0.1:$_port')!.identity!;
    final auth = await signer.revoke(
      hostFingerprint: host.bytes,
      timestampMs: now,
      nonce: nonce,
    );
    final request = RevokeOhRequest()
      ..ohId = oh.ohId
      ..timestampMs = Int64(now)
      ..nonce = nonce
      ..mergeFromBuffer(auth.fields);
    final answer = await ask(
      Command24.outboundRevokeOhReq,
      request.writeToBuffer(),
      Command24.outboundRevokeOhRes,
    );
    return RevokeOhResponse.fromBuffer(answer).status;
  }
}

/// The items the mailbox polls have handed out, by hash.
List<String> _fetchedItems() {
  final hashes = <String>[];
  final previous = RpDiag.sink;
  final wasEnabled = RpDiag.enabled;
  RpDiag.sink = (event) {
    if (event.name == DiagEvt.fetchItem) {
      hashes.add(event.attrs[DiagKey.itemHash] as String);
    }
  };
  RpDiag.setEnabled(true);
  addTearDown(() {
    RpDiag.setEnabled(wasEnabled);
    RpDiag.sink = previous;
  });
  return hashes;
}

/// The results of the subscribe requests, and the Notify lines of the client.
({List<String> subscribed, List<String> notified}) _notifications() {
  final subscribed = <String>[];
  final notified = <String>[];
  final sink = RpDiag.sink;
  final wasEnabled = RpDiag.enabled;
  final logSink = RpLog.sink;
  final level = RpLog.minLevel;
  RpDiag.sink = (event) {
    if (event.name == DiagEvt.ohSubscribe) {
      subscribed.add(event.attrs[DiagKey.result] as String);
    }
  };
  RpDiag.setEnabled(true);
  RpLog.sink = (message, _) {
    if (message.contains('Notify for OH')) notified.add(message);
  };
  RpLog.minLevel = LogLevel.debug;
  addTearDown(() {
    RpDiag.setEnabled(wasEnabled);
    RpDiag.sink = sink;
    RpLog.sink = logSink;
    RpLog.minLevel = level;
  });
  return (subscribed: subscribed, notified: notified);
}

/// The size of every answer with items a fetch has handled.
List<int> _answerSizes() {
  final sizes = <int>[];
  final line = RegExp(r'fetch phases for (\d+) item');
  final previous = RpLog.sink;
  RpLog.sink = (message, level) {
    final match = line.firstMatch(message);
    final count = match == null ? 0 : int.parse(match[1]!);
    if (count > 0) sizes.add(count);
  };
  addTearDown(() => RpLog.sink = previous);
  return sizes;
}

OHRegistration _copy(
  OHRegistration oh, {
  required int cursor,
  String? channelId,
}) => OHRegistration(
  ohId: oh.ohId,
  keypair: oh.keypair,
  expiresAtMs: oh.expiresAtMs,
  channelId: channelId ?? oh.channelId,
  serverEndpoint: oh.serverEndpoint,
  lastCursor: cursor,
);

/// Waits until the node holds nothing of [oh] any more, asked from the start.
Future<void> _acknowledged(_Client owner, OHRegistration oh) async {
  // a channel of its own, to tell the answer to this fetch from the polls'
  const marker = 'from-the-start';
  final items = _fetchedItems();
  final elapsed = Stopwatch()..start();
  while (true) {
    items.clear();
    final answered = owner.client.stateUpdates.firstWhere(
      (u) => u is OhFetchStatus && u.channelId == marker,
    );
    await owner.client.fetchMessages(_copy(oh, cursor: 0, channelId: marker));
    expect((await answered as OhFetchStatus).success, isTrue);
    if (items.isEmpty) return;
    expect(elapsed.elapsed, lessThan(const Duration(seconds: 20)));
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
}

void main() async {
  const mailboxPort = 20250;
  const listPort = 20251;
  const listedPort = 20252;
  final skip = e2eJarAvailable()
      ? await protocol24FormatsSkip(port: 20253, testRootJson: testnetRootJson)
      : 'no backend JAR';

  group('protocol 24 commands against a node', () {
    final nodes = <RedPandaNodeLauncher>[];

    Future<void> node(int port, {List<String> seeds = const []}) async {
      final launcher = RedPandaNodeLauncher(
        port: port,
        seeds: seeds,
        protocol24: true,
        testRootJson: testnetRootJson,
      );
      nodes.add(launcher);
      await launcher.start();
    }

    tearDown(() async {
      await stopNodes(nodes);
      nodes.clear();
    });

    test('register, deposit, fetch, ack and revoke a mailbox', () async {
      await node(mailboxPort);
      final channel = await Channel.generate('mailbox');
      final owner = await _Client.start(mailboxPort);
      owner.client.addChannelKeys(
        channel.id,
        channel.encryptionKey,
        isChannelCreator: true,
      );
      final seen = _notifications();
      final oh = await registerConfirmed(owner.client, channelId: channel.id);
      await waitFor(
        () => seen.subscribed.contains('ok'),
        description: 'the confirmed subscription',
      );
      final other = await _Hand.open(mailboxPort);

      var items = _fetchedItems();
      final single = List.filled(100, 1);
      await other.deposit(oh, single);
      await waitFor(
        () => items.contains(RpDiag.hash16(single)),
        description: 'the deposited item',
      );
      await waitFor(
        () => seen.notified.isNotEmpty,
        description: 'the Notify for the deposit',
      );
      await waitFor(() => owner.sent(Command24.outboundAckFetchReq) > 0);
      await _acknowledged(owner, oh);
      final cursor = oh.lastCursor;
      expect(cursor, greaterThan(0));
      await owner.client.disconnect();

      // more than the node puts into one answer, waiting for the owner
      final several = [
        for (var i = 0; i < 5; i++) List.filled(40 * 1024, 10 + i),
      ];
      for (final content in several) {
        await other.deposit(oh, content);
      }
      final back = await _Client.start(mailboxPort);
      back.client.addChannelKeys(
        channel.id,
        channel.encryptionKey,
        isChannelCreator: true,
      );
      items = _fetchedItems();
      final sizes = _answerSizes();
      final restored = _copy(oh, cursor: cursor);
      await back.client.restoreOutboundHandle(restored);
      await waitFor(
        () => items.length >= several.length,
        description: 'all five items',
      );
      expect(items, several.map(RpDiag.hash16));
      expect(sizes, [3, 2]);
      // two answers with items and the empty one that ends the asking
      await waitFor(() => back.sent(Command24.outboundFetchReq) >= 3);
      await _acknowledged(back, restored);
      await back.client.disconnect();

      expect(await other.revoke(oh), Status.OK);
      expect(await other.revoke(oh), Status.NOT_FOUND);
    });

    // the address comes from the list, the id from the own handshake there
    test('a peer list gives the address of another node', () async {
      await node(listPort);
      await node(listedPort, seeds: ['127.0.0.1:$listPort']);
      final client = await _Client.start(listPort);
      await waitFor(
        () => client.client.getDebugPeerStats().any(
          (p) => p.address == '127.0.0.1:$listedPort' && p.nodeId != null,
        ),
        timeout: const Duration(seconds: 90),
        interval: const Duration(seconds: 1),
        onPoll: client.client.requestPeerLists,
        description: 'the other node in the peer list',
      );
    });
  }, skip: skip);
}
