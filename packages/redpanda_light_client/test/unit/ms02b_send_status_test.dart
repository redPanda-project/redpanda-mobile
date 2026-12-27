import 'dart:async';

import 'package:fixnum/fixnum.dart' as fixnum;
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/domain/send_exceptions.dart';
import 'package:redpanda_light_client/src/generated/commands.pb.dart';
import 'package:redpanda_light_client/src/generated/outbound.pb.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';

import '../helpers/scripted_socket.dart';

/// Client wired to a [ScriptedSocket]; waits until the peer is verified.
Future<(RedPandaLightClient, ScriptedSocket)> connectedClient() async {
  final socket = ScriptedSocket(acksSubscribe: true);
  final keys = await KeyPair.generate();
  final client = RedPandaLightClient(
    selfNodeId: NodeId.fromPublicKey(keys),
    selfKeys: keys,
    seeds: ['scripted:1'],
    socketFactory: (h, p) async => socket,
  );
  await client.connect();
  final deadline = DateTime.now().add(const Duration(seconds: 15));
  while (client.activePeerAddresses.isEmpty) {
    if (DateTime.now().isAfter(deadline)) {
      fail('peer never became handshake-verified');
    }
    await Future.delayed(const Duration(milliseconds: 10));
  }
  return (client, socket);
}

void main() {
  // Plaintext scripted-socket suite: the key exchange never completes, so
  // let commands flow right after the magic (T156 test seam).
  setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
  tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

  group('MS02b protobuf: FlaschenpostPut want_response / hop_count', () {
    test('roundtrips fields 3 and 4 and stays wire-compatible', () {
      final put = FlaschenpostPut()
        ..content = [1, 2, 3]
        ..ohId = List.generate(20, (i) => i)
        ..wantResponse = true
        ..hopCount = 2;

      final decoded = FlaschenpostPut.fromBuffer(put.writeToBuffer());
      expect(decoded.wantResponse, isTrue);
      expect(decoded.hopCount, equals(2));
      expect(decoded.ohId, equals(List.generate(20, (i) => i)));
    });

    test('pre-MS02b buffer (content + oh_id only) parses with defaults', () {
      final legacy = FlaschenpostPut()
        ..content = [9, 9]
        ..ohId = List.generate(20, (i) => 7);

      final decoded = FlaschenpostPut.fromBuffer(legacy.writeToBuffer());
      expect(decoded.wantResponse, isFalse);
      expect(decoded.hopCount, equals(0));
    });

    test('FlaschenpostPutResponse roundtrips status and server time', () {
      final response = FlaschenpostPutResponse()
        ..status = Status.QUOTA_EXCEEDED
        ..serverTimeMs = fixnum.Int64(1234567890);

      final decoded = FlaschenpostPutResponse.fromBuffer(
        response.writeToBuffer(),
      );
      expect(decoded.status, equals(Status.QUOTA_EXCEEDED));
      expect(decoded.serverTimeMs.toInt(), equals(1234567890));
    });
  });

  group('MS02b ActivePeer: command 158 dispatch', () {
    test(
      'forwards FlaschenpostPutResponse payload to onCommandResponse',
      () async {
        final socket = ScriptedSocket(acksSubscribe: true);
        final keys = await KeyPair.generate();
        final received = <(int, List<int>)>[];

        final peer = ActivePeer(
          address: 'scripted:1',
          selfNodeId: NodeId.fromPublicKey(keys),
          selfKeys: keys,
          socketFactory: (h, p) async => socket,
          onStatusChange: (_) {},
          onDisconnect: () {},
        );
        peer.onCommandResponse = (command, payload) {
          received.add((command, payload));
        };

        await peer.connect();
        await Future.delayed(const Duration(milliseconds: 50));
        expect(peer.isHandshakeVerified, isTrue);

        final response = FlaschenpostPutResponse()..status = Status.OK;
        socket.replyCommand(158, response.writeToBuffer());
        await Future.delayed(const Duration(milliseconds: 50));

        expect(received, hasLength(1));
        expect(received.single.$1, equals(158));
        final decoded = FlaschenpostPutResponse.fromBuffer(received.single.$2);
        expect(decoded.status, equals(Status.OK));
      },
    );
  });

  // NOTE (T45): the former "MS02b sendMessage: deposit response handling"
  // group was removed with the direct-deposit send path — every deposit goes
  // over garlic (command 142). The FlaschenpostPut wire format stays covered
  // by the protobuf roundtrip group above and the "command 158 dispatch"
  // group. Garlic send semantics are covered by ms04_send_garlic_test.dart,
  // t42_multi_oh_test.dart and t213_group_routes_test.dart.

  group('MS02b registerOutboundHandle: RegisterOhResponse handling', () {
    test('RATE_LIMIT throws RateLimitException', () async {
      final (client, socket) = await connectedClient();
      addTearDown(client.disconnect);
      socket.onCommandFrame = (command, payload) {
        if (command != 150) return;
        final response = RegisterOhResponse()..status = Status.RATE_LIMIT;
        socket.replyCommand(151, response.writeToBuffer());
      };

      await expectLater(
        client.registerOutboundHandle(channelId: 'test'),
        throwsA(isA<RateLimitException>()),
      );
      expect(client.registeredOutboundHandles, isEmpty);
    });

    test('OK response adopts the server-side expiry', () async {
      final serverExpiry = DateTime.now()
          .add(const Duration(days: 3))
          .millisecondsSinceEpoch;
      final (client, socket) = await connectedClient();
      addTearDown(client.disconnect);
      socket.onCommandFrame = (command, payload) {
        if (command != 150) return;
        final response = RegisterOhResponse()
          ..status = Status.OK
          ..expiresAtMs = fixnum.Int64(serverExpiry);
        socket.replyCommand(151, response.writeToBuffer());
      };

      final registration = await client.registerOutboundHandle(
        channelId: 'test',
      );
      expect(registration.expiresAtMs, equals(serverExpiry));
    });
  });
}
