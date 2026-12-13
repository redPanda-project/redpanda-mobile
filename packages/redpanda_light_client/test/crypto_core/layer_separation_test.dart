// Which layer's suite does each call site reach? (T189 / MS-CA phase 1)
//
// The standard root gives LINK, ONION and E2E the same adapter instances,
// so the golden and replay tests cannot see a call site that uses the wrong
// layer's suite. This test runs representative operations against a root
// whose layers record their uses separately (see
// `support/layer_recording.dart`) and asserts which layers were reached.
//
// One group per layer, plus one for the direct identities (mailbox auth,
// channel, rendezvous record, the client's rotation). Each case runs the
// operation and then compares `recorder.uses`, `recorder.operatingLayers`
// or `recorder.usesOf(layer)`.
import 'dart:io';
import 'dart:typed_data';

import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/crypto/channel_message.dart';
import 'package:redpanda_light_client/src/crypto/channel_rendezvous.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/group_crypto.dart';
import 'package:redpanda_light_client/src/crypto/message_crypto_v3.dart';
import 'package:redpanda_light_client/src/crypto/message_crypto_v4.dart';
import 'package:redpanda_light_client/src/crypto/oh_keypair.dart';
import 'package:redpanda_light_client/src/crypto/ratchet.dart';
import 'package:redpanda_light_client/src/crypto/rendezvous_manager.dart';
import 'package:redpanda_light_client/src/diagnostics/rp_diag.dart';
import 'package:redpanda_light_client/src/domain/channel.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';
import 'package:redpanda_light_client/src/domain/oh_descriptor.dart';
import 'package:redpanda_light_client/src/garlic/garlic_builder.dart';
import 'package:redpanda_light_client/src/models/connection_status.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';
import 'package:redpanda_light_client/src/security/gcm_framed_codec.dart';
import 'package:test/test.dart';

import '../golden/support/reference_node.dart';
import 'support/hex.dart';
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

  group('E2E', () {
    const channelId = 'layers-channel';
    final channelKey = Uint8List.fromList(List.filled(32, 0xC3));
    ChannelMessage message(String content) => ChannelMessage(
      messageId: Uint8List.fromList(List.filled(16, 4)),
      timestampMs: 1700000000000,
      content: content,
    );

    const e2eOperations = [
      'dh.generateKeyPair',
      'dh.agree',
      'kdf.extract',
      'kdf.expand',
      'aead.seal',
      'aead.open',
    ];

    test('the 1:1 ratchet (create, encrypt, decrypt with DH ratchet steps) '
        'uses the E2E suite only', () async {
      final alice = await RatchetSession.create(
        channelKey: channelKey,
        isChannelCreator: true,
      );
      final bob = await RatchetSession.create(
        channelKey: channelKey,
        isChannelCreator: false,
      );
      Future<void> send(RatchetSession from, RatchetSession to) async {
        final envelope = await from.encrypt(message('hi'), channelId);
        expect((await to.decrypt(envelope, channelId)).content, 'hi');
      }

      await send(alice, bob);
      await send(bob, alice); // DH ratchet step at alice
      await send(alice, bob); // DH ratchet step at bob

      expect(recorder.touchedLayers, {e2eLayer});
      expect(recorder.usesOf(e2eLayer), containsAll(e2eOperations));
    });

    test(
      'MessageCryptoV3 and MessageCryptoV4 use the E2E suite only',
      () async {
        final v3 = await MessageCryptoV3.encrypt(
          message('v3'),
          channelKey,
          channelId,
        );
        expect(
          (await MessageCryptoV3.decrypt(v3, channelKey, channelId)).content,
          'v3',
        );
        final messageKey = List.filled(32, 0xD4);
        final v4 = await MessageCryptoV4.seal(
          messageKey: messageKey,
          ratchetPublicKey: List.filled(32, 0xE5),
          previousChainLength: 0,
          chainCounter: 1,
          plaintext: [1, 2, 3],
          channelId: channelId,
        );
        MessageCryptoV4.parseHeader(v4);
        expect(
          await MessageCryptoV4.open(
            payload: v4,
            messageKey: messageKey,
            channelId: channelId,
          ),
          [1, 2, 3],
        );
        expect(MessageCryptoV4.headerLength, 41);
        expect(MessageCryptoV4.minPayloadLength, 69);

        expect(recorder.touchedLayers, {e2eLayer});
        expect(
          recorder.usesOf(e2eLayer),
          containsAll(['aead.seal', 'aead.open']),
        );
      },
    );

    test('a group envelope uses the E2E suite, and the signature scheme for '
        'the member signature', () async {
      final sender = await crypto.signatures.signer.generateKeyPair();
      final other = await crypto.signatures.signer.generateKeyPair();
      final members = [hex(sender.publicKey.bytes), hex(other.publicKey.bytes)];
      final secret = List.filled(32, 0xF6);
      final sending = GroupCryptoSession.empty('layers-group');
      final receiving = GroupCryptoSession.empty('layers-group');
      recorder.clear();

      await sending.installEpoch(1, secret, members);
      await receiving.installEpoch(1, secret, members);
      final envelope = await sending.encrypt(
        [1, 2, 3],
        myMemberIdHex: members.first,
        mySignSeed: sender.privateKey.bytes,
      );
      final result = await receiving.decrypt(envelope);
      expect(result.plaintext, [1, 2, 3]);
      expect(result.senderMemberIdHex, members.first);
      expect(GroupCryptoSession.envelopeOverhead, 161);

      expect(recorder.touchedLayers, {e2eLayer, signaturesLayer});
      expect(
        recorder.usesOf(e2eLayer),
        containsAll(['kdf.extract', 'kdf.expand', 'aead.seal', 'aead.open']),
      );
      expect(
        recorder.usesOf(signaturesLayer),
        containsAll(['signer.sign', 'verifier.verify']),
      );
      expect(recorder.operatingLayers, {e2eLayer, signaturesLayer});
    });

    test('a sealed box (seal, unseal) uses the E2E suite only', () async {
      final member = await crypto.e2e.dh.generateKeyPair();
      recorder.clear();

      final box = await GroupCryptoSession.seal(
        [7, 8, 9],
        memberX25519Pub: member.publicKey.bytes,
        groupId: 'layers-group',
      );
      expect(
        await GroupCryptoSession.unseal(
          box,
          myX25519Priv: member.privateKey.bytes,
          groupId: 'layers-group',
        ),
        [7, 8, 9],
      );

      expect(recorder.touchedLayers, {e2eLayer});
      expect(recorder.usesOf(e2eLayer), containsAll(e2eOperations));
    });
  });

  group('direct identities', () {
    final channelSecret = List<int>.generate(32, (i) => 0x5e + 7 * i & 0xff);
    const now = 1797000000000;
    OHDescriptor oh(int salt) => OHDescriptor(
      serverEndpoint: '10.1.2.3:59558',
      handleId: List.filled(20, salt),
      authPublicKey: List.filled(32, salt + 1),
    );
    RendezvousEntry entry({required bool isCreator}) => RendezvousEntry(
      participantId: ChannelRendezvous.participantId(
        channelSecret,
        isCreator: isCreator,
      ),
      name: isCreator ? 'Alice' : 'Bob',
      entryTs: now - 1000,
      ohs: [oh(isCreator ? 1 : 3)],
    );

    // What deriving `k_enc` records: the AEAD key length it asks for, then
    // the KDF.
    const kEncUses = [
      'e2e.aead.keyLength',
      'e2e.kdf.extract',
      'e2e.kdf.expand',
    ];
    // What deriving the channel auth seed records: the seed length of the
    // signature scheme, then the E2E KDF.
    const authSeedUses = [
      'signatures.signer.privateKeyLength',
      'e2e.kdf.extract',
      'e2e.kdf.expand',
    ];
    // The record's public export: the signing key from the signature
    // scheme, the node-style X25519 half from the ONION suite.
    const publicExportUses = [
      'signatures.signer.deriveKeyPair',
      'onion.dh.deriveKeyPair',
    ];

    test('mailbox auth (OHKeypair) uses the signature scheme only', () async {
      final generated = await OHKeypair.generate();
      expect(recorder.uses, ['signatures.signer.generateKeyPair']);

      recorder.clear();
      final restored = await OHKeypair.fromPrivateKeyBytes(
        generated.privateKeyBytes,
      );
      expect(recorder.uses, ['signatures.signer.deriveKeyPair']);
      expect(hex(restored.publicKeyBytes), hex(generated.publicKeyBytes));

      recorder.clear();
      final message = Uint8List.fromList([1, 2, 3]);
      final signature = await restored.sign(message);
      expect(recorder.uses, ['signatures.signer.sign']);

      recorder.clear();
      expect(await generated.verify(message, signature), isTrue);
      expect(await generated.verify(message, Uint8List(63)), isFalse);
      expect(recorder.uses, [
        'signatures.verifier.verify',
        'signatures.verifier.verify',
      ]);
    });

    test('Channel.fromSecret / generate: k_enc and the auth seed from the '
        'E2E KDF, the identity key pair from the signature scheme', () async {
      const channelUses = [
        ...kEncUses,
        ...authSeedUses,
        'signatures.signer.deriveKeyPair',
      ];
      final joined = await Channel.fromSecret(
        'layers',
        channelSecret,
        isCreator: false,
      );
      expect(recorder.uses, channelUses);

      recorder.clear();
      final created = await Channel.generate('layers');
      expect(recorder.uses, channelUses);

      // Channel id and participant ids are plain hashes: no suite at all.
      recorder.clear();
      expect(joined.id, hasLength(64));
      expect(created.ownParticipantId, hasLength(32));
      expect(joined.counterpartParticipantId, hasLength(32));
      expect(recorder.uses, isEmpty);
    });

    test('rendezvous derivations: auth seed and k_enc from the E2E KDF, the '
        'record signer from the signature scheme, its X25519 half from the '
        'ONION suite', () async {
      await ChannelRendezvous.authSeed(channelSecret);
      expect(recorder.uses, authSeedUses);

      recorder.clear();
      await ChannelRendezvous.kEnc(channelSecret);
      expect(recorder.uses, kEncUses);

      recorder.clear();
      ChannelRendezvous.recordSeed(channelSecret);
      ChannelRendezvous.participantId(channelSecret, isCreator: true);
      expect(recorder.uses, isEmpty, reason: 'plain hashes');

      recorder.clear();
      expect(
        await ChannelRendezvous.recordPublicExport(channelSecret),
        hasLength(64),
      );
      expect(recorder.uses, publicExportUses);

      recorder.clear();
      await ChannelRendezvous.rendezvousKademliaId(channelSecret, now);
      expect(recorder.uses, publicExportUses);

      recorder.clear();
      expect(ChannelRendezvous.plaintextLength, 996);
      expect(recorder.uses, ['e2e.aead.nonceLength', 'e2e.aead.tagLength']);
    });

    test('a rendezvous record is encrypted and decrypted with the E2E suite '
        'only', () async {
      final content = await ChannelRendezvous.encryptRecordContent(
        channelSecret,
        [entry(isCreator: true)],
      );
      expect(recorder.touchedLayers, {e2eLayer});
      expect(recorder.usesOf(e2eLayer), {
        'aead.nonceLength',
        'aead.tagLength',
        'aead.keyLength',
        'kdf.extract',
        'kdf.expand',
        'aead.seal',
      });

      recorder.clear();
      final entries = await ChannelRendezvous.decryptRecordContent(
        channelSecret,
        content,
      );
      expect(entries.single.name, 'Alice');
      expect(recorder.touchedLayers, {e2eLayer});
      expect(recorder.usesOf(e2eLayer), {
        'aead.nonceLength',
        'aead.tagLength',
        'aead.keyLength',
        'kdf.extract',
        'kdf.expand',
        'aead.open',
      });
    });

    test(
      'a rendezvous record is signed and verified with the signature '
      'scheme; ONION only for the X25519 half of the signer export',
      () async {
        final content = Uint8List(ChannelRendezvous.recordSizeBytes);
        recorder.clear();

        final record = await ChannelRendezvous.signContent(
          channelSecret,
          content,
          now,
        );
        expect(recorder.uses, [
          ...publicExportUses,
          'signatures.signer.privateKeyFromBytes',
          'signatures.signer.sign',
        ]);

        recorder.clear();
        expect(await ChannelRendezvous.verifyRecord(record), isTrue);
        expect(recorder.uses, [
          'signatures.signer.publicKeyLength',
          'onion.dh.publicKeyLength',
          'signatures.signer.signatureLength',
          'signatures.signer.publicKeyLength',
          'signatures.verifier.publicKeyFromBytes',
          'signatures.verifier.verify',
        ]);
        expect(recorder.operatingLayers, {signaturesLayer});
      },
    );

    test('RendezvousManager: publish and resolve reach E2E, the signature '
        'scheme and ONION (export half) — never LINK', () async {
      RendezvousManager manager({required bool isCreator}) =>
          RendezvousManager()..register(
            'c',
            channelSecret: channelSecret,
            isCreator: isCreator,
            ownName: isCreator ? 'Alice' : 'Bob',
          );
      final publisher = manager(isCreator: false)..setOwnOhs('c', [oh(3)]);
      expect(await publisher.buildSignedStore('c', now), isNotNull);
      expect(recorder.touchedLayers, {e2eLayer, signaturesLayer, onionLayer});
      expect(recorder.operatingLayers, {e2eLayer, signaturesLayer, onionLayer});
      expect(recorder.usesOf(onionLayer), {'dh.deriveKeyPair'});
      expect(recorder.usesOf(signaturesLayer), {
        'signer.deriveKeyPair',
        'signer.privateKeyFromBytes',
        'signer.sign',
      });
      expect(recorder.usesOf(e2eLayer), contains('aead.seal'));

      final record = await ChannelRendezvous.buildSignedRecord(channelSecret, [
        entry(isCreator: false),
      ], now);
      recorder.clear();
      final resolved = await manager(
        isCreator: true,
      ).applyResolvedRecordDetailed('c', record, now);
      expect(resolved?.counterpartOhs, hasLength(1));
      expect(recorder.touchedLayers, {e2eLayer, signaturesLayer, onionLayer});
      expect(recorder.usesOf(onionLayer), {
        'dh.publicKeyLength',
        'dh.deriveKeyPair',
      });
      expect(recorder.usesOf(signaturesLayer), {
        'signer.publicKeyLength',
        'signer.signatureLength',
        'verifier.publicKeyFromBytes',
        'verifier.verify',
        'signer.deriveKeyPair',
      });
      expect(recorder.usesOf(e2eLayer), contains('aead.open'));
    });

    test('rotateGroupKey: the admin signature from the signature scheme, the '
        'secret length, the box and the epoch from the E2E suite', () async {
      final admin = await crypto.signatures.signer.generateKeyPair();
      final other = await crypto.signatures.signer.generateKeyPair();
      final adminBox = await crypto.e2e.dh.generateKeyPair();
      final otherBox = await crypto.e2e.dh.generateKeyPair();
      final members = [
        GroupMemberInfo(
          memberIdHex: hex(admin.publicKey.bytes),
          displayName: 'Alice',
          x25519PubHex: hex(adminBox.publicKey.bytes),
          role: GroupMemberInfo.roleAdmin,
        ),
        GroupMemberInfo(
          memberIdHex: hex(other.publicKey.bytes),
          displayName: 'Bob',
          x25519PubHex: hex(otherBox.publicKey.bytes),
          role: GroupMemberInfo.roleMember,
        ),
      ];
      final keys = await KeyPair.generate();
      final client = RedPandaLightClient(
        selfNodeId: NodeId.fromPublicKey(keys),
        selfKeys: keys,
        seeds: const [],
        socketFactory: (h, p) async => throw const SocketException('offline'),
        lookup: (host) async => const <InternetAddress>[],
      );
      addTearDown(client.disconnect);
      const groupId = 'layers-rotation';
      client.registerGroup(
        GroupRegistration(
          groupId: groupId,
          label: 'Layers',
          isAdmin: true,
          myMemberIdHex: members.first.memberIdHex,
          mySignSeed: admin.privateKey.bytes,
          myX25519Priv: adminBox.privateKey.bytes,
          keyEpoch: 0,
          members: members,
        ),
      );
      recorder.clear();

      // Offline: the rotation is installed, the box stays pending.
      await expectLater(
        client.rotateGroupKey(groupId, members: members),
        throwsA(anything),
      );

      expect(recorder.touchedLayers, {e2eLayer, signaturesLayer});
      expect(recorder.uses.sublist(0, 3), [
        'e2e.kdf.hashLength', // GroupCryptoSession.secretLength
        'signatures.signer.privateKeyFromBytes',
        'signatures.signer.sign',
      ]);
      expect(recorder.usesOf(signaturesLayer), {
        'signer.privateKeyFromBytes',
        'signer.sign',
      });
      expect(
        recorder.usesOf(e2eLayer),
        containsAll([
          'dh.generateKeyPair',
          'dh.agree',
          'aead.seal',
          'kdf.extract',
          'kdf.expand',
        ]),
      );
      expect(GroupCryptoSession.secretLength, 32);
    });

    test('RpDiag.hash16 is a plain hash: no suite', () {
      expect(RpDiag.hash16(const []), 'e3b0c44298fc1c14');
      expect(recorder.uses, isEmpty);
    });
  });
}
