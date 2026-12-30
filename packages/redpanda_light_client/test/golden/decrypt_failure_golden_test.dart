// Golden tests of the error contract around decryption — T189 / MS-CA
// phase 1. See test/golden/README.md. These tests must stay unchanged and
// green while the light client's cryptography moves behind ports.
//
// Two levels:
//
// - every format's open function reports a tag that does not verify in the
//   same way (support/auth_failure.dart) — the other golden files only say
//   `throwsA(anything)` at those places;
// - `RedPandaLightClient` drops a mail item it cannot decrypt and goes on
//   with the rest of the fetched batch. Its group paths catch the
//   authentication failure by type, so an adapter that lets another error
//   through would abort the batch there.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart';
import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/crypto/channel_message.dart';
import 'package:redpanda_light_client/src/crypto/channel_rendezvous.dart';
import 'package:redpanda_light_client/src/crypto/group_control.dart';
import 'package:redpanda_light_client/src/crypto/group_crypto.dart';
import 'package:redpanda_light_client/src/crypto/message_crypto_v3.dart';
import 'package:redpanda_light_client/src/crypto/message_crypto_v4.dart';
import 'package:redpanda_light_client/src/crypto/oh_keypair.dart';
import 'package:redpanda_light_client/src/crypto/ratchet.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:redpanda_light_client/src/generated/outbound.pb.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import 'package:redpanda_light_client/src/security/gcm_framed_codec.dart';
import 'package:test/test.dart';

import 'support/auth_failure.dart';
import 'support/reference_crypto.dart';
import 'support/reference_group.dart';
import 'support/reference_node.dart';

void main() {
  const groupId =
      '4b1d9f3c2b1a0d4e5f60718293a4b5c6d7e8f9a0b1c2d3e4f5061728394a5b6c';
  const channelId =
      '5d0c1f0e9a7b6c5d4e3f2a1b0c9d8e7f6a5b4c3d2e1f0a9b8c7d6e5f4a3b2c1d';
  final channelKey = pattern(32, 0x42, 3);
  final secret1 = pattern(32, 0x61, 7);
  final secret2 = pattern(32, 0x1d, 11);
  final aliceSeed = pattern(32, 0x01, 3); // admin
  final aliceX25519Private = pattern(32, 0x57, 13);
  final bobSeed = pattern(32, 0x02, 5);
  final bobX25519Private = pattern(32, 0x58, 13);
  final foreignX25519Private = pattern(32, 0x59, 13);
  final bobOhId = pattern(20, 0x3c, 7);

  late Uint8List alice;
  late Uint8List bob;
  late Uint8List bobX25519Public;
  late List<GroupMemberInfo> members;
  setUpAll(() async {
    alice = await refEd25519Public(aliceSeed);
    bob = await refEd25519Public(bobSeed);
    bobX25519Public = await refX25519Public(bobX25519Private);
    members = [
      GroupMemberInfo(
        memberIdHex: hex(alice),
        displayName: 'Alice',
        x25519PubHex: hex(await refX25519Public(aliceX25519Private)),
        role: GroupMemberInfo.roleAdmin,
      ),
      GroupMemberInfo(
        memberIdHex: hex(bob),
        displayName: 'Bob',
        ohId: bobOhId,
        ohEndpoint: 'golden:23',
        x25519PubHex: hex(bobX25519Public),
        role: GroupMemberInfo.roleMember,
      ),
    ];
  });

  ChannelMessage message(int index, String content) => ChannelMessage(
    messageId: pattern(16, 0x30 + index, 5),
    timestampMs: 1797000000000 + index,
    content: content,
  );

  /// The persisted group state right after installing [epoch] from [secret]
  /// for alice and bob.
  String groupState(int epoch, List<int> secret) {
    String chain(Uint8List member) =>
        '"${hex(member)}":{"ck":"${hex(refChainSeed(secret, member))}",'
        '"n":0,"skipped":[]}';
    return '{"v":1,"epoch":$epoch,"ko":"${hex(refOuterKey(secret))}",'
        '"chains":{${chain(alice)},${chain(bob)}},"archive":{}}';
  }

  /// A v5 envelope of alice, every random input fixed.
  Future<Uint8List> aliceEnvelope({
    required int epoch,
    required List<int> secret,
    required int counter,
    required List<int> plaintext,
    int nonceStart = 0x80,
  }) => refGroupEnvelope(
    groupId: groupId,
    epoch: epoch,
    secret: secret,
    memberSeed: aliceSeed,
    counter: counter,
    innerNonce: pattern(12, nonceStart, 3),
    outerNonce: pattern(12, nonceStart + 1, 5),
    plaintext: plaintext,
  );

  /// A v5 envelope of alice whose outer layer and sender signature are valid
  /// but whose inner ciphertext was sealed under a wrong message key.
  Future<Uint8List> envelopeWithBrokenInnerTag({
    required List<int> secret,
    required int counter,
    required List<int> plaintext,
  }) async {
    final innerNonce = pattern(12, 0x90, 3);
    final outerNonce = pattern(12, 0x91, 5);
    final aad = refInnerAad(groupId, 1, alice, counter);
    final innerCt = await refGcmSeal(
      key: pattern(32, 0xee, 1),
      nonce: innerNonce,
      plaintext: plaintext,
      aad: aad,
    );
    final signature = await refEd25519Sign(
      aliceSeed,
      cat([aad, innerNonce, innerCt]),
    );
    return cat([
      [0x05],
      u32(1),
      outerNonce,
      await refGcmSeal(
        key: refOuterKey(secret),
        nonce: outerNonce,
        plaintext: cat([alice, u32(counter), innerNonce, innerCt, signature]),
        aad: utf8.encode(groupId),
      ),
    ]);
  }

  /// The admin-signed rotation to [epoch], sealed for bob by the reference.
  Future<Uint8List> rotationBox({
    required int epoch,
    required Uint8List secret,
    List<int>? memberPublic,
    String? sealedForGroup,
  }) async {
    final control = GroupControl.rotation(
      KeyRotation(
        groupSecret: secret,
        keyEpoch: epoch,
        members: members,
        groupName: 'Epoch $epoch',
      ),
    ).encode();
    return refSeal(
      ephemeralPrivate: pattern(32, 0x35 + epoch, 17),
      memberPublic: memberPublic ?? bobX25519Public,
      nonce: pattern(12, 0xd3 + epoch, 1),
      plaintext: cat([
        u32(control.length),
        control,
        await refEdSignControl(aliceSeed, groupId, control),
      ]),
      groupId: sealedForGroup ?? groupId,
    );
  }

  Uint8List lastByteFlipped(List<int> bytes) =>
      Uint8List.fromList(bytes)..[bytes.length - 1] ^= 1;

  // ---------------------------------------------------------------------
  group('a tag that does not verify, per format', () {
    test('fixed: MessageCryptoV3.decrypt and MessageCryptoV4.open', () async {
      final v3 = await MessageCryptoV3.encrypt(
        message(1, 'v3'),
        channelKey,
        channelId,
      );
      await expectAuthenticationFailure(
        () => MessageCryptoV3.decrypt(v3, channelKey, '${channelId}x'),
        what: 'v3, other channel id',
      );
      await expectAuthenticationFailure(
        () => MessageCryptoV3.decrypt(v3, pattern(32, 0x43, 3), channelId),
        what: 'v3, other key',
      );
      await expectAuthenticationFailure(
        () =>
            MessageCryptoV3.decrypt(lastByteFlipped(v3), channelKey, channelId),
        what: 'v3, tampered',
      );

      final messageKey = pattern(32, 0x77, 5);
      final v4 = await MessageCryptoV4.seal(
        messageKey: messageKey,
        ratchetPublicKey: pattern(32, 0x09, 7),
        previousChainLength: 7,
        chainCounter: 9,
        plaintext: message(0, 'v4').encode(),
        channelId: channelId,
      );
      await expectAuthenticationFailure(
        () => MessageCryptoV4.open(
          payload: v4,
          messageKey: messageKey,
          channelId: '${channelId}x',
        ),
        what: 'v4, other channel id',
      );
      await expectAuthenticationFailure(
        () => MessageCryptoV4.open(
          payload: Uint8List.fromList(v4)..[40] ^= 1,
          messageKey: messageKey,
          channelId: channelId,
        ),
        what: 'v4, header changed',
      );
      await expectAuthenticationFailure(
        () => MessageCryptoV4.open(
          payload: v4,
          messageKey: pattern(32, 0x78, 5),
          channelId: channelId,
        ),
        what: 'v4, other message key',
      );
    });

    test('fixed: RatchetSession.decrypt; the refused envelope moves '
        'nothing', () async {
      final sender = await RatchetSession.create(
        channelKey: channelKey,
        isChannelCreator: true,
      );
      final receiver = await RatchetSession.create(
        channelKey: channelKey,
        isChannelCreator: false,
      );
      final a0 = await sender.encrypt(message(0, 'a0'), channelId);
      final a1 = await sender.encrypt(message(1, 'a1'), channelId);
      final before = receiver.toJson();
      await expectAuthenticationFailure(
        () => receiver.decrypt(lastByteFlipped(a1), channelId),
        what: 'ratchet, tampered',
      );
      await expectAuthenticationFailure(
        () => receiver.decrypt(a0, '${channelId}x'),
        what: 'ratchet, other channel id',
      );
      expect(receiver.toJson(), before);
      expect((await receiver.decrypt(a0, channelId)).content, 'a0');
      expect((await receiver.decrypt(a1, channelId)).content, 'a1');
    });

    test('fixed: GroupCryptoSession.decrypt (outer and inner layer) and '
        'unseal', () async {
      final session = GroupCryptoSession.fromJson(
        groupId,
        groupState(1, secret1),
      );
      final plaintext = message(0, 'group').encode();
      final good = await aliceEnvelope(
        epoch: 1,
        secret: secret1,
        counter: 0,
        plaintext: plaintext,
      );
      final before = session.toJson();
      await expectAuthenticationFailure(
        () => session.decrypt(lastByteFlipped(good)),
        what: 'group, outer tag',
      );
      final otherSecret = await aliceEnvelope(
        epoch: 1,
        secret: secret2,
        counter: 0,
        plaintext: plaintext,
      );
      await expectAuthenticationFailure(
        () => session.decrypt(otherSecret),
        what: 'group, outer key of another secret',
      );
      final brokenInner = await envelopeWithBrokenInnerTag(
        secret: secret1,
        counter: 0,
        plaintext: plaintext,
      );
      await expectAuthenticationFailure(
        () => session.decrypt(brokenInner),
        what: 'group, inner tag',
      );
      expect(
        session.toJson(),
        before,
        reason: 'a refused envelope moves nothing',
      );
      expect(hex((await session.decrypt(good)).plaintext), hex(plaintext));

      final box = await rotationBox(epoch: 2, secret: secret2);
      await expectAuthenticationFailure(
        () => GroupCryptoSession.unseal(
          box,
          myX25519Priv: foreignX25519Private,
          groupId: groupId,
        ),
        what: 'sealed control, foreign key',
      );
      await expectAuthenticationFailure(
        () => GroupCryptoSession.unseal(
          box,
          myX25519Priv: bobX25519Private,
          groupId: '${groupId}00',
        ),
        what: 'sealed control, other group id',
      );
    });

    test('fixed: ChannelRendezvous.decryptRecordContent', () async {
      final secret = pattern(32, 0x5e, 7);
      final content = await ChannelRendezvous.encryptRecordContent(secret, [
        RendezvousEntry(
          participantId: ChannelRendezvous.participantId(
            secret,
            isCreator: true,
          ),
          name: 'Alice',
          entryTs: 1797000000000,
          ohs: const [],
        ),
      ]);
      await expectAuthenticationFailure(
        () => ChannelRendezvous.decryptRecordContent(
          pattern(32, 0x5f, 7),
          content,
        ),
        what: 'record, other channel secret',
      );
      await expectAuthenticationFailure(
        () => ChannelRendezvous.decryptRecordContent(
          secret,
          Uint8List.fromList(content)..[500] ^= 1,
        ),
        what: 'record, tampered',
      );
    });

    test('fixed: GcmFramedCodec.decrypt — wrong key, replayed and reordered '
        'frame', () async {
      final sharedSecret = pattern(32, 0x10, 7);
      final lowKey = pattern(32, 0x00, 3);
      final highKey = pattern(32, 0x80, 3);
      final keys = refTransportKeys(
        sharedSecret: sharedSecret,
        verifyKeyA: lowKey,
        verifyKeyB: highKey,
      );
      Future<GcmFramedCodec> codec() => GcmFramedCodec.deriveForInitiator(
        sharedSecret: sharedSecret,
        ourVerifyKey: lowKey,
        theirVerifyKey: highKey,
      );
      Future<Uint8List> frame(List<int> key, int counter) =>
          refTransportFrame(key: key, counter: counter, plaintext: [5]);

      final client0 = await frame(keys.clientKey, 0);
      final server0 = await frame(keys.serverKey, 0);
      final server1 = await frame(keys.serverKey, 1);

      final wrongKey = await codec();
      await expectAuthenticationFailure(
        () => wrongKey.decrypt(client0),
        what: 'transport, frame under the key of the other direction',
      );
      final tampered = await codec();
      await expectAuthenticationFailure(
        () => tampered.decrypt(lastByteFlipped(server0)),
        what: 'transport, tampered frame',
      );
      final replay = await codec();
      expect(await replay.decrypt(server0), [5]);
      await expectAuthenticationFailure(
        () => replay.decrypt(server0),
        what: 'transport, replayed frame',
        message: 'unexpected GCM frame nonce (expected counter 1)',
      );
      final reorder = await codec();
      await expectAuthenticationFailure(
        () => reorder.decrypt(server1),
        what: 'transport, reordered frame',
        message: 'unexpected GCM frame nonce (expected counter 0)',
      );
    });
  });

  // ---------------------------------------------------------------------
  group('RedPandaLightClient drops what it cannot decrypt and goes on', () {
    /// A client connected to a scripted node whose mailbox hands out
    /// [batches], one per fetch.
    Future<(RedPandaLightClient, ReferenceNode)> connectedClient(
      List<List<Uint8List>> batches,
    ) async {
      final node = await ReferenceNode.create();
      var sequence = 0;
      node.onCommand = (command) {
        switch (command.command) {
          case 152: // fetch
            final response = FetchResponse()..status = Status.OK;
            if (batches.isNotEmpty) {
              for (final payload in batches.removeAt(0)) {
                response.items.add(
                  MailItem()
                    ..payload = payload
                    ..sequenceId = Int64(++sequence),
                );
              }
            }
            response.nextCursor = Int64(sequence);
            node.sendCommand(153, response.writeToBuffer());
          case 156: // ack
            node.sendCommand(
              157,
              (AckFetchResponse()..status = Status.OK).writeToBuffer(),
            );
          case 159: // subscribe
            node.sendCommand(
              160,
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
      return (client, node);
    }

    /// The node saw exactly one fetch request (command 152): the explicit
    /// one of the test. A second one would mean the client polls on its own
    /// and the batch could have gone to either fetch.
    void expectOneFetch(ReferenceNode node) {
      expect(
        node.clientCommands.where((c) => c.command == 152),
        hasLength(1),
        reason: 'the client fetched on its own',
      );
    }

    test('fixed: a group mailbox batch with undecryptable boxes and '
        'envelopes still delivers the good items', () async {
      final first = message(0, 'first — ä€');
      final second = message(1, 'second');
      final ignored = message(9, 'never delivered').encode();
      final goodFirst = await aliceEnvelope(
        epoch: 1,
        secret: secret1,
        counter: 0,
        plaintext: first.encode(),
      );
      final batch = <Uint8List>[
        // Sealed controls that do not open with bob's key / for this group.
        await rotationBox(
          epoch: 5,
          secret: pattern(32, 0x05, 1),
          memberPublic: await refX25519Public(foreignX25519Private),
        ),
        await rotationBox(
          epoch: 6,
          secret: pattern(32, 0x06, 1),
          sealedForGroup: '${groupId}00',
        ),
        // Envelopes whose outer tag does not verify.
        lastByteFlipped(goodFirst),
        await aliceEnvelope(
          epoch: 1,
          secret: secret2,
          counter: 0,
          plaintext: ignored,
          nonceStart: 0xa0,
        ),
        // An envelope whose inner tag does not verify (same counter as the
        // good one that follows).
        await envelopeWithBrokenInnerTag(
          secret: secret1,
          counter: 0,
          plaintext: ignored,
        ),
        goodFirst,
        await rotationBox(epoch: 2, secret: secret2),
        await aliceEnvelope(
          epoch: 2,
          secret: secret2,
          counter: 0,
          plaintext: second.encode(),
          nonceStart: 0xb0,
        ),
      ];
      final (client, node) = await connectedClient([batch]);
      final updates = <GroupStateUpdate>[];
      final subscription = client.stateUpdates.listen((update) {
        if (update is GroupStateUpdate) updates.add(update);
      });
      addTearDown(subscription.cancel);

      client.registerGroup(
        GroupRegistration(
          groupId: groupId,
          label: 'Golden group',
          isAdmin: false,
          myMemberIdHex: hex(bob),
          mySignSeed: bobSeed,
          myX25519Priv: bobX25519Private,
          keyEpoch: 1,
          members: members,
          cryptoStateJson: groupState(1, secret1),
        ),
      );
      final mailbox = OHRegistration(
        ohId: bobOhId,
        keypair: await OHKeypair.fromPrivateKeyBytes(pattern(32, 0x0c, 9)),
        expiresAtMs: 4102444800000,
        channelId: groupId,
      );
      // The mailbox is NOT handed to the client (`restoreOutboundHandle`):
      // that would start its poll loop, whose own fetch — due 2 s later —
      // could take the node's only batch and deliver it on the message
      // stream instead of here. `fetchMessages` works on the registration it
      // is given; without a registered handle the client never fetches by
      // itself, so this explicit fetch is the only one (checked below).

      // Must complete normally: no item's failure escapes the batch.
      final delivered = await client.fetchMessages(mailbox);
      expect(node.failure, isNull);
      expectOneFetch(node);
      expect(
        [for (final m in delivered) m.body.text],
        [first.content, second.content],
      );
      expect(
        [for (final m in delivered) m.id],
        [hex(first.messageId), hex(second.messageId)],
      );
      for (final m in delivered) {
        expect(m.channelId, groupId);
        expect(m.senderMemberIdHex, hex(alice));
      }
      await Future<void>.delayed(Duration.zero);
      expect(updates, isNotEmpty);
      expect(updates.last.keyEpoch, 2);
      expect(updates.last.label, 'Epoch 2');
      expect(
        {for (final u in updates) u.keyEpoch},
        {1, 2},
        reason: 'no box that failed to open installed an epoch',
      );
      final state =
          jsonDecode(updates.last.cryptoStateJson) as Map<String, dynamic>;
      expect(state['ko'], hex(refOuterKey(secret2)));
    });

    test('fixed: a 1:1 mailbox batch with undecryptable envelopes still '
        'delivers the good ones', () async {
      final sender = await RatchetSession.create(
        channelKey: channelKey,
        isChannelCreator: true,
      );
      final a0 = message(0, 'a0 — ä€');
      final a1 = message(1, 'a1');
      final envelope0 = await sender.encrypt(a0, channelId);
      final envelope1 = await sender.encrypt(a1, channelId);
      // A legacy v3 envelope under a key that is not the channel key.
      final v3Nonce = pattern(12, 0xc0, 1);
      final foreignV3 = cat([
        [0x03],
        v3Nonce,
        await refGcmSeal(
          key: pattern(32, 0x43, 3),
          nonce: v3Nonce,
          plaintext: message(9, 'never delivered').encode(),
          aad: utf8.encode(channelId),
        ),
      ]);
      final batch = <Uint8List>[
        lastByteFlipped(envelope1),
        foreignV3,
        Uint8List.fromList(envelope0)..[40] ^= 1, // header counter changed
        envelope0,
        envelope1,
      ];
      final (client, node) = await connectedClient([batch]);
      client.addChannelKeys(channelId, channelKey, isChannelCreator: false);
      final mailbox = OHRegistration(
        ohId: bobOhId,
        keypair: await OHKeypair.fromPrivateKeyBytes(pattern(32, 0x0c, 9)),
        expiresAtMs: 4102444800000,
        channelId: channelId,
      );
      // No `restoreOutboundHandle` — see the group test above.

      final delivered = await client.fetchMessages(mailbox);
      expect(node.failure, isNull);
      expectOneFetch(node);
      expect(
        [for (final m in delivered) m.body.text],
        [a0.content, a1.content],
      );
      expect(
        [for (final m in delivered) m.id],
        [hex(a0.messageId), hex(a1.messageId)],
      );
      for (final m in delivered) {
        expect(m.channelId, channelId);
      }
    });

    // The framing check of a sealed control: a signature block that is not
    // 64 bytes long (63, 65 or 0) makes `4 + controlLength + 64` differ from
    // the opened length, so the box is dropped as bad framing BEFORE the
    // verifier is called — this test never reaches the verifier, nothing is
    // thrown out of the batch. The verifier contract on the rotation path
    // (a wrong-length input is "not valid", no throw) is pinned by the two
    // pinned-admin-id tests (31 / 33 bytes) below.
    test('fixed: the framing check drops a sealed rotation whose signature '
        'block is 63, 65 or 0 bytes long; it installs nothing and the rest '
        'of the batch is processed', () async {
      /// The rotation to [epoch], sealed for bob by the reference, with the
      /// signature block replaced by [block] of the genuine signature.
      Future<Uint8List> boxWithSignatureBlock(
        int epoch,
        List<int> Function(Uint8List signature) block,
      ) async {
        final control = GroupControl.rotation(
          KeyRotation(
            groupSecret: pattern(32, epoch, 1),
            keyEpoch: epoch,
            members: members,
            groupName: 'Epoch $epoch',
          ),
        ).encode();
        return refSeal(
          ephemeralPrivate: pattern(32, 0x35 + epoch, 17),
          memberPublic: bobX25519Public,
          nonce: pattern(12, 0xd3 + epoch, 1),
          plaintext: cat([
            u32(control.length),
            control,
            block(await refEdSignControl(aliceSeed, groupId, control)),
          ]),
          groupId: groupId,
        );
      }

      final first = message(0, 'first — ä€');
      final second = message(1, 'second');
      final batch = <Uint8List>[
        await boxWithSignatureBlock(7, (s) => s.sublist(0, 63)),
        await boxWithSignatureBlock(8, (s) => [...s, 0]),
        await boxWithSignatureBlock(9, (s) => [0, ...s]),
        await boxWithSignatureBlock(10, (s) => const []),
        await aliceEnvelope(
          epoch: 1,
          secret: secret1,
          counter: 0,
          plaintext: first.encode(),
        ),
        await rotationBox(epoch: 2, secret: secret2),
        await aliceEnvelope(
          epoch: 2,
          secret: secret2,
          counter: 0,
          plaintext: second.encode(),
          nonceStart: 0xb0,
        ),
      ];
      final (client, node) = await connectedClient([batch]);
      final updates = <GroupStateUpdate>[];
      final subscription = client.stateUpdates.listen((update) {
        if (update is GroupStateUpdate) updates.add(update);
      });
      addTearDown(subscription.cancel);
      client.registerGroup(
        GroupRegistration(
          groupId: groupId,
          label: 'Golden group',
          isAdmin: false,
          myMemberIdHex: hex(bob),
          mySignSeed: bobSeed,
          myX25519Priv: bobX25519Private,
          keyEpoch: 1,
          members: members,
          cryptoStateJson: groupState(1, secret1),
        ),
      );
      final mailbox = OHRegistration(
        ohId: bobOhId,
        keypair: await OHKeypair.fromPrivateKeyBytes(pattern(32, 0x0c, 9)),
        expiresAtMs: 4102444800000,
        channelId: groupId,
      );

      final delivered = await client.fetchMessages(mailbox);
      expect(node.failure, isNull);
      expectOneFetch(node);
      expect(
        [for (final m in delivered) m.body.text],
        [first.content, second.content],
      );
      await Future<void>.delayed(Duration.zero);
      expect(updates, isNotEmpty);
      expect(
        {for (final u in updates) u.keyEpoch},
        {1, 2},
        reason: 'a box with a malformed signature block installed an epoch',
      );
      expect(updates.last.keyEpoch, 2);
      expect(updates.last.label, 'Epoch 2');
      final state =
          jsonDecode(updates.last.cryptoStateJson) as Map<String, dynamic>;
      expect(state['ko'], hex(refOuterKey(secret2)));
    });

    for (final adminIdLength in [31, 33]) {
      test('fixed: a sealed rotation checked against a pinned admin id of '
          '$adminIdLength bytes installs nothing; the rest of the batch is '
          'processed', () async {
        // The group as bob stored it, with an admin entry whose member id is
        // not a 32-byte key; alice is an ordinary member.
        final brokenAdmin = GroupMemberInfo(
          memberIdHex: hex(pattern(adminIdLength, 0x21, 3)),
          displayName: 'Admin',
          x25519PubHex: hex(pattern(32, 0x22, 3)),
          role: GroupMemberInfo.roleAdmin,
        );
        final aliceAsMember = GroupMemberInfo(
          memberIdHex: hex(alice),
          displayName: 'Alice',
          x25519PubHex: members[0].x25519PubHex,
          role: GroupMemberInfo.roleMember,
        );
        final first = message(0, 'first — ä€');
        final second = message(1, 'second');
        final batch = <Uint8List>[
          // Well-formed and signed by alice; it cannot verify under a key of
          // the wrong length.
          await rotationBox(epoch: 2, secret: secret2),
          await aliceEnvelope(
            epoch: 1,
            secret: secret1,
            counter: 0,
            plaintext: first.encode(),
          ),
          await aliceEnvelope(
            epoch: 1,
            secret: secret1,
            counter: 1,
            plaintext: second.encode(),
            nonceStart: 0xb0,
          ),
        ];
        final (client, node) = await connectedClient([batch]);
        final updates = <GroupStateUpdate>[];
        final subscription = client.stateUpdates.listen((update) {
          if (update is GroupStateUpdate) updates.add(update);
        });
        addTearDown(subscription.cancel);
        client.registerGroup(
          GroupRegistration(
            groupId: groupId,
            label: 'Golden group',
            isAdmin: false,
            myMemberIdHex: hex(bob),
            mySignSeed: bobSeed,
            myX25519Priv: bobX25519Private,
            keyEpoch: 1,
            members: [brokenAdmin, aliceAsMember, members[1]],
            cryptoStateJson: groupState(1, secret1),
          ),
        );
        final mailbox = OHRegistration(
          ohId: bobOhId,
          keypair: await OHKeypair.fromPrivateKeyBytes(pattern(32, 0x0c, 9)),
          expiresAtMs: 4102444800000,
          channelId: groupId,
        );

        final delivered = await client.fetchMessages(mailbox);
        expect(node.failure, isNull);
        expectOneFetch(node);
        expect(
          [for (final m in delivered) m.body.text],
          [first.content, second.content],
        );
        await Future<void>.delayed(Duration.zero);
        expect(updates, isNotEmpty);
        expect(
          {for (final u in updates) u.keyEpoch},
          {1},
          reason: 'the rotation was installed',
        );
        expect(updates.last.label, 'Golden group');
        final state =
            jsonDecode(updates.last.cryptoStateJson) as Map<String, dynamic>;
        expect(state['epoch'], 1);
        expect(state['ko'], hex(refOuterKey(secret1)));
      });
    }
  });
}

/// `Ed25519(seed)` over `utf8(group id) ‖ control` — the admin signature of a
/// sealed control.
Future<Uint8List> refEdSignControl(
  List<int> seed,
  String groupId,
  List<int> control,
) => refEd25519Sign(seed, cat([utf8.encode(groupId), control]));
