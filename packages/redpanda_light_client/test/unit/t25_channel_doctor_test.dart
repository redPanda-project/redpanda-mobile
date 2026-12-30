import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart' as fixnum;
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/domain/channel.dart';
import 'package:redpanda_light_client/src/domain/channel_doctor_report.dart';
import 'package:hex/hex.dart';
import 'package:redpanda_light_client/src/generated/outbound.pb.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import 'package:redpanda_light_client/src/peer_repository.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';

import '../helpers/garlic_test_utils.dart';
import '../helpers/scripted_socket.dart';

/// Client wired to a [ScriptedSocket]; waits until the peer is verified.
Future<(RedPandaLightClient, ScriptedSocket, List<TestHop>)>
connectedClient() async {
  final socket = ScriptedSocket(acksSubscribe: true);
  final repo = InMemoryPeerRepository();
  final relays = <TestHop>[];
  for (var i = 0; i < 3; i++) {
    final hop = await TestHop.generate(i + 1);
    relays.add(hop);
    repo.updatePeer(
      '10.4.0.$i:5000',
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

/// Scripted node for the doctor flow: OH registrations (150) → OK with a
/// 7-day expiry; garlic deposits (142, T45) are peeled with the known relay
/// keys and their payload captured; fetches (152) → deliver captured deposits
/// once while [deliverOnFetch] is true.
class DoctorNodeScript {
  final ScriptedSocket socket;
  final List<TestHop> relays;
  bool deliverOnFetch;
  final _mailbox = <List<int>>[];
  var _cursor = 0;

  DoctorNodeScript(this.socket, this.relays, {required this.deliverOnFetch}) {
    socket.onCommandFrame = _handle;
  }

  void _handle(int command, Uint8List payload) {
    if (command == 150) {
      final response = RegisterOhResponse()
        ..status = Status.OK
        ..expiresAtMs = fixnum.Int64(
          DateTime.now().add(const Duration(days: 7)).millisecondsSinceEpoch,
        );
      socket.replyCommand(151, response.writeToBuffer());
    } else if (command == 142) {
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

DoctorStage stageNamed(ChannelDoctorReport report, String name) =>
    report.stages.firstWhere((s) => s.name == name);

void main() {
  // Plaintext scripted-socket suite: the key exchange never completes, so
  // let commands flow right after the magic (T156 test seam).
  setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
  tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

  group('T25 runChannelDoctor', () {
    test('healthy channel: all seven stages are green', () async {
      final (client, socket, relays) = await connectedClient();
      addTearDown(client.disconnect);
      DoctorNodeScript(socket, relays, deliverOnFetch: true);

      final channel = await Channel.generate('Test');
      client.addChannelKeys(
        channel.id,
        channel.encryptionKey,
        // T44: channel secret enables the rendezvous doctor stage.
        channelSecret: channel.channelSecret,
        counterpartOhId: List<int>.generate(20, (i) => i),
        counterpartOhEndpoint: 'peer:9',
        isChannelCreator: true,
      );
      await client.registerOutboundHandle(channelId: channel.id);
      // Prime a successful fetch so the "last fetch" stage is fresh.
      await client.runLoopbackTest(channel.id);

      final report = await client.runChannelDoctor(channel.id);

      expect(report.stages, hasLength(7));
      for (final stage in report.stages) {
        expect(
          stage.status,
          DoctorStatus.ok,
          reason: '${stage.name}: ${stage.detail}',
        );
        expect(stage.detail, isNotEmpty);
      }
      expect(
        stageNamed(report, 'Loopback self-test').detail,
        contains('Round trip'),
      );
      expect(stageNamed(report, 'Rendezvous').status, DoctorStatus.ok);
    });

    test('not connected: node stage and mailbox stage are red', () async {
      final keys = await KeyPair.generate();
      final client = RedPandaLightClient(
        selfNodeId: NodeId.fromPublicKey(keys),
        selfKeys: keys,
        seeds: const [],
      );
      addTearDown(client.disconnect);

      final channel = await Channel.generate('Test');
      client.addChannelKeys(
        channel.id,
        channel.encryptionKey,
        counterpartOhId: List<int>.generate(20, (i) => i),
        isChannelCreator: true,
      );

      final report = await client.runChannelDoctor(
        channel.id,
        timeout: const Duration(milliseconds: 300),
      );

      final node = stageNamed(report, 'Host node reachable');
      expect(node.status, DoctorStatus.fail);
      expect(node.detail, contains('Not connected'));

      final ownMailbox = stageNamed(report, 'Own mailbox announced');
      expect(ownMailbox.status, DoctorStatus.fail);
      expect(ownMailbox.detail, contains('No own mailbox'));

      // Counterpart OH was provided, so that stage is green even offline.
      expect(
        stageNamed(report, "Recipient's mailbox known").status,
        DoctorStatus.ok,
      );
      // Nothing ever fetched.
      expect(
        stageNamed(report, 'Last fetch success').status,
        DoctorStatus.warn,
      );
      // Loopback cannot run without an own mailbox.
      expect(
        stageNamed(report, 'Loopback self-test').status,
        DoctorStatus.fail,
      );
    });

    test('counterpart OH missing: sending stage is amber', () async {
      final (client, socket, relays) = await connectedClient();
      addTearDown(client.disconnect);
      DoctorNodeScript(socket, relays, deliverOnFetch: true);

      final channel = await Channel.generate('Test');
      // No counterpartOhId registered.
      client.addChannelKeys(
        channel.id,
        channel.encryptionKey,
        isChannelCreator: true,
      );
      await client.registerOutboundHandle(channelId: channel.id);

      final report = await client.runChannelDoctor(channel.id);

      final counterpart = stageNamed(report, "Recipient's mailbox known");
      expect(counterpart.status, DoctorStatus.warn);
      expect(counterpart.detail, contains("Recipient's mailbox unknown"));
    });

    test('loopback never returns: self-test stage is red', () async {
      final (client, socket, relays) = await connectedClient();
      addTearDown(client.disconnect);
      // Deposits accepted, but fetches never return the deposited item.
      DoctorNodeScript(socket, relays, deliverOnFetch: false);

      final channel = await Channel.generate('Test');
      client.addChannelKeys(
        channel.id,
        channel.encryptionKey,
        counterpartOhId: List<int>.generate(20, (i) => i),
        isChannelCreator: true,
      );
      await client.registerOutboundHandle(channelId: channel.id);

      final report = await client.runChannelDoctor(
        channel.id,
        timeout: const Duration(milliseconds: 500),
      );

      final loopback = stageNamed(report, 'Loopback self-test');
      expect(loopback.status, DoctorStatus.fail);
      expect(loopback.detail, contains('did not arrive within'));
    });

    test('own mailbox expired: mailbox stage is red', () async {
      final (client, socket, relays) = await connectedClient();
      addTearDown(client.disconnect);
      DoctorNodeScript(socket, relays, deliverOnFetch: true);

      final channel = await Channel.generate('Test');
      client.addChannelKeys(
        channel.id,
        channel.encryptionKey,
        counterpartOhId: List<int>.generate(20, (i) => i),
        isChannelCreator: true,
      );
      await client.registerOutboundHandle(channelId: channel.id);
      // Force the registration into the past.
      client.registeredOutboundHandles.first.expiresAtMs = DateTime.now()
          .subtract(const Duration(minutes: 1))
          .millisecondsSinceEpoch;

      final report = await client.runChannelDoctor(channel.id);

      final ownMailbox = stageNamed(report, 'Own mailbox announced');
      expect(ownMailbox.status, DoctorStatus.fail);
      expect(ownMailbox.detail, contains('expired'));
    });

    test('own mailbox renewing soon: mailbox stage is amber', () async {
      final (client, socket, relays) = await connectedClient();
      addTearDown(client.disconnect);
      DoctorNodeScript(socket, relays, deliverOnFetch: true);

      final channel = await Channel.generate('Test');
      client.addChannelKeys(
        channel.id,
        channel.encryptionKey,
        counterpartOhId: List<int>.generate(20, (i) => i),
        isChannelCreator: true,
      );
      await client.registerOutboundHandle(channelId: channel.id);
      // Within the 1-day renewal threshold but not expired.
      client.registeredOutboundHandles.first.expiresAtMs = DateTime.now()
          .add(const Duration(hours: 12))
          .millisecondsSinceEpoch;

      final report = await client.runChannelDoctor(channel.id);

      expect(
        stageNamed(report, 'Own mailbox announced').status,
        DoctorStatus.warn,
      );
    });
  });
}
