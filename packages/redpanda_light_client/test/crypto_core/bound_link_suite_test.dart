// One key exchange, one LINK suite (T189 / MS-CA round 1, 3-2;
// r1-review0304 F1, F2).
//
// `GcmFramedCodec` binds its AEAD when it is built, and `ActivePeer` takes
// the whole LINK suite once, when it is built. Switching the isolate-global
// root afterwards must not move any LINK operation of that codec or that
// connection to the new root: the length of the peer's ephemeral key, our
// ephemeral key pair, the agreement, the KDF and the frame AEAD all stay on
// the root the peer was built under. Each test records two roots, A (built
// under) and B (switched to), and asserts B saw no LINK use.
import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/models/connection_status.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';
import 'package:redpanda_light_client/src/security/gcm_framed_codec.dart';
import 'package:test/test.dart';

import '../golden/support/reference_node.dart';
import 'support/layer_recording.dart';
import 'support/test_random_sources.dart';

void main() {
  late LayerRecorder a;
  late LayerRecorder b;

  void switchToB() => overrideCryptoForTesting(
    layerRecordingRoot(b, random: SeededRandomSource(2)),
  );

  setUp(() {
    a = LayerRecorder();
    b = LayerRecorder();
    overrideCryptoForTesting(
      layerRecordingRoot(a, random: SeededRandomSource(1)),
    );
  });
  tearDown(resetCryptoForTesting);

  test('GcmFramedCodec keeps the AEAD it was built with: encrypt, decrypt '
      'and the frame-length check', () async {
    final k1 = Uint8List.fromList(List.filled(32, 0xA1));
    final k2 = Uint8List.fromList(List.filled(32, 0xB2));
    final sender = GcmFramedCodec(sendKey: k1, receiveKey: k2);
    final receiver = GcmFramedCodec(sendKey: k2, receiveKey: k1);
    final derived = await GcmFramedCodec.deriveForInitiator(
      sharedSecret: List.filled(32, 5),
      ourVerifyKey: List.filled(32, 6),
      theirVerifyKey: List.filled(32, 7),
    );
    a.clear();
    switchToB();

    final frame = await sender.encrypt([1, 2, 3]);
    expect(await receiver.decrypt(frame), [1, 2, 3]);
    await derived.encrypt([4]);
    await expectLater(
      GcmFramedCodec(sendKey: k1, receiveKey: k2).decrypt([0, 0, 0, 1]),
      throwsFormatException,
    );
    b.clear(); // the codec built under B above may use B
    await expectLater(receiver.decrypt([0, 0, 0, 1]), throwsFormatException);

    expect(b.uses, isEmpty);
    expect(a.usesOf(linkLayer), containsAll(['aead.seal', 'aead.open']));
  });

  test('deriveForInitiator uses the AEAD and KDF it is given', () async {
    final link = crypto.link;
    switchToB();
    final codec = await GcmFramedCodec.deriveForInitiator(
      sharedSecret: List.filled(32, 5),
      ourVerifyKey: List.filled(32, 6),
      theirVerifyKey: List.filled(32, 7),
      aead: link.aead,
      kdf: link.kdf,
    );
    await codec.encrypt([1]);
    expect(b.uses, isEmpty);
    expect(
      a.usesOf(linkLayer),
      containsAll(['kdf.extract', 'kdf.expand', 'aead.keyLength', 'aead.seal']),
    );
  });

  // The whole v23 key exchange against the reference node. The switch of
  // the global root from A to B comes right after the peer is built
  // (before any LINK use), or right after our ephemeral key pair is drawn.
  for (final switchAfterGenerate in [false, true]) {
    test('ActivePeer runs its whole key exchange on the LINK suite it was '
        'built with (switch ${switchAfterGenerate ? 'after the ephemeral key '
                  'pair is drawn' : 'before connect'})', () async {
      final node = await ReferenceNode.create();
      final keys = await KeyPair.generate();
      final peer = ActivePeer(
        protocol24: false,
        address: 'bound:23',
        selfNodeId: NodeId.fromPublicKey(keys),
        selfKeys: keys,
        socketFactory: (h, p) async => node,
        onStatusChange: (ConnectionStatus _) {},
        onDisconnect: () {},
      );
      addTearDown(peer.disconnect);
      a.clear();
      if (!switchAfterGenerate) switchToB();

      await peer.connect();
      if (switchAfterGenerate) {
        await eventually(
          () => a.uses.contains('link.dh.generateKeyPair'),
          what: 'ephemeral key pair',
        );
        switchToB();
      }
      await node.keysReady.future.timeout(const Duration(seconds: 10));
      await eventually(
        () => node.clientFrames.isNotEmpty || node.failure != null,
        what: 'first encrypted client frame',
      );
      // The node's initial PING is opened by the client's codec.
      await eventually(
        () =>
            a.uses.contains('link.aead.open') ||
            b.uses.contains('link.aead.open') ||
            node.failure != null,
        what: 'node PING opened',
      );
      expect(node.failure, isNull);

      expect(b.usesOf(linkLayer), isEmpty, reason: 'B: ${b.uses}');
      expect(
        a.usesOf(linkLayer),
        containsAll([
          'dh.publicKeyLength', // ACTIVATE_ENCRYPTION payload length
          'dh.generateKeyPair',
          'dh.publicKeyFromBytes',
          'dh.agree',
          'kdf.extract',
          'kdf.expand',
          'aead.keyLength',
          'aead.seal',
          'aead.open',
        ]),
        reason: 'A: ${a.uses}',
      );
    });
  }
}
