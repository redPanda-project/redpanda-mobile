// Which layer's suite does each call site reach? (T189 / MS-CA phase 1)
//
// The standard root gives LINK, ONION and E2E the same adapter instances,
// so the golden and replay tests cannot see a call site that uses the wrong
// layer's suite. This test runs representative operations against a root
// whose layers record their uses separately (see
// `support/layer_recording.dart`) and asserts which layers were reached.
//
// One group per layer. A later step appends its group (E2E, direct
// identities) and uses `recorder` the same way: run the operation, then
// compare `recorder.operatingLayers` / `recorder.usesOf(layer)`.
import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/garlic/garlic_builder.dart';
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
  late LayerRecorder recorder;

  setUp(() {
    recorder = LayerRecorder();
    overrideCryptoForTesting(
      layerRecordingRoot(recorder, random: SeededRandomSource(1)),
    );
  });
  tearDown(resetCryptoForTesting);

  test('the recording root tells the layers apart', () async {
    await crypto.link.dh.generateKeyPair();
    expect(recorder.uses, ['link.dh.generateKeyPair']);
    recorder.clear();
    await crypto.onion.aead.seal(List.filled(32, 1), List.filled(12, 2), [
      3,
    ], const []);
    crypto.e2e.kdf.hashLength;
    await crypto.signatures.signer.generateKeyPair();
    expect(recorder.uses, [
      'onion.aead.seal',
      'e2e.kdf.hashLength',
      'signatures.signer.generateKeyPair',
    ]);
    expect(recorder.operatingLayers, {onionLayer, signaturesLayer});
    expect(recorder.touchedLayers, {onionLayer, e2eLayer, signaturesLayer});
  });

  group('node identity', () {
    test('KeyPair.generate: the signing key comes from the signature scheme, '
        'the encryption key (garlic hop key) from the ONION suite', () async {
      final keys = await KeyPair.generate();
      expect(recorder.uses, [
        'signatures.signer.generateKeyPair',
        'onion.dh.generateKeyPair',
      ]);

      recorder.clear();
      expect(keys.publicKeyBytes, hasLength(64));
      expect(KeyPair.publicKeyLength, 64);
      NodeId.fromPublicKeyBytes(keys.publicKeyBytes);
      // The export is split by the signature and the ONION key length; LINK
      // and E2E have no part in it.
      expect(recorder.touchedLayers, {signaturesLayer, onionLayer});
      expect(recorder.usesOf(onionLayer), {'dh.publicKeyLength'});
    });
  });

  group('LINK', () {
    test('the v23 handshake draws its ephemeral key and derives its frame '
        'keys with the LINK suite only', () async {
      final node = await ReferenceNode.create();
      final keys = await KeyPair.generate();
      final peer = ActivePeer(
        address: 'layers:23',
        selfNodeId: NodeId.fromPublicKey(keys),
        selfKeys: keys,
        socketFactory: (h, p) async => node,
        onStatusChange: (ConnectionStatus _) {},
        onDisconnect: () {},
      );
      addTearDown(peer.disconnect);
      recorder.clear();

      await peer.connect();
      await node.keysReady.future.timeout(const Duration(seconds: 10));
      await eventually(
        () => node.clientFrames.isNotEmpty || node.failure != null,
        what: 'first encrypted client frame',
      );
      expect(node.failure, isNull);

      expect(recorder.operatingLayers, {linkLayer});
      expect(
        recorder.usesOf(linkLayer),
        containsAll([
          'dh.generateKeyPair',
          'dh.agree',
          'kdf.extract',
          'kdf.expand',
          'aead.seal',
        ]),
      );
      // The peer's 64-byte export is cut with the ONION key length (its
      // second half is the garlic hop key); nothing else of ONION is used.
      expect(recorder.usesOf(onionLayer), {'dh.publicKeyLength'});
      expect(recorder.usesOf(e2eLayer), isEmpty);
    });

    test('GcmFramedCodec: frames are sealed and opened with the LINK suite '
        'only', () async {
      final a = Uint8List.fromList(List.filled(32, 0xA1));
      final b = Uint8List.fromList(List.filled(32, 0xB2));
      final sender = GcmFramedCodec(sendKey: a, receiveKey: b);
      final receiver = GcmFramedCodec(sendKey: b, receiveKey: a);
      final frame = await sender.encrypt([1, 2, 3]);
      expect(await receiver.decrypt(frame), [1, 2, 3]);
      GcmFramedCodec.nonceFromCounter(7);
      await GcmFramedCodec.deriveForInitiator(
        sharedSecret: List.filled(32, 5),
        ourVerifyKey: List.filled(32, 6),
        theirVerifyKey: List.filled(32, 7),
      );

      expect(recorder.touchedLayers, {linkLayer});
      expect(
        recorder.usesOf(linkLayer),
        containsAll(['aead.seal', 'aead.open', 'kdf.extract', 'kdf.expand']),
      );
    });
  });

  group('ONION', () {
    test('a garlic packet is built with the ONION suite only', () async {
      final hops = [
        for (var i = 0; i < 3; i++)
          GarlicHop(
            nodeId: List.filled(GarlicHop.nodeIdLength, i + 1),
            encryptionPublicKey:
                (await crypto.onion.dh.generateKeyPair()).publicKey.bytes,
          ),
      ];
      recorder.clear();

      await GarlicBuilder.build(
        hops: hops,
        ohId: List.filled(GarlicHop.nodeIdLength, 9),
        payload: [1, 2, 3],
      );

      expect(recorder.touchedLayers, {onionLayer});
      expect(
        recorder.usesOf(onionLayer),
        containsAll([
          'dh.generateKeyPair',
          'dh.agree',
          'kdf.extract',
          'kdf.expand',
          'aead.seal',
        ]),
      );
    });

    test('GarlicHop validates its key against the ONION suite', () {
      GarlicHop(
        nodeId: List.filled(GarlicHop.nodeIdLength, 1),
        encryptionPublicKey: List.filled(32, 2),
      );
      expect(recorder.uses, ['onion.dh.publicKeyLength']);
    });
  });
}
