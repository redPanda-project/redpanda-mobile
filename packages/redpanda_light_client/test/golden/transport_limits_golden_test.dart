// Golden tests, format (a): transport (LINK), protocol 23 — the receive
// limits of the frame codec, and the handshake for BOTH orderings of the two
// verify keys — T189 / MS-CA phase 1. See test/golden/README.md. These tests
// must stay unchanged and green while the light client's cryptography moves
// behind ports.
//
// `transport_link_golden_test.dart` pins the split on SENDING above 32 KiB
// and runs the handshake against one fixed node identity, where the client's
// random verify key falls on either side by chance. This file pins:
//
// - what `GcmFramedCodec.decrypt` accepts: a full node frame
//   (12 + 32768 + 16), an empty one (12 + 0 + 16, the smallest length), and
//   the lengths just outside (27 and 32797), which are a `FormatException`;
// - the `ActivePeer` handshake against a node whose verify key is certain to
//   sort below the client's, and against one certain to sort above.
import 'dart:typed_data';

import 'package:redpanda_light_client/src/models/connection_status.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';
import 'package:redpanda_light_client/src/security/gcm_framed_codec.dart';
import 'package:test/test.dart';

import 'support/reference_crypto.dart';
import 'support/reference_node.dart';

/// Unsigned lexicographic order of two 32-byte keys.
int _compareKeys(List<int> a, List<int> b) {
  expect(a, hasLength(32));
  expect(b, hasLength(32));
  for (var i = 0; i < 32; i++) {
    if (a[i] != b[i]) return a[i] < b[i] ? -1 : 1;
  }
  return 0;
}

void main() {
  group('receive limits of GcmFramedCodec.decrypt', () {
    final sharedSecret = pattern(32, 0x10, 7);
    final lowKey = unhex(
      '00ff0102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e',
    );
    final highKey = unhex(
      '80000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e',
    );
    // Node → client key, by the reference.
    final serverKey = refTransportKeys(
      sharedSecret: sharedSecret,
      verifyKeyA: lowKey,
      verifyKeyB: highKey,
    ).serverKey;
    Future<GcmFramedCodec> codec() => GcmFramedCodec.deriveForInitiator(
      sharedSecret: sharedSecret,
      ourVerifyKey: lowKey,
      theirVerifyKey: highKey,
    );
    Future<Uint8List> nodeFrame(int counter, List<int> plaintext) =>
        refTransportFrame(
          key: serverKey,
          counter: counter,
          plaintext: plaintext,
        );

    /// Requires [call] to fail through the future with a [FormatException]
    /// whose message is today's for a length field of [length].
    Future<void> expectInvalidLength(
      Future<Object?> Function() call,
      int length,
    ) async {
      final Future<Object?> pending;
      try {
        pending = call();
      } catch (e) {
        fail('length $length: thrown synchronously: $e');
      }
      Object? thrown;
      try {
        await pending;
      } catch (e) {
        thrown = e;
      }
      expect(thrown, isA<FormatException>(), reason: 'length $length');
      expect(
        (thrown! as FormatException).message,
        'invalid GCM frame length: $length',
      );
    }

    test('fixed: a full node frame — 32768 plaintext bytes, length field '
        '12 + 32768 + 16 — opens', () async {
      final full = pattern(32768, 3, 13);
      final frame = await nodeFrame(0, full);
      expect(frame.sublist(0, 4), [0x00, 0x00, 0x80, 0x1c], reason: '32796');
      expect(frame, hasLength(4 + 12 + 32768 + 16));

      final receiver = await codec();
      expect(
        hex(refSha256(await receiver.decrypt(frame))),
        hex(refSha256(full)),
      );
      // The stream goes on: a second full frame and a small one in one read.
      final next = cat([
        await nodeFrame(1, full),
        await nodeFrame(2, [5]),
      ]);
      final out = await receiver.decrypt(next);
      expect(out, hasLength(32769));
      expect(hex(refSha256(out)), hex(refSha256([...full, 5])));

      // Split across reads at every boundary of the frame.
      final split = await codec();
      expect(await split.decrypt(frame.sublist(0, 3)), isEmpty);
      expect(await split.decrypt(frame.sublist(3, 4)), isEmpty);
      expect(await split.decrypt(frame.sublist(4, 16)), isEmpty);
      expect(await split.decrypt(frame.sublist(16, frame.length - 1)), isEmpty);
      expect(
        hex(refSha256(await split.decrypt(frame.sublist(frame.length - 1)))),
        hex(refSha256(full)),
      );
    });

    test('fixed: an empty node frame — length field 12 + 0 + 16 = 28, the '
        'smallest valid one — opens to nothing and counts', () async {
      final empty = await nodeFrame(0, const []);
      expect(empty.sublist(0, 4), [0, 0, 0, 28]);
      expect(empty, hasLength(4 + 28));
      final receiver = await codec();
      expect(await receiver.decrypt(empty), isEmpty);
      // It consumed counter 0: the next frame must carry counter 1.
      expect(await receiver.decrypt(await nodeFrame(1, [5])), [5]);
      // Several empty frames and a command in one read.
      final more = cat([
        await nodeFrame(2, const []),
        await nodeFrame(3, const []),
        await nodeFrame(4, [6]),
      ]);
      expect(await receiver.decrypt(more), [6]);
    });

    test('fixed: a length field of 27 (just too small) or 32797 (max + 1) '
        'is a FormatException, as soon as the four length bytes are '
        'there', () async {
      // The length alone decides — no frame body has arrived yet.
      for (final length in [0, 12, 27, 32797, 65536, 0xffffffff]) {
        final receiver = await codec();
        await expectInvalidLength(() => receiver.decrypt(u32(length)), length);
      }
      // 28 and 32796 are not refused on their length: with only the length
      // field read, the codec waits for the body.
      for (final length in [28, 29, 32796]) {
        final receiver = await codec();
        expect(await receiver.decrypt(u32(length)), isEmpty);
      }

      // A genuine frame of the node with one plaintext byte too many
      // (32769): the key and the tag are right, the length is not.
      final tooLong = await nodeFrame(0, pattern(32769, 1));
      expect(tooLong.sublist(0, 4), [0x00, 0x00, 0x80, 0x1d]);
      final receiver = await codec();
      await expectInvalidLength(() => receiver.decrypt(tooLong), 32797);

      // A too short "frame" behind a good one: the good one is not handed
      // out by the call that hits the bad length.
      final mixed = await codec();
      await expectInvalidLength(
        () async => mixed.decrypt(
          cat([
            await nodeFrame(0, [5]),
            u32(27),
            pattern(27, 0),
          ]),
        ),
        27,
      );
    });
  });

  group('handshake for both orderings of the verify keys (ActivePeer)', () {
    // Two node identities found by an offline search over the seeds
    // `pattern(28, 0xa0, 3) ‖ uint32 BE i`: their Ed25519 verify keys start
    // with 0x0000 and with 0xffff. A random client verify key sorts on the
    // wanted side of such a key except with probability 2^-16; the client
    // identity is drawn again (at most 4 times) until it does, so the wanted
    // ordering is missed with probability 2^-64 at most.
    const cases = [
      (
        label: 'the node key is the smaller one (salt of the client key)',
        signSeed:
            'a0a3a6a9acafb2b5b8bbbec1c4c7cacdd0d3d6d9dcdfe2e5e8ebeef100002037',
        verifyKey:
            '00002744c64e3f3cae7a445732a9d3f61fd0ba6e48af7e05d938db2158bac5b5',
        nodeIsMin: true,
      ),
      (
        label: 'the node key is the larger one (salt of the node key)',
        signSeed:
            'a0a3a6a9acafb2b5b8bbbec1c4c7cacdd0d3d6d9dcdfe2e5e8ebeef10003a85d',
        verifyKey:
            'ffffc670d349360c14144978fe63d457287aa5f02e6aa5039a13003da2451267',
        nodeIsMin: false,
      ),
    ];

    for (final c in cases) {
      test('reference: ${c.label}', () async {
        final node = await ReferenceNode.create(signSeed: unhex(c.signSeed));
        node.sendInitialPing = false;
        expect(hex(node.verifyKey), c.verifyKey);
        expect(
          hex(node.verifyKey),
          hex(await refEd25519Public(unhex(c.signSeed))),
        );

        late KeyPair keys;
        var draws = 0;
        do {
          keys = await KeyPair.generate();
          draws++;
        } while (draws < 4 &&
            (_compareKeys(node.verifyKey, keys.verifyKeyBytes) < 0) !=
                c.nodeIsMin);

        final statuses = <ConnectionStatus>[];
        final peer = ActivePeer(
          protocol24: false,
          address: 'golden:23',
          selfNodeId: NodeId.fromPublicKey(keys),
          selfKeys: keys,
          socketFactory: (h, p) async => node,
          onStatusChange: statuses.add,
          onDisconnect: () {},
        );
        await peer.connect();
        addTearDown(peer.disconnect);
        await node.keysReady.future.timeout(const Duration(seconds: 10));
        // PING and the peer-list request.
        await eventually(
          () => node.clientFrames.length >= 2 || node.failure != null,
          what: 'two encrypted client frames',
        );
        expect(node.failure, isNull);
        expect(peer.isEncryptionActive, isTrue);
        expect(statuses, contains(ConnectionStatus.connected));

        // Which ordering this run exercised — from the public values the
        // node captured on the wire.
        final clientVerifyKey = node.clientExport!.sublist(0, 32);
        expect(hex(clientVerifyKey), hex(keys.verifyKeyBytes));
        final order = _compareKeys(node.verifyKey, clientVerifyKey);
        expect(
          order,
          c.nodeIsMin ? -1 : 1,
          reason: 'the ordering this case is about was not exercised',
        );

        // The keys, written out for this ordering: the client → node key is
        // salted with the SMALLER verify key, the node → client key with the
        // LARGER one.
        final shared = await refX25519(
          ReferenceNode.ephemeralPrivate,
          node.clientEphemeral!,
        );
        final smaller = c.nodeIsMin ? node.verifyKey : clientVerifyKey;
        final larger = c.nodeIsMin ? clientVerifyKey : node.verifyKey;
        final clientKey = refHkdf(
          ikm: shared,
          salt: smaller,
          info: 'tcp-client',
          length: 32,
        );
        final serverKey = refHkdf(
          ikm: shared,
          salt: larger,
          info: 'tcp-server',
          length: 32,
        );
        expect(hex(node.clientKey!), hex(clientKey));
        expect(hex(node.serverKey!), hex(serverKey));

        // The client's stream so far, byte for byte.
        expect(
          hex(node.clientCipherStream.toBytes()),
          hex(
            cat([
              await refTransportFrame(
                key: clientKey,
                counter: 0,
                plaintext: [5],
              ),
              await refTransportFrame(
                key: clientKey,
                counter: 1,
                plaintext: [7],
              ),
            ]),
          ),
        );

        // The client accepts the node's first frame under the node → client
        // key derived here (a PING) and answers it.
        node.sendRaw(
          await refTransportFrame(key: serverKey, counter: 0, plaintext: [5]),
        );
        await eventually(
          () => node.clientFrames.length >= 3 || node.failure != null,
          what: 'PONG for the PING',
        );
        expect(node.failure, isNull);
        expect(
          hex(node.clientFrames[2].raw),
          hex(
            await refTransportFrame(key: clientKey, counter: 2, plaintext: [6]),
          ),
        );
        expect(node.clientSingleByteCommands, [5, 7, 6]);

        // A frame under the keys of the OTHER ordering (salts swapped) is
        // not accepted: the connection drops, no PONG.
        final swappedServerKey = refHkdf(
          ikm: shared,
          salt: smaller,
          info: 'tcp-server',
          length: 32,
        );
        node.sendRaw(
          await refTransportFrame(
            key: swappedServerKey,
            counter: 1,
            plaintext: [5],
          ),
        );
        await eventually(() => peer.isDisconnected, what: 'disconnect');
        expect(node.clientFrames, hasLength(3));
      });
    }
  });
}
