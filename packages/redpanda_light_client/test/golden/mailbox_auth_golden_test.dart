// Golden tests, format (e): signed mailbox requests (register / renew,
// fetch, ack, subscribe) — T189 / MS-CA phase 1. See test/golden/README.md.
// These tests must stay unchanged and green while the light client's
// cryptography moves behind ports.
import 'dart:io';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart';
import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/crypto/oh_id.dart';
import 'package:redpanda_light_client/src/crypto/oh_keypair.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:redpanda_light_client/src/generated/outbound.pb.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import 'package:test/test.dart';

import 'support/golden_file.dart';
import 'support/randomness.dart';
import 'support/reference_crypto.dart';
import 'support/reference_node.dart';

// Wire command bytes (redpandaj `Command`).
const int cmdRegister = 150;
const int cmdRegisterRes = 151;
const int cmdFetch = 152;
const int cmdFetchRes = 153;
const int cmdAck = 156;
const int cmdAckRes = 157;
const int cmdSubscribe = 159;
const int cmdSubscribeRes = 160;

/// Version byte every signed command body starts with (Ed25519, MS03).
const int signingVersion = 0x02;

// The signed bytes of each request, laid out by the reference. All integers
// big-endian.

/// `[0x02][150][20 oh_id][8 requested_expires_at][8 timestamp_ms][nonce]`.
Uint8List refRegisterSigningBytes({
  required List<int> ohId,
  required int requestedExpiresAt,
  required int timestampMs,
  required List<int> nonce,
}) => cat([
  [signingVersion, cmdRegister],
  ohId,
  u64(requestedExpiresAt),
  u64(timestampMs),
  nonce,
]);

/// `[0x02][152][20 oh_id][8 timestamp_ms][nonce][4 limit][8 cursor]`.
Uint8List refFetchSigningBytes({
  required List<int> ohId,
  required int timestampMs,
  required List<int> nonce,
  required int limit,
  required int cursor,
}) => cat([
  [signingVersion, cmdFetch],
  ohId,
  u64(timestampMs),
  nonce,
  u32(limit),
  u64(cursor),
]);

/// `[0x02][156][20 oh_id][8 acked_sequence_id][8 timestamp_ms][nonce]`.
Uint8List refAckSigningBytes({
  required List<int> ohId,
  required int ackedSequenceId,
  required int timestampMs,
  required List<int> nonce,
}) => cat([
  [signingVersion, cmdAck],
  ohId,
  u64(ackedSequenceId),
  u64(timestampMs),
  nonce,
]);

/// `[0x02][159][20 oh_id][8 timestamp_ms][nonce]`.
Uint8List refSubscribeSigningBytes({
  required List<int> ohId,
  required int timestampMs,
  required List<int> nonce,
}) => cat([
  [signingVersion, cmdSubscribe],
  ohId,
  u64(timestampMs),
  nonce,
]);

void main() {
  final golden = GoldenFile('mailbox_auth');
  tearDownAll(golden.saveIfRecording);

  final seed = pattern(32, 0x0b, 9);
  final ohId = pattern(20, 0xd1, 3);
  final nonce = pattern(16, 0x66, 7);
  const timestampMs = 1797000000000;
  const expiresAt = 1797604800000; // + 7 days

  group('OHKeypair', () {
    test('fixed: verify key and exact signatures per request layout', () async {
      final keypair = await OHKeypair.fromPrivateKeyBytes(seed);
      expect(hex(keypair.privateKeyBytes), hex(seed));
      expect(hex(keypair.publicKeyBytes), hex(await refEd25519Public(seed)));
      golden.pin('publicKey', hex(keypair.publicKeyBytes));
      expect(OHKeypair.signingVersion, signingVersion);

      // OHKeypair.sign takes the body WITHOUT the version byte and signs
      // `[0x02] ‖ body`.
      final layouts = <String, Uint8List>{
        'register': refRegisterSigningBytes(
          ohId: ohId,
          requestedExpiresAt: expiresAt,
          timestampMs: timestampMs,
          nonce: nonce,
        ),
        'fetch': refFetchSigningBytes(
          ohId: ohId,
          timestampMs: timestampMs,
          nonce: nonce,
          limit: 50,
          cursor: 41,
        ),
        'ack': refAckSigningBytes(
          ohId: ohId,
          ackedSequenceId: 41,
          timestampMs: timestampMs,
          nonce: nonce,
        ),
        'subscribe': refSubscribeSigningBytes(
          ohId: ohId,
          timestampMs: timestampMs,
          nonce: nonce,
        ),
      };
      for (final entry in layouts.entries) {
        final versioned = entry.value;
        final body = versioned.sublist(1);
        final signature = await keypair.sign(body);
        expect(signature, hasLength(64));
        expect(
          hex(signature),
          hex(await refEd25519Sign(seed, versioned)),
          reason: '${entry.key}: Ed25519 over [0x02] ‖ body',
        );
        golden.pin('${entry.key}.signingBytes', hex(versioned));
        golden.pin('${entry.key}.signature', hex(signature));
        expect(await keypair.verify(body, signature), isTrue);
        expect(
          await keypair.verify(
            Uint8List.fromList(body)..[body.length - 1] ^= 1,
            signature,
          ),
          isFalse,
        );
        // The version byte is part of what is signed.
        expect(
          await refEd25519Verify(keypair.publicKeyBytes, body, signature),
          isFalse,
        );
      }
    });

    test('frozen: a signature of the reference verifies; generate() is a '
        'consistent Ed25519 pair', () async {
      final keypair = await OHKeypair.fromPrivateKeyBytes(seed);
      final body = pattern(45, 0x90, 3);
      final stored = unhex(
        await golden.frozen<String>(
          'reference.signature',
          () async => hex(
            await refEd25519Sign(
              seed,
              cat([
                [signingVersion],
                body,
              ]),
            ),
          ),
        ),
      );
      expect(await keypair.verify(body, stored), isTrue);

      final fresh = await OHKeypair.generate();
      expect(fresh.privateKeyBytes, hasLength(32));
      expect(
        hex(fresh.publicKeyBytes),
        hex(await refEd25519Public(fresh.privateKeyBytes)),
      );
    });
  });

  group('requests of RedPandaLightClient, captured by a scripted node', () {
    test('reference: every signed request carries the exact signature over '
        'the reconstructed signing bytes', () async {
      final node = await ReferenceNode.create();
      // The node answers every request with OK.
      node.onCommand = (command) {
        switch (command.command) {
          case cmdRegister:
            final request = RegisterOhRequest.fromBuffer(command.payload);
            node.sendCommand(
              cmdRegisterRes,
              (RegisterOhResponse()
                    ..status = Status.OK
                    ..expiresAtMs = request.requestedExpiresAt)
                  .writeToBuffer(),
            );
          case cmdFetch:
            node.sendCommand(
              cmdFetchRes,
              (FetchResponse()
                    ..status = Status.OK
                    ..nextCursor = Int64.ZERO)
                  .writeToBuffer(),
            );
          case cmdAck:
            node.sendCommand(
              cmdAckRes,
              (AckFetchResponse()..status = Status.OK).writeToBuffer(),
            );
          case cmdSubscribe:
            node.sendCommand(
              cmdSubscribeRes,
              (SubscribeResponse()..status = Status.OK).writeToBuffer(),
            );
        }
      };

      final keys = await KeyPair.generate();
      final client = RedPandaLightClient(
        selfNodeId: NodeId.fromPublicKey(keys),
        selfKeys: keys,
        seeds: const ['golden:23'],
        socketFactory: (h, p) async => node,
        lookup: (host) async => const <InternetAddress>[],
      );
      addTearDown(client.disconnect);
      await client.connect();
      await eventually(
        () => client.activePeerAddresses.isNotEmpty || node.failure != null,
        timeout: const Duration(seconds: 15),
        what: 'encrypted connection to the scripted node',
      );
      expect(node.failure, isNull);

      // A restored mailbox with a FIXED key and the id derived from it (only
      // such a mailbox is renewed).
      final keypair = await OHKeypair.fromPrivateKeyBytes(seed);
      final restoredId = OhId.derive(keypair.publicKeyBytes);
      final restored = OHRegistration(
        ohId: restoredId,
        keypair: keypair,
        expiresAtMs: expiresAt,
        lastCursor: 41,
      );
      // Not handed to the client (`restoreOutboundHandle`): that would start
      // its poll loop, whose own fetch could overlap the explicit one and
      // take over its response slot, so a timed-out fetch would pass the
      // `isEmpty` check. The calls below work on the registration given.
      expect(await client.fetchMessages(restored), isEmpty);
      expect(await client.ackFetch(restored, 41), isTrue);
      expect(await client.renewOutboundHandle(restored), isTrue);
      // A mailbox the client creates itself (fresh key and id).
      final created = await client.registerOutboundHandle();
      expect(created.ohId, hasLength(20));

      int count(int command) =>
          node.clientCommands.where((c) => c.command == command).length;
      // Each confirmed register / renew is followed by a subscribe.
      await eventually(
        () => count(cmdSubscribe) >= 2 || node.failure != null,
        what: 'subscribe for both mailboxes',
      );
      expect(node.failure, isNull);
      await client.disconnect();

      Uint8List seedOf(List<int> requestOhId) {
        if (hex(requestOhId) == hex(restoredId)) return seed;
        expect(hex(requestOhId), hex(created.ohId), reason: 'unknown mailbox');
        return created.keypair.privateKeyBytes;
      }

      Future<void> expectSigned(
        List<int> requestOhId,
        Uint8List signingBytes,
        List<int> signature,
        List<int> requestNonce,
      ) async {
        expect(requestNonce, hasLength(16));
        final signSeed = seedOf(requestOhId);
        expect(
          hex(signature),
          hex(await refEd25519Sign(signSeed, signingBytes)),
          reason: 'command ${signingBytes[1]}',
        );
        expect(
          await refEd25519Verify(
            await refEd25519Public(signSeed),
            signingBytes,
            signature,
          ),
          isTrue,
        );
      }

      final seen = <int, int>{};
      for (final command in List.of(node.clientCommands)) {
        seen.update(command.command, (n) => n + 1, ifAbsent: () => 1);
        switch (command.command) {
          case cmdRegister:
            final r = RegisterOhRequest.fromBuffer(command.payload);
            expect(
              hex(r.ohAuthPublicKey),
              hex(await refEd25519Public(seedOf(r.ohId))),
            );
            expect(
              r.requestedExpiresAt.toInt() - r.timestampMs.toInt(),
              const Duration(days: 7).inMilliseconds,
            );
            await expectSigned(
              r.ohId,
              refRegisterSigningBytes(
                ohId: r.ohId,
                requestedExpiresAt: r.requestedExpiresAt.toInt(),
                timestampMs: r.timestampMs.toInt(),
                nonce: r.nonce,
              ),
              r.signature,
              r.nonce,
            );
          case cmdFetch:
            final r = FetchRequest.fromBuffer(command.payload);
            expect(r.limit, 50);
            await expectSigned(
              r.ohId,
              refFetchSigningBytes(
                ohId: r.ohId,
                timestampMs: r.timestampMs.toInt(),
                nonce: r.nonce,
                limit: r.limit,
                cursor: r.cursor.toInt(),
              ),
              r.signature,
              r.nonce,
            );
          case cmdAck:
            final r = AckFetchRequest.fromBuffer(command.payload);
            expect(r.ackedSequenceId.toInt(), 41);
            await expectSigned(
              r.ohId,
              refAckSigningBytes(
                ohId: r.ohId,
                ackedSequenceId: r.ackedSequenceId.toInt(),
                timestampMs: r.timestampMs.toInt(),
                nonce: r.nonce,
              ),
              r.signature,
              r.nonce,
            );
          case cmdSubscribe:
            final r = SubscribeRequest.fromBuffer(command.payload);
            await expectSigned(
              r.ohId,
              refSubscribeSigningBytes(
                ohId: r.ohId,
                timestampMs: r.timestampMs.toInt(),
                nonce: r.nonce,
              ),
              r.signature,
              r.nonce,
            );
        }
      }
      expect(seen[cmdRegister], greaterThanOrEqualTo(2));
      expect(seen[cmdFetch], greaterThanOrEqualTo(1));
      expect(seen[cmdAck], 1);
      expect(seen[cmdSubscribe], greaterThanOrEqualTo(2));

      // The first fetch is the one for the restored mailbox at cursor 41.
      final firstFetch = FetchRequest.fromBuffer(
        node.clientCommands.firstWhere((c) => c.command == cmdFetch).payload,
      );
      expect(hex(firstFetch.ohId), hex(restoredId));
      expect(firstFetch.cursor.toInt(), 41);
    });
  });

  test('random: OHKeypair.generate draws a seed per mailbox', () async {
    final keypairs = [for (var i = 0; i < 3; i++) await OHKeypair.generate()];
    expectAllDistinct([
      for (final keypair in keypairs) keypair.privateKeyBytes,
    ], what: 'mailbox seeds');
    for (final keypair in keypairs) {
      expect(keypair.privateKeyBytes, hasLength(32));
      expectNotFiller(keypair.privateKeyBytes, what: 'mailbox seed');
      expect(
        hex(keypair.publicKeyBytes),
        hex(await refEd25519Public(keypair.privateKeyBytes)),
      );
    }
  });
}
