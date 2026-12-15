// Golden tests, format (c): 1:1 envelopes (E2E) — double ratchet, envelope
// v4 and legacy envelope v3 — T189 / MS-CA phase 1. See
// test/golden/README.md. These tests must stay unchanged and green while the
// light client's cryptography moves behind ports.
import 'dart:convert';
import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/channel_message.dart';
import 'package:redpanda_light_client/src/crypto/message_crypto_v3.dart';
import 'package:redpanda_light_client/src/crypto/message_crypto_v4.dart';
import 'package:redpanda_light_client/src/crypto/ratchet.dart';
import 'package:test/test.dart';

import 'support/golden_file.dart';
import 'support/randomness.dart';
import 'support/reference_crypto.dart';

// --- reference: the key schedule of the ratchet, written out --------------

Uint8List refMessageKey(List<int> chainKey) =>
    refHkdf(ikm: chainKey, salt: const [], info: 'redpanda-fs-msg', length: 32);

Uint8List refChainStep(List<int> chainKey) => refHkdf(
  ikm: chainKey,
  salt: const [],
  info: 'redpanda-fs-step',
  length: 32,
);

/// Root KDF: `HKDF(ikm = DH output, salt = root key, "redpanda-fs-root", 64)`
/// → `(next root key, chain key)`.
(Uint8List, Uint8List) refKdfRoot(List<int> rootKey, List<int> dhOutput) {
  final out = refHkdf(
    ikm: dhOutput,
    salt: rootKey,
    info: 'redpanda-fs-root',
    length: 64,
  );
  return (out.sublist(0, 32), out.sublist(32));
}

/// Envelope v4 as the reference reads it:
/// `[0x04][32 ratchet_pub][4 PN][4 N][12 nonce][ct + tag]`,
/// AAD = utf8(channelId) ‖ the 41 header bytes.
class RefV4 {
  RefV4(List<int> payload) : bytes = Uint8List.fromList(payload) {
    expect(bytes.length, greaterThanOrEqualTo(41 + 12 + 16));
    expect(bytes[0], 0x04, reason: 'envelope version');
  }
  final Uint8List bytes;
  Uint8List get header => bytes.sublist(0, 41);
  Uint8List get ratchetPublicKey => bytes.sublist(1, 33);
  int get previousChainLength =>
      ByteData.sublistView(bytes, 33, 37).getUint32(0);
  int get chainCounter => ByteData.sublistView(bytes, 37, 41).getUint32(0);
  Uint8List get nonce => bytes.sublist(41, 53);

  Future<Uint8List> open(List<int> messageKey, String channelId) {
    return refGcmOpen(
      key: messageKey,
      nonce: nonce,
      ciphertextWithTag: bytes.sublist(53),
      aad: cat([utf8.encode(channelId), header]),
    );
  }
}

Future<Uint8List> refSealV4({
  required List<int> messageKey,
  required List<int> ratchetPublicKey,
  required int previousChainLength,
  required int chainCounter,
  required List<int> nonce,
  required List<int> plaintext,
  required String channelId,
}) async {
  final header = cat([
    [0x04],
    ratchetPublicKey,
    u32(previousChainLength),
    u32(chainCounter),
  ]);
  final ct = await refGcmSeal(
    key: messageKey,
    nonce: nonce,
    plaintext: plaintext,
    aad: cat([utf8.encode(channelId), header]),
  );
  return cat([header, nonce, ct]);
}

Map<String, dynamic> stateOf(RatchetSession session) =>
    jsonDecode(session.toJson()) as Map<String, dynamic>;

/// Far in the future (2100-01-01): stored skipped keys carry a creation time
/// and expire 30 days later, so a frozen state must not hold a real one.
const int farFutureMs = 4102444800000;

String withFarFutureSkippedTs(String stateJson) {
  final map = jsonDecode(stateJson) as Map<String, dynamic>;
  for (final entry in map['skipped'] as List) {
    (entry as Map<String, dynamic>)['ts'] = farFutureMs;
  }
  return jsonEncode(map);
}

/// The persisted state without the wall-clock field of the skipped keys.
Map<String, dynamic> withoutSkippedTs(String stateJson) {
  final map = jsonDecode(stateJson) as Map<String, dynamic>;
  for (final entry in map['skipped'] as List) {
    (entry as Map<String, dynamic>).remove('ts');
  }
  return map;
}

void main() {
  final golden = GoldenFile('ratchet_e2e');
  tearDownAll(golden.saveIfRecording);

  final channelKey = pattern(32, 0x42, 3);
  const channelId =
      '5d0c1f0e9a7b6c5d4e3f2a1b0c9d8e7f6a5b4c3d2e1f0a9b8c7d6e5f4a3b2c1d';

  ChannelMessage message(int index, String content) => ChannelMessage(
    messageId: pattern(16, 0x30 + index, 5),
    timestampMs: 1797000000000 + index,
    content: content,
  );
  final a = [for (var i = 0; i < 5; i++) message(i, 'alice message $i — ä€')];
  final b = [for (var i = 0; i < 3; i++) message(100 + i, 'bob message $i')];

  void expectMessage(ChannelMessage actual, ChannelMessage expected) {
    expect(hex(actual.messageId), hex(expected.messageId));
    expect(actual.timestampMs, expected.timestampMs);
    expect(actual.content, expected.content);
    expect(hex(actual.encode()), hex(expected.encode()));
  }

  // Bootstrap values, derived by the reference from the channel key alone.
  final rootInit = refHkdf(
    ikm: channelKey,
    salt: const [],
    info: 'redpanda-fs-root-init',
    length: 32,
  );
  final bootPrivate = refHkdf(
    ikm: channelKey,
    salt: const [],
    info: 'redpanda-fs-boot-ratchet',
    length: 32,
  );
  final bootChain = refHkdf(
    ikm: channelKey,
    salt: const [],
    info: 'redpanda-fs-chain-init',
    length: 32,
  );
  late Uint8List bootPublic;
  setUpAll(() async {
    bootPublic = await refX25519Public(bootPrivate);
  });

  /// Checks one DH ratchet step of the receiver against the reference:
  /// [before]/[after] are its persisted states around a `decrypt` of the
  /// first message (counter [counter]) under the new remote key.
  Future<void> expectDhStep(
    Map<String, dynamic> before,
    Map<String, dynamic> after,
    List<int> newRemotePublic, {
    int counter = 0,
  }) async {
    expect(after['remotePub'], hex(newRemotePublic));
    final dhReceive = await refX25519(
      unhex(before['ownPriv'] as String),
      newRemotePublic,
    );
    final (rootAfterReceive, receiveChain) = refKdfRoot(
      unhex(before['rk'] as String),
      dhReceive,
    );
    var chain = receiveChain;
    for (var i = 0; i <= counter; i++) {
      chain = refChainStep(chain);
    }
    expect(after['ckr'], hex(chain), reason: 'receiving chain');
    expect(after['nr'], counter + 1);
    expect(after['pn'], before['ns'], reason: 'PN = old sending count');
    expect(after['ns'], 0);

    // A fresh own key pair: random, so checked for consistency only.
    expect(after['ownPriv'], isNot(before['ownPriv']));
    final ownPrivate = unhex(after['ownPriv'] as String);
    expect(after['ownPub'], hex(await refX25519Public(ownPrivate)));
    final dhSend = await refX25519(ownPrivate, newRemotePublic);
    final (rootAfterSend, sendChain) = refKdfRoot(rootAfterReceive, dhSend);
    expect(after['rk'], hex(rootAfterSend), reason: 'root key');
    expect(after['cks'], hex(sendChain), reason: 'sending chain');
  }

  /// Checks one `encrypt` against the reference: header from the state
  /// before, message key from its sending chain, chain step afterwards.
  Future<void> expectSend(
    Map<String, dynamic> before,
    Map<String, dynamic> after,
    List<int> envelope,
    ChannelMessage sent,
  ) async {
    final v4 = RefV4(envelope);
    expect(hex(v4.ratchetPublicKey), before['ownPub']);
    expect(v4.previousChainLength, before['pn']);
    expect(v4.chainCounter, before['ns']);
    final chainKey = unhex(before['cks'] as String);
    final plaintext = await v4.open(refMessageKey(chainKey), channelId);
    expect(hex(plaintext), hex(sent.encode()));
    expect(envelope.length, 41 + 12 + plaintext.length + 16);

    expect(after['cks'], hex(refChainStep(chainKey)));
    expect(after['ns'], (before['ns'] as int) + 1);
    for (final field in ['rk', 'ownPriv', 'ownPub', 'remotePub', 'ckr']) {
      expect(after[field], before[field], reason: '$field must not move');
    }
    expect(after['nr'], before['nr']);
    expect(after['pn'], before['pn']);
  }

  group('bootstrap from the channel key', () {
    test('fixed: creator state, byte for byte', () async {
      final creator = await RatchetSession.create(
        channelKey: channelKey,
        isChannelCreator: true,
      );
      final json = creator.toJson();
      // The persisted format, spelled out (field order included).
      final expected =
          '{"v":1,"rk":"${hex(rootInit)}","ownPriv":"${hex(bootPrivate)}",'
          '"ownPub":"${hex(bootPublic)}","remotePub":null,'
          '"cks":"${hex(bootChain)}","ns":0,"ckr":null,"nr":0,"pn":0,'
          '"skipped":[]}';
      expect(json, expected);
      golden.pin('bootstrap.rootInit', hex(rootInit));
      golden.pin('bootstrap.bootPrivate', hex(bootPrivate));
      golden.pin('bootstrap.bootPublic', hex(bootPublic));
      golden.pin('bootstrap.bootChain', hex(bootChain));
      golden.pin('bootstrap.creatorState', json);
    });

    test('reference: joiner state', () async {
      final joiner = await RatchetSession.create(
        channelKey: channelKey,
        isChannelCreator: false,
      );
      final s = stateOf(joiner);
      expect(s.keys.toList(), [
        'v', 'rk', 'ownPriv', 'ownPub', 'remotePub', 'cks', 'ns', 'ckr', //
        'nr', 'pn', 'skipped',
      ]);
      expect(s['v'], 1);
      final ownPrivate = unhex(s['ownPriv'] as String);
      expect(ownPrivate, hasLength(32));
      expect(s['ownPub'], hex(await refX25519Public(ownPrivate)));
      expect(s['remotePub'], hex(bootPublic));
      expect(s['ckr'], hex(bootChain));
      final (root, sendChain) = refKdfRoot(
        rootInit,
        await refX25519(ownPrivate, bootPublic),
      );
      expect(s['rk'], hex(root));
      expect(s['cks'], hex(sendChain));
      expect([s['ns'], s['nr'], s['pn']], [0, 0, 0]);
      expect(s['skipped'], isEmpty);
    });

    test('fixed: a channel key of the wrong length is refused', () async {
      await expectLater(
        RatchetSession.create(
          channelKey: pattern(31, 0),
          isChannelCreator: true,
        ),
        throwsA(isA<ArgumentError>()),
      );
    });
  });

  group('conversation, every envelope and state change checked', () {
    test(
      'reference: both directions, out of order, two DH ratchet steps',
      () async {
        final alice = await RatchetSession.create(
          channelKey: channelKey,
          isChannelCreator: true,
        );
        final bob = await RatchetSession.create(
          channelKey: channelKey,
          isChannelCreator: false,
        );

        // Alice sends a0, a1, a2 on the bootstrap chain.
        final envelopesA = <Uint8List>[];
        for (var i = 0; i < 3; i++) {
          final before = stateOf(alice);
          final envelope = await alice.encrypt(a[i], channelId);
          await expectSend(before, stateOf(alice), envelope, a[i]);
          envelopesA.add(envelope);
        }
        expect(hex(RefV4(envelopesA[0]).ratchetPublicKey), hex(bootPublic));
        expect(RefV4(envelopesA[2]).chainCounter, 2);

        // Bob: a0, then a2 (skipping a1), then the late a1.
        expectMessage(await bob.decrypt(envelopesA[0], channelId), a[0]);
        var bobState = stateOf(bob);
        expect(bobState['ckr'], hex(refChainStep(bootChain)));
        expect(bobState['nr'], 1);

        expectMessage(await bob.decrypt(envelopesA[2], channelId), a[2]);
        bobState = stateOf(bob);
        final chain1 = refChainStep(bootChain);
        final chain2 = refChainStep(chain1);
        expect(bobState['ckr'], hex(refChainStep(chain2)));
        expect(bobState['nr'], 3);
        final skipped = bobState['skipped'] as List;
        expect(skipped, hasLength(1));
        expect((skipped[0] as Map).keys.toList(), ['pub', 'n', 'mk', 'ts']);
        expect(skipped[0]['pub'], hex(bootPublic));
        expect(skipped[0]['n'], 1);
        expect(skipped[0]['mk'], hex(refMessageKey(chain1)));

        expectMessage(await bob.decrypt(envelopesA[1], channelId), a[1]);
        bobState = stateOf(bob);
        expect(bobState['skipped'], isEmpty);
        expect(bobState['nr'], 3);
        // A message key serves exactly once.
        await expectLater(
          bob.decrypt(envelopesA[1], channelId),
          throwsA(anything),
        );
        await expectLater(
          bob.decrypt(envelopesA[2], channelId),
          throwsA(anything),
        );
        expect(
          stateOf(bob),
          bobState,
          reason: 'a refused message moves nothing',
        );

        // Bob answers under his own ratchet key → DH step at Alice.
        var before = stateOf(bob);
        final b0 = await bob.encrypt(b[0], channelId);
        await expectSend(before, stateOf(bob), b0, b[0]);
        final bobPublic = unhex(before['ownPub'] as String);

        before = stateOf(alice);
        expectMessage(await alice.decrypt(b0, channelId), b[0]);
        await expectDhStep(before, stateOf(alice), bobPublic);
        expect(stateOf(alice)['pn'], 3);

        // Alice sends under her fresh key → DH step at Bob.
        before = stateOf(alice);
        final a3 = await alice.encrypt(a[3], channelId);
        await expectSend(before, stateOf(alice), a3, a[3]);
        expect(RefV4(a3).previousChainLength, 3);
        expect(RefV4(a3).chainCounter, 0);
        expect(hex(RefV4(a3).ratchetPublicKey), isNot(hex(bootPublic)));

        before = stateOf(bob);
        expectMessage(await bob.decrypt(a3, channelId), a[3]);
        await expectDhStep(before, stateOf(bob), RefV4(a3).ratchetPublicKey);
        expect(stateOf(bob)['pn'], 1);

        // And once more in each direction on the new chains.
        before = stateOf(bob);
        final b1 = await bob.encrypt(b[1], channelId);
        await expectSend(before, stateOf(bob), b1, b[1]);
        before = stateOf(alice);
        expectMessage(await alice.decrypt(b1, channelId), b[1]);
        await expectDhStep(before, stateOf(alice), RefV4(b1).ratchetPublicKey);

        // The envelope is bound to its channel (AAD).
        final a4 = await alice.encrypt(a[4], channelId);
        await expectLater(
          bob.decrypt(a4, 'another-channel'),
          throwsA(anything),
        );
        expectMessage(await bob.decrypt(a4, channelId), a[4]);
      },
    );
  });

  group('persisted state and stored envelopes of main', () {
    // Produced once on main (record mode): a conversation, its states at the
    // interesting points and the envelopes that follow them.
    Future<Map<String, dynamic>> frozenConversation() {
      return golden.frozen<Map<String, dynamic>>('conversation', () async {
        final alice = await RatchetSession.create(
          channelKey: channelKey,
          isChannelCreator: true,
        );
        final bob = await RatchetSession.create(
          channelKey: channelKey,
          isChannelCreator: false,
        );
        final out = <String, dynamic>{};
        final a0 = await alice.encrypt(a[0], channelId);
        final a1 = await alice.encrypt(a[1], channelId);
        final a2 = await alice.encrypt(a[2], channelId);
        out['a0'] = hex(a0);
        out['a1'] = hex(a1);
        out['a2'] = hex(a2);
        out['bobInitial'] = bob.toJson();
        await bob.decrypt(a0, channelId);
        out['bobAfterA0'] = bob.toJson();
        await bob.decrypt(a2, channelId);
        out['bobAfterA2'] = withFarFutureSkippedTs(bob.toJson());
        await bob.decrypt(a1, channelId);
        out['bobAfterA1'] = bob.toJson();
        out['aliceBeforeB0'] = alice.toJson();
        final b0 = await bob.encrypt(b[0], channelId);
        out['b0'] = hex(b0);
        await alice.decrypt(b0, channelId);
        out['aliceAfterB0'] = alice.toJson();
        final a3 = await alice.encrypt(a[3], channelId);
        out['a3'] = hex(a3);
        out['bobBeforeA3'] = bob.toJson();
        return out;
      });
    }

    test('frozen: a stored state loads, re-serialises identically and opens '
        'the stored envelopes', () async {
      final fx = await frozenConversation();
      for (final name in [
        'bobInitial', 'bobAfterA0', 'bobAfterA2', 'bobAfterA1', //
        'aliceBeforeB0', 'aliceAfterB0', 'bobBeforeA3',
      ]) {
        final stored = fx[name] as String;
        expect(
          RatchetSession.fromJson(stored).toJson(),
          stored,
          reason: '$name: fromJson → toJson must be the identity',
        );
      }

      // In order.
      final inOrder = RatchetSession.fromJson(fx['bobInitial'] as String);
      expectMessage(
        await inOrder.decrypt(unhex(fx['a0'] as String), channelId),
        a[0],
      );
      expect(inOrder.toJson(), fx['bobAfterA0']);
      expectMessage(
        await inOrder.decrypt(unhex(fx['a1'] as String), channelId),
        a[1],
      );
      expectMessage(
        await inOrder.decrypt(unhex(fx['a2'] as String), channelId),
        a[2],
      );
      expect(inOrder.toJson(), fx['bobAfterA1']);

      // Out of order: a2 first — the state then holds the key for a1.
      final bob = RatchetSession.fromJson(fx['bobAfterA0'] as String);
      expectMessage(
        await bob.decrypt(unhex(fx['a2'] as String), channelId),
        a[2],
      );
      expect(
        withoutSkippedTs(bob.toJson()),
        withoutSkippedTs(fx['bobAfterA2'] as String),
      );
      expectMessage(
        await bob.decrypt(unhex(fx['a1'] as String), channelId),
        a[1],
      );
      expect(bob.toJson(), fx['bobAfterA1']);

      // The same from the stored state that already holds the skipped key.
      final late = RatchetSession.fromJson(fx['bobAfterA2'] as String);
      expectMessage(
        await late.decrypt(unhex(fx['a1'] as String), channelId),
        a[1],
      );
      expect(late.toJson(), fx['bobAfterA1']);
    });

    test('frozen: a stored state performs the DH ratchet step on a stored '
        'envelope', () async {
      final fx = await frozenConversation();
      final b0 = unhex(fx['b0'] as String);

      final alice = RatchetSession.fromJson(fx['aliceBeforeB0'] as String);
      final before = stateOf(alice);
      expectMessage(await alice.decrypt(b0, channelId), b[0]);
      final after = stateOf(alice);
      await expectDhStep(before, after, RefV4(b0).ratchetPublicKey);
      // Everything that does not depend on the fresh key pair equals main.
      final stored = jsonDecode(fx['aliceAfterB0'] as String) as Map;
      for (final field in [
        'v',
        'remotePub',
        'ckr',
        'nr',
        'pn',
        'ns',
        'skipped',
      ]) {
        expect(after[field], stored[field], reason: field);
      }

      // The state main stored after its own step opens what follows.
      final a3 = unhex(fx['a3'] as String);
      final bob = RatchetSession.fromJson(fx['bobBeforeA3'] as String);
      final bobBefore = stateOf(bob);
      expectMessage(await bob.decrypt(a3, channelId), a[3]);
      await expectDhStep(bobBefore, stateOf(bob), RefV4(a3).ratchetPublicKey);
      expect(hex(RefV4(a3).ratchetPublicKey), stored['ownPub']);
    });

    test(
      'frozen + reference: a stored state sends what the reference expects',
      () async {
        final fx = await frozenConversation();
        final alice = RatchetSession.fromJson(fx['aliceAfterB0'] as String);
        final before = stateOf(alice);
        final envelope = await alice.encrypt(a[3], channelId);
        await expectSend(before, stateOf(alice), envelope, a[3]);
        // Same header as the envelope main produced from this state.
        expect(
          hex(RefV4(envelope).header),
          hex(RefV4(unhex(fx['a3'] as String)).header),
        );
      },
    );

    test('fixed: unknown state versions and malformed states are refused', () {
      expect(
        () => RatchetSession.fromJson('{"v":2}'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => RatchetSession.fromJson('{"v":1}'),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('envelope v4 (MessageCryptoV4)', () {
    final messageKey = pattern(32, 0x77, 5);
    final ratchetPublic = pattern(32, 0x09, 7);
    final plaintext = a[0].encode();

    test('fixed: layout constants', () {
      golden.pin('v4.constants', {
        'version': MessageCryptoV4.version,
        'headerLength': MessageCryptoV4.headerLength,
        'minPayloadLength': MessageCryptoV4.minPayloadLength,
      });
      expect(MessageCryptoV4.version, 0x04);
      expect(MessageCryptoV4.headerLength, 41);
      expect(MessageCryptoV4.minPayloadLength, 69);
      golden.pin('channelMessage.a0.encoded', hex(plaintext));
    });

    test('reference: seal is opened by the reference', () async {
      final payload = await MessageCryptoV4.seal(
        messageKey: messageKey,
        ratchetPublicKey: ratchetPublic,
        previousChainLength: 0x01020304,
        chainCounter: 0x0a0b0c0d,
        plaintext: plaintext,
        channelId: channelId,
      );
      final v4 = RefV4(payload);
      expect(
        hex(v4.header),
        '04${hex(ratchetPublic)}010203040a0b0c0d',
        reason: 'header layout, big-endian counters',
      );
      expect(payload.length, 41 + 12 + plaintext.length + 16);
      expect(hex(await v4.open(messageKey, channelId)), hex(plaintext));
      final header = MessageCryptoV4.parseHeader(payload);
      expect(hex(header.ratchetPublicKey), hex(ratchetPublic));
      expect(header.previousChainLength, 0x01020304);
      expect(header.chainCounter, 0x0a0b0c0d);
    });

    test(
      'frozen: envelopes of main and of the reference open to the plaintext',
      () async {
        final byMain = unhex(
          await golden.frozen<String>(
            'v4.sealedByMain',
            () async => hex(
              await MessageCryptoV4.seal(
                messageKey: messageKey,
                ratchetPublicKey: ratchetPublic,
                previousChainLength: 7,
                chainCounter: 9,
                plaintext: plaintext,
                channelId: channelId,
              ),
            ),
          ),
        );
        final byReference = unhex(
          await golden.frozen<String>(
            'v4.sealedByReference',
            () async => hex(
              await refSealV4(
                messageKey: messageKey,
                ratchetPublicKey: ratchetPublic,
                previousChainLength: 7,
                chainCounter: 9,
                nonce: pattern(12, 0xb0, 1),
                plaintext: plaintext,
                channelId: channelId,
              ),
            ),
          ),
        );
        // The reference-built envelope has no randomness: its bytes are fixed.
        expect(
          hex(byReference),
          hex(
            await refSealV4(
              messageKey: messageKey,
              ratchetPublicKey: ratchetPublic,
              previousChainLength: 7,
              chainCounter: 9,
              nonce: pattern(12, 0xb0, 1),
              plaintext: plaintext,
              channelId: channelId,
            ),
          ),
        );
        for (final payload in [byMain, byReference]) {
          expect(
            hex(
              await MessageCryptoV4.open(
                payload: payload,
                messageKey: messageKey,
                channelId: channelId,
              ),
            ),
            hex(plaintext),
          );
          final header = MessageCryptoV4.parseHeader(payload);
          expect(header.previousChainLength, 7);
          expect(header.chainCounter, 9);
          // Bound to channel, header and key.
          await expectLater(
            MessageCryptoV4.open(
              payload: payload,
              messageKey: messageKey,
              channelId: '${channelId}x',
            ),
            throwsA(anything),
          );
          final otherCounter = Uint8List.fromList(payload)..[40] ^= 1;
          await expectLater(
            MessageCryptoV4.open(
              payload: otherCounter,
              messageKey: messageKey,
              channelId: channelId,
            ),
            throwsA(anything),
          );
        }
        expect(
          hex(await RefV4(byMain).open(messageKey, channelId)),
          hex(plaintext),
        );
      },
    );
  });

  group('legacy envelope v3 (MessageCryptoV3)', () {
    test('reference: encrypt is opened by the reference', () async {
      final payload = await MessageCryptoV3.encrypt(
        a[1],
        channelKey,
        channelId,
      );
      // [0x03][12 nonce][ct + tag], AAD = utf8(channelId), key = channel key.
      expect(payload[0], 0x03);
      expect(MessageCryptoV3.version, 0x03);
      final plaintext = await refGcmOpen(
        key: channelKey,
        nonce: payload.sublist(1, 13),
        ciphertextWithTag: payload.sublist(13),
        aad: utf8.encode(channelId),
      );
      expect(hex(plaintext), hex(a[1].encode()));
      expect(payload.length, 1 + 12 + plaintext.length + 16);
    });

    test(
      'frozen: envelopes of main and of the reference decrypt to the message',
      () async {
        final byMain = unhex(
          await golden.frozen<String>(
            'v3.encryptedByMain',
            () async =>
                hex(await MessageCryptoV3.encrypt(a[1], channelKey, channelId)),
          ),
        );
        Future<Uint8List> referenceEnvelope() async {
          final nonce = pattern(12, 0xc0, 1);
          return cat([
            [0x03],
            nonce,
            await refGcmSeal(
              key: channelKey,
              nonce: nonce,
              plaintext: a[1].encode(),
              aad: utf8.encode(channelId),
            ),
          ]);
        }

        final byReference = unhex(
          await golden.frozen<String>(
            'v3.encryptedByReference',
            () async => hex(await referenceEnvelope()),
          ),
        );
        expect(hex(byReference), hex(await referenceEnvelope()));
        for (final payload in [byMain, byReference]) {
          expectMessage(
            await MessageCryptoV3.decrypt(payload, channelKey, channelId),
            a[1],
          );
          await expectLater(
            MessageCryptoV3.decrypt(payload, channelKey, '${channelId}x'),
            throwsA(anything),
          );
        }
      },
    );
  });

  // The reference checks above accept whatever nonce and fresh key the code
  // chose. These pin that each one is a fresh draw (false-failure bounds in
  // support/randomness.dart).
  group('randomness of nonces and ratchet keys', () {
    test('random: a joiner draws its ratchet key and stores it as '
        'drawn', () async {
      final states = [
        for (var i = 0; i < 16; i++)
          stateOf(
            await RatchetSession.create(
              channelKey: channelKey,
              isChannelCreator: false,
            ),
          ),
      ];
      final privateKeys = [
        for (final s in states) unhex(s['ownPriv'] as String),
      ];
      expectAllDistinct(privateKeys, what: 'joiner ratchet private keys');
      for (final s in states) {
        final ownPrivate = unhex(s['ownPriv'] as String);
        expectNotFiller(ownPrivate, what: 'joiner ratchet private key');
        expect(s['ownPriv'], isNot(hex(bootPrivate)));
        expect(s['ownPub'], hex(await refX25519Public(ownPrivate)));
      }
      // The persisted private key is the 32 bytes that were drawn, not their
      // clamped form.
      expectStoredAsDrawn(privateKeys, what: 'joiner ratchet private keys');
    });

    test('random: the DH ratchet step draws a fresh key that the state '
        'before the step does not determine', () async {
      final alice = await RatchetSession.create(
        channelKey: channelKey,
        isChannelCreator: true,
      );
      final bob = await RatchetSession.create(
        channelKey: channelKey,
        isChannelCreator: false,
      );
      final b0 = await bob.encrypt(b[0], channelId);
      final frozenAlice = alice.toJson();
      final before = jsonDecode(frozenAlice) as Map<String, dynamic>;

      // The same step, from the same state, on the same envelope.
      final after = <Map<String, dynamic>>[];
      for (var i = 0; i < 16; i++) {
        final session = RatchetSession.fromJson(frozenAlice);
        expectMessage(await session.decrypt(b0, channelId), b[0]);
        after.add(stateOf(session));
      }
      for (final s in after) {
        await expectDhStep(before, s, RefV4(b0).ratchetPublicKey);
      }
      final freshKeys = [for (final s in after) unhex(s['ownPriv'] as String)];
      expectAllDistinct(freshKeys, what: 'fresh ratchet private keys');
      expectAllDistinct([
        for (final s in after) unhex(s['ownPub'] as String),
      ], what: 'fresh ratchet public keys');
      // Not a value the state held before, or holds now, under another name.
      for (final s in after) {
        expectAllDistinct([
          unhex(s['ownPriv'] as String),
          unhex(s['rk'] as String),
          unhex(s['cks'] as String),
          unhex(s['ckr'] as String),
          unhex(before['rk'] as String),
          unhex(before['cks'] as String),
          unhex(before['ownPriv'] as String),
          channelKey,
        ], what: 'fresh ratchet private key and the other secrets');
      }
      expectStoredAsDrawn(freshKeys, what: 'fresh ratchet private keys');
    });

    test('random: encrypt draws a nonce per envelope', () async {
      final alice = await RatchetSession.create(
        channelKey: channelKey,
        isChannelCreator: true,
      );
      final frozenAlice = alice.toJson();
      // The same message from the same state twice, then the next message.
      final again = RatchetSession.fromJson(frozenAlice);
      final envelopes = [
        await alice.encrypt(a[0], channelId),
        await again.encrypt(a[0], channelId),
        await alice.encrypt(a[1], channelId),
      ];
      expect(hex(RefV4(envelopes[0]).header), hex(RefV4(envelopes[1]).header));
      final nonces = [for (final e in envelopes) RefV4(e).nonce];
      expectAllDistinct(nonces, what: 'ratchet envelope nonces');
      for (final nonce in nonces) {
        expectNotFiller(nonce, what: 'ratchet envelope nonce');
      }
    });

    test('random: MessageCryptoV4.seal and MessageCryptoV3.encrypt draw a '
        'nonce per call', () async {
      final v4 = [
        for (var i = 0; i < 3; i++)
          RefV4(
            await MessageCryptoV4.seal(
              messageKey: pattern(32, 0x77, 5),
              ratchetPublicKey: pattern(32, 0x09, 7),
              previousChainLength: 7,
              chainCounter: 9,
              plaintext: a[0].encode(),
              channelId: channelId,
            ),
          ).nonce,
      ];
      expectAllDistinct(v4, what: 'v4 nonces');
      // v3 seals every message under the one channel key: a repeated nonce
      // there is a repeated (key, nonce) pair.
      final v3 = [
        for (var i = 0; i < 3; i++)
          (await MessageCryptoV3.encrypt(
            a[1],
            channelKey,
            channelId,
          )).sublist(1, 13),
      ];
      expectAllDistinct(v3, what: 'v3 nonces');
      for (final nonce in [...v4, ...v3]) {
        expectNotFiller(nonce, what: 'envelope nonce');
      }
    });
  });
}
