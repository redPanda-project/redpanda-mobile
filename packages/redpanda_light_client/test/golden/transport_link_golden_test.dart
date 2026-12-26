// Golden tests, format (a): transport (LINK), protocol 23 — T189 / MS-CA
// phase 1. See test/golden/README.md. These tests must stay unchanged and
// green while the light client's cryptography moves behind ports.
import 'dart:typed_data';

import 'package:redpanda_light_client/src/models/connection_status.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';
import 'package:redpanda_light_client/src/security/gcm_framed_codec.dart';
import 'package:test/test.dart';

import 'support/golden_file.dart';
import 'support/randomness.dart';
import 'support/reference_crypto.dart';
import 'support/reference_node.dart';

void main() {
  final golden = GoldenFile('transport_link');
  tearDownAll(golden.saveIfRecording);

  // Fixed inputs. `lowKey` sorts before `highKey` (unsigned, lexicographic).
  final sharedSecret = pattern(32, 0x10, 7);
  final lowKey = unhex(
    '00ff0102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e',
  );
  final highKey = unhex(
    '80000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e',
  );
  final ping = <int>[5];
  final command = cat([
    [150],
    u32(6),
    'golden'.codeUnits,
  ]);

  group('key derivation and frames (GcmFramedCodec)', () {
    for (final ourIsLow in [true, false]) {
      final label = ourIsLow ? 'ourKeyIsMin' : 'ourKeyIsMax';
      final ours = ourIsLow ? lowKey : highKey;
      final theirs = ourIsLow ? highKey : lowKey;

      test('fixed: client → node frames are byte-exact ($label)', () async {
        final codec = await GcmFramedCodec.deriveForInitiator(
          sharedSecret: sharedSecret,
          ourVerifyKey: ours,
          theirVerifyKey: theirs,
        );
        final frame0 = await codec.encrypt(ping);
        final frame1 = await codec.encrypt(command);
        final frame2 = await codec.encrypt(const <int>[]);

        // Independent reference: client key = HKDF(shared, salt = the
        // SMALLER verify key, "tcp-client"), counter nonce, empty AAD.
        final keys = refTransportKeys(
          sharedSecret: sharedSecret,
          verifyKeyA: ours,
          verifyKeyB: theirs,
        );
        expect(
          hex(keys.clientKey),
          hex(
            refHkdf(
              ikm: sharedSecret,
              salt: lowKey,
              info: 'tcp-client',
              length: 32,
            ),
          ),
        );
        expect(
          hex(frame0),
          hex(
            await refTransportFrame(
              key: keys.clientKey,
              counter: 0,
              plaintext: ping,
            ),
          ),
        );
        expect(
          hex(frame1),
          hex(
            await refTransportFrame(
              key: keys.clientKey,
              counter: 1,
              plaintext: command,
            ),
          ),
        );
        expect(
          hex(frame2),
          hex(
            await refTransportFrame(
              key: keys.clientKey,
              counter: 2,
              plaintext: const [],
            ),
          ),
        );

        // Layout of the first frame, spelled out.
        expect(frame0.length, 4 + 12 + 1 + 16);
        expect(frame0.sublist(0, 4), [0, 0, 0, 29]);
        expect(frame0.sublist(4, 16), List<int>.filled(12, 0));
        expect(frame1.sublist(4, 16), [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1]);

        // Frozen expectation (bytes of `main` = 4f7f329).
        golden.pin('$label.clientKey', hex(keys.clientKey));
        golden.pin('$label.serverKey', hex(keys.serverKey));
        golden.pin('$label.clientFrame0', hex(frame0));
        golden.pin('$label.clientFrame1', hex(frame1));
        golden.pin('$label.clientFrame2.empty', hex(frame2));
      });

      test(
        'frozen: node → client frames open to the plaintext ($label)',
        () async {
          final keys = refTransportKeys(
            sharedSecret: sharedSecret,
            verifyKeyA: ours,
            verifyKeyB: theirs,
          );
          expect(
            hex(keys.serverKey),
            hex(
              refHkdf(
                ikm: sharedSecret,
                salt: highKey,
                info: 'tcp-server',
                length: 32,
              ),
            ),
          );
          // Built by the reference, stored as fixture: the code must open the
          // stored bytes.
          final serverFrame0 = unhex(
            await golden.frozen<String>(
              '$label.serverFrame0',
              () async => hex(
                await refTransportFrame(
                  key: keys.serverKey,
                  counter: 0,
                  plaintext: ping,
                ),
              ),
            ),
          );
          final serverFrame1 = unhex(
            await golden.frozen<String>(
              '$label.serverFrame1',
              () async => hex(
                await refTransportFrame(
                  key: keys.serverKey,
                  counter: 1,
                  plaintext: command,
                ),
              ),
            ),
          );

          final codec = await GcmFramedCodec.deriveForInitiator(
            sharedSecret: sharedSecret,
            ourVerifyKey: ours,
            theirVerifyKey: theirs,
          );
          // Split across reads: a partial frame yields nothing yet.
          expect(await codec.decrypt(serverFrame0.sublist(0, 10)), isEmpty);
          expect(await codec.decrypt(serverFrame0.sublist(10)), ping);
          expect(await codec.decrypt(serverFrame1), command);

          // A frame under the client key (wrong direction) is refused.
          final wrongDirection = await GcmFramedCodec.deriveForInitiator(
            sharedSecret: sharedSecret,
            ourVerifyKey: ours,
            theirVerifyKey: theirs,
          );
          final clientFrame = await refTransportFrame(
            key: keys.clientKey,
            counter: 0,
            plaintext: ping,
          );
          await expectLater(
            wrongDirection.decrypt(clientFrame),
            throwsA(anything),
          );
        },
      );
    }

    test('fixed: a replayed or reordered frame is refused', () async {
      final keys = refTransportKeys(
        sharedSecret: sharedSecret,
        verifyKeyA: lowKey,
        verifyKeyB: highKey,
      );
      final frame0 = await refTransportFrame(
        key: keys.serverKey,
        counter: 0,
        plaintext: ping,
      );
      final frame1 = await refTransportFrame(
        key: keys.serverKey,
        counter: 1,
        plaintext: ping,
      );

      final replay = await GcmFramedCodec.deriveForInitiator(
        sharedSecret: sharedSecret,
        ourVerifyKey: lowKey,
        theirVerifyKey: highKey,
      );
      expect(await replay.decrypt(frame0), ping);
      await expectLater(replay.decrypt(frame0), throwsA(anything));

      final reorder = await GcmFramedCodec.deriveForInitiator(
        sharedSecret: sharedSecret,
        ourVerifyKey: lowKey,
        theirVerifyKey: highKey,
      );
      await expectLater(reorder.decrypt(frame1), throwsA(anything));
    });

    test(
      'fixed: a write above 32 KiB is split into counter-ordered frames',
      () async {
        final big = pattern(GcmFramedCodec.maxPlaintextPerFrame + 5, 3, 13);
        final codec = await GcmFramedCodec.deriveForInitiator(
          sharedSecret: sharedSecret,
          ourVerifyKey: lowKey,
          theirVerifyKey: highKey,
        );
        final wire = await codec.encrypt(big);
        final keys = refTransportKeys(
          sharedSecret: sharedSecret,
          verifyKeyA: lowKey,
          verifyKeyB: highKey,
        );
        final expected = cat([
          await refTransportFrame(
            key: keys.clientKey,
            counter: 0,
            plaintext: big.sublist(0, 32 * 1024),
          ),
          await refTransportFrame(
            key: keys.clientKey,
            counter: 1,
            plaintext: big.sublist(32 * 1024),
          ),
        ]);
        expect(hex(refSha256(wire)), hex(refSha256(expected)));
        expect(wire.length, (4 + 12 + 32 * 1024 + 16) + (4 + 12 + 5 + 16));
        golden.pin('split.sha256', hex(refSha256(wire)));
      },
    );

    test('fixed: counter nonce layout', () {
      golden.pin(
        'nonceFromCounter.0x0102030405',
        hex(GcmFramedCodec.nonceFromCounter(0x0102030405)),
      );
      expect(
        hex(GcmFramedCodec.nonceFromCounter(0x0102030405)),
        '000000000000000102030405',
      );
    });
  });

  group('handshake against a node with fixed keys (ActivePeer)', () {
    Future<(ActivePeer, ReferenceNode, KeyPair, List<ConnectionStatus>)>
    connect({bool sendInitialPing = true}) async {
      final node = await ReferenceNode.create();
      node.sendInitialPing = sendInitialPing;
      final keys = await KeyPair.generate();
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
      return (peer, node, keys, statuses);
    }

    test('fixed: the node keys of this test are the pinned ones', () async {
      final node = await ReferenceNode.create();
      golden.pin('node.publicExport', hex(node.publicExport));
      golden.pin('node.nodeId', hex(node.nodeId));
      golden.pin('node.ephemeralPublic', hex(node.ephemeralPublic));
    });

    test(
      'reference: the client stream is exactly what the reference derives',
      () async {
        final (peer, node, keys, statuses) = await connect();
        await node.keysReady.future.timeout(const Duration(seconds: 10));
        // PING, peer-list request, and the PONG answering the node's PING.
        await eventually(
          () => node.clientFrames.length >= 3 || node.failure != null,
          what: 'three encrypted client frames',
        );
        expect(node.failure, isNull);
        expect(peer.isEncryptionActive, isTrue);
        expect(statuses, contains(ConnectionStatus.connected));

        // Plaintext part: hello and public export.
        final hello = node.clientHello!;
        expect(hello.sublist(0, 4), 'k3gV'.codeUnits);
        expect(hello[4], 23, reason: 'protocol version');
        expect(hello[5], 160, reason: 'light client marker');
        expect(
          hex(hello.sublist(6, 26)),
          hex(refSha256(keys.verifyKeyBytes).sublist(0, 20)),
          reason: 'node id = SHA-256(verify key)[0..20]',
        );
        expect(hello.sublist(26, 30), [0, 0, 0, 0]);
        expect(hex(node.clientExport!), hex(keys.publicKeyBytes));
        expect(
          hex(node.clientExport!.sublist(0, 32)),
          hex(keys.verifyKeyBytes),
        );
        expect(node.clientEphemeral, hasLength(32));

        // The reference derived both keys from the client's ephemeral public
        // key and the fixed node ephemeral private key; with them the exact
        // bytes of the client's frames are known in advance.
        final expected = cat([
          await refTransportFrame(
            key: node.clientKey!,
            counter: 0,
            plaintext: [5],
          ),
          await refTransportFrame(
            key: node.clientKey!,
            counter: 1,
            plaintext: [7],
          ),
          await refTransportFrame(
            key: node.clientKey!,
            counter: 2,
            plaintext: [6],
          ),
        ]);
        expect(hex(node.clientCipherStream.toBytes()), hex(expected));
        expect(node.clientFrames[0].plaintext, [
          5,
        ], reason: 'first frame: PING');
        expect(node.clientFrames[0].raw.sublist(0, 4), [0, 0, 0, 29]);
        expect(
          node.clientFrames[0].raw.sublist(4, 16),
          List<int>.filled(12, 0),
        );
        expect(node.clientSingleByteCommands, [5, 7, 6]);

        // A second reference-encrypted node frame is accepted as well.
        await node.sendEncrypted([5]);
        await eventually(
          () => node.clientFrames.length >= 4 || node.failure != null,
          what: 'PONG for the second PING',
        );
        expect(node.failure, isNull);
        expect(
          hex(node.clientFrames[3].raw),
          hex(
            await refTransportFrame(
              key: node.clientKey!,
              counter: 3,
              plaintext: [6],
            ),
          ),
        );
      },
    );

    test(
      'reference: a node frame under the wrong key drops the connection',
      () async {
        final (peer, node, _, _) = await connect(sendInitialPing: false);
        await node.keysReady.future.timeout(const Duration(seconds: 10));
        await eventually(
          () => node.clientFrames.length >= 2 || node.failure != null,
          what: 'PING and peer-list request',
        );
        expect(node.failure, isNull);
        expect(peer.isEncryptionActive, isTrue);

        // The node → client direction uses the SERVER key; a frame sealed with
        // the client key must not be accepted.
        node.sendRaw(
          await refTransportFrame(
            key: node.clientKey!,
            counter: 0,
            plaintext: [5],
          ),
        );
        await eventually(() => peer.isDisconnected, what: 'disconnect');
        expect(node.clientFrames, hasLength(2), reason: 'no PONG was sent');
      },
    );
  });

  test('fixed: NodeId.fromVerifyKey', () {
    final verifyKey = pattern(32, 0x55, 9);
    final id = NodeId.fromVerifyKey(verifyKey);
    expect(hex(id.bytes), hex(refSha256(verifyKey).sublist(0, 20)));
    expect(id.toHex(), hex(id.bytes));
    golden.pin('nodeId.fromVerifyKey', id.toHex());
    final export = Uint8List.fromList([...verifyKey, ...pattern(32, 1)]);
    expect(NodeId.fromPublicKeyBytes(export).toHex(), id.toHex());
  });

  // The handshake test above derives the keys from whatever ephemeral key
  // the client sent, and no test above looks at the private half of an
  // identity. These pin that the keys are fresh, independent draws
  // (false-failure bounds in support/randomness.dart).
  group('randomness of identities, node ids and ephemeral keys', () {
    test('random: KeyPair.generate draws two independent keys and keeps '
        'them as drawn', () async {
      final identities = [
        for (var i = 0; i < 16; i++) await KeyPair.generate(),
      ];
      final seeds = <Uint8List>[];
      final x25519Privates = <Uint8List>[];
      for (final keys in identities) {
        final private = privateHalvesOf(keys);
        seeds.add(private.signSeed);
        x25519Privates.add(private.x25519Private);
        final export = keys.publicKeyBytes;
        expect(export, hasLength(64));
        expect(hex(export.sublist(0, 32)), hex(keys.verifyKeyBytes));
        // Each public half belongs to its own private half …
        expect(
          hex(export.sublist(0, 32)),
          hex(await refEd25519Public(private.signSeed)),
        );
        expect(
          hex(export.sublist(32)),
          hex(await refX25519Public(private.x25519Private)),
        );
        // … and the X25519 key is not derived from the Ed25519 seed (key
        // separation): neither the same bytes nor the key those bytes give.
        expect(
          hex(export.sublist(32)),
          isNot(hex(await refX25519Public(private.signSeed))),
          reason: 'X25519 key derived from the Ed25519 seed',
        );
        expectNotFiller(private.signSeed, what: 'Ed25519 seed');
        expectNotFiller(private.x25519Private, what: 'X25519 private key');
      }
      expectAllDistinct([
        ...seeds,
        ...x25519Privates,
      ], what: 'seeds and X25519 private keys of 16 identities');
      expectAllDistinct([
        for (final keys in identities) keys.publicKeyBytes.sublist(32),
      ], what: 'X25519 public keys of 16 identities');
      // The 32 drawn bytes ARE the private key; nothing clamps them first.
      expectStoredAsDrawn(x25519Privates, what: 'identity X25519 keys');
    });

    test('random: NodeId.random draws 20 bytes per call', () {
      final ids = [for (var i = 0; i < 3; i++) NodeId.random().bytes];
      expectAllDistinct(ids, what: 'random node ids');
      for (final id in ids) {
        expect(id, hasLength(20));
        expectNotFiller(id, what: 'random node id');
      }
    });

    test('random: every connection has its own ephemeral key', () async {
      final ephemerals = <Uint8List>[];
      final identityKeys = <Uint8List>[];
      for (var i = 0; i < 2; i++) {
        final node = await ReferenceNode.create();
        final keys = await KeyPair.generate();
        final peer = ActivePeer(
          protocol24: false,
          address: 'golden:23',
          selfNodeId: NodeId.fromPublicKey(keys),
          selfKeys: keys,
          socketFactory: (h, p) async => node,
          onStatusChange: (ConnectionStatus _) {},
          onDisconnect: () {},
        );
        await peer.connect();
        addTearDown(peer.disconnect);
        await node.keysReady.future.timeout(const Duration(seconds: 10));
        expect(node.failure, isNull);
        ephemerals.add(node.clientEphemeral!);
        identityKeys.add(keys.publicKeyBytes.sublist(32));
        // The same identity again: the ephemeral key is still a new one.
        final node2 = await ReferenceNode.create();
        final peer2 = ActivePeer(
          protocol24: false,
          address: 'golden:23',
          selfNodeId: NodeId.fromPublicKey(keys),
          selfKeys: keys,
          socketFactory: (h, p) async => node2,
          onStatusChange: (ConnectionStatus _) {},
          onDisconnect: () {},
        );
        await peer2.connect();
        addTearDown(peer2.disconnect);
        await node2.keysReady.future.timeout(const Duration(seconds: 10));
        expect(node2.failure, isNull);
        ephemerals.add(node2.clientEphemeral!);
      }
      // Pairwise distinct, and never the identity's long-term X25519 key.
      expectAllDistinct([
        ...ephemerals,
        ...identityKeys,
      ], what: 'ephemeral keys of the key exchange');
    });
  });
}
