// Golden tests, format (c): the skipped-key store of the 1:1 double ratchet
// across DH ratchet steps, and "a refused message moves nothing" on the path
// WITH a DH ratchet step — T189 / MS-CA phase 1. See test/golden/README.md.
// These tests must stay unchanged and green while the light client's
// cryptography moves behind ports.
//
// `ratchet_e2e_golden_test.dart` pins the out-of-order case on the bootstrap
// chain (a2 before a1, no DH step) and DH steps at which nothing was skipped.
// This file pins what that one leaves out:
//
// - a DH step while messages of the OLD receiving chain are still missing:
//   their keys are stored under the old sender key, counters `nr … PN-1`,
//   and serve the late messages afterwards;
// - a skipped key on a chain that is not the bootstrap chain;
// - a message that fails AFTER the DH step was computed (broken tag, or a gap
//   above the limit on either chain) leaves the persisted state byte for
//   byte as it was, although the step drew a fresh key;
// - the limit itself: a gap of 512 is accepted, 513 is not.
import 'dart:convert';
import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/channel_message.dart';
import 'package:redpanda_light_client/src/crypto/ratchet.dart';
import 'package:test/test.dart';

import 'support/auth_failure.dart';
import 'support/golden_file.dart';
import 'support/reference_crypto.dart';
import 'support/reference_ratchet.dart';

Map<String, dynamic> _stateOf(RatchetSession session) =>
    jsonDecode(session.toJson()) as Map<String, dynamic>;

Map<String, dynamic> _withoutTs(RatchetSession session) =>
    ratchetStateWithoutTs(session.toJson());

void main() {
  final golden = GoldenFile('ratchet_skipped');
  tearDownAll(golden.saveIfRecording);

  final channelKey = pattern(32, 0x42, 3);
  const channelId =
      '5d0c1f0e9a7b6c5d4e3f2a1b0c9d8e7f6a5b4c3d2e1f0a9b8c7d6e5f4a3b2c1d';

  ChannelMessage message(int index, String content) => ChannelMessage(
    messageId: pattern(16, 0x30 + index, 5),
    timestampMs: 1797000000000 + index,
    content: content,
  );
  final a = [for (var i = 0; i < 4; i++) message(i, 'alice message $i — ä€')];
  final b = [for (var i = 0; i < 3; i++) message(100 + i, 'bob message $i')];

  void expectMessage(ChannelMessage actual, ChannelMessage expected) {
    expect(hex(actual.encode()), hex(expected.encode()));
    expect(actual.content, expected.content);
  }

  late RefRatchetBootstrap boot;
  setUpAll(() async {
    boot = await RefRatchetBootstrap.of(channelKey);
  });

  Future<RatchetSession> creator() =>
      RatchetSession.create(channelKey: channelKey, isChannelCreator: true);
  Future<RatchetSession> joiner() =>
      RatchetSession.create(channelKey: channelKey, isChannelCreator: false);

  Uint8List lastByteFlipped(List<int> bytes) =>
      Uint8List.fromList(bytes)..[bytes.length - 1] ^= 1;

  /// The conversation of this file, up to the point where bob holds a0 only
  /// and a3 (PN = 3, under alice's fresh key) is on its way:
  ///
  /// alice (creator) sends a0, a1, a2 on the bootstrap chain; bob (joiner)
  /// reads only a0; bob sends b0, b1, b2; alice reads b0 (DH step), then b2
  /// (skipping b1), then b1; alice sends a3.
  Future<
    ({
      RatchetSession alice,
      RatchetSession bob,
      List<Uint8List> envelopesA,
      List<Uint8List> envelopesB,
      String aliceAfterB0,
      String aliceAfterB2,
      String aliceAfterB1,
    })
  >
  conversation() async {
    final alice = await creator();
    final bob = await joiner();
    final envelopesA = [
      for (var i = 0; i < 3; i++) await alice.encrypt(a[i], channelId),
    ];
    expectMessage(await bob.decrypt(envelopesA[0], channelId), a[0]);
    final envelopesB = [
      for (var i = 0; i < 3; i++) await bob.encrypt(b[i], channelId),
    ];
    expectMessage(await alice.decrypt(envelopesB[0], channelId), b[0]);
    final aliceAfterB0 = alice.toJson();
    expectMessage(await alice.decrypt(envelopesB[2], channelId), b[2]);
    final aliceAfterB2 = alice.toJson();
    expectMessage(await alice.decrypt(envelopesB[1], channelId), b[1]);
    final aliceAfterB1 = alice.toJson();
    envelopesA.add(await alice.encrypt(a[3], channelId));
    return (
      alice: alice,
      bob: bob,
      envelopesA: envelopesA,
      envelopesB: envelopesB,
      aliceAfterB0: aliceAfterB0,
      aliceAfterB2: aliceAfterB2,
      aliceAfterB1: aliceAfterB1,
    );
  }

  group('skipped keys of the old receiving chain at a DH ratchet step', () {
    test('reference: bob read only a0 when a3 (PN = 3) arrives under a fresh '
        'key — the keys of a1 and a2 are stored under the OLD key and serve '
        'the late messages', () async {
      final c = await conversation();
      final bob = c.bob;
      final a3 = RefEnvelopeV4(c.envelopesA[3]);
      expect(a3.previousChainLength, 3);
      expect(a3.chainCounter, 0);
      expect(hex(a3.ratchetPublicKey), isNot(hex(boot.bootPublic)));

      final before = _stateOf(bob);
      expect(before['remotePub'], hex(boot.bootPublic));
      expect(before['ckr'], hex(refRatchetChainAt(boot.bootChain, 1)));
      expect(before['nr'], 1);
      expect(before['skipped'], isEmpty);

      expectMessage(await bob.decrypt(a3.bytes, channelId), a[3]);

      // Exactly these two entries, in this order, under the bootstrap key —
      // spelled out, and once more through the reference's DH step below.
      final after = _withoutTs(bob);
      expect(after['skipped'], [
        {
          'pub': hex(boot.bootPublic),
          'n': 1,
          'mk': hex(refRatchetMessageKey(refRatchetChainAt(boot.bootChain, 1))),
        },
        {
          'pub': hex(boot.bootPublic),
          'n': 2,
          'mk': hex(refRatchetMessageKey(refRatchetChainAt(boot.bootChain, 2))),
        },
      ]);
      for (final entry in _stateOf(bob)['skipped'] as List) {
        expect((entry as Map).keys.toList(), ['pub', 'n', 'mk', 'ts']);
      }
      expect(
        after,
        await refStateAfterDhStep(
          before: before,
          envelope: a3,
          freshPrivate: unhex(after['ownPriv'] as String),
        ),
      );
      expect(after['pn'], 3, reason: 'bob had sent b0, b1, b2');
      expect(after.keys.toList(), before.keys.toList(), reason: 'field order');

      // A message of the NEW chain whose counter equals a stored counter of
      // the old chain (1) is not mistaken for it: the store is keyed by the
      // sender key as well.
      final a4 = await c.alice.encrypt(a[0], channelId);
      expect(RefEnvelopeV4(a4).chainCounter, 1);
      expectMessage(await bob.decrypt(a4, channelId), a[0]);
      expect(_withoutTs(bob)['skipped'], after['skipped']);
      expect(_stateOf(bob)['nr'], 2);

      // The late messages, newest first. Each is served from the store and
      // moves nothing but its own entry.
      final settled = _stateOf(bob)..['skipped'] = <dynamic>[];
      expectMessage(await bob.decrypt(c.envelopesA[2], channelId), a[2]);
      expect(_withoutTs(bob), {
        ...settled,
        'skipped': [(after['skipped'] as List)[0]],
      });
      expectMessage(await bob.decrypt(c.envelopesA[1], channelId), a[1]);
      expect(_stateOf(bob), settled);
      expect(bob.toJson(), jsonEncode(settled));

      // A key serves exactly once: the same envelope again now looks like a
      // message under an unknown ratchet key, and the tag does not verify
      // under what a DH step with it would derive.
      final stateJson = bob.toJson();
      await expectAuthenticationFailure(
        () => bob.decrypt(c.envelopesA[1], channelId),
        what: 'ratchet, late message a second time',
      );
      await expectAuthenticationFailure(
        () => bob.decrypt(c.envelopesA[2], channelId),
        what: 'ratchet, late message a second time',
      );
      expect(bob.toJson(), stateJson);
    });

    test('reference: a skipped key on a chain that is not the bootstrap '
        'chain (b2 before b1 at alice)', () async {
      final c = await conversation();
      final b0 = RefEnvelopeV4(c.envelopesB[0]);
      final bobKey = b0.ratchetPublicKey;
      expect(hex(bobKey), isNot(hex(boot.bootPublic)));
      for (final envelope in c.envelopesB) {
        expect(hex(RefEnvelopeV4(envelope).ratchetPublicKey), hex(bobKey));
        expect(RefEnvelopeV4(envelope).previousChainLength, 0);
      }

      final afterB0 = jsonDecode(c.aliceAfterB0) as Map<String, dynamic>;
      expect(afterB0['remotePub'], hex(bobKey));
      expect(afterB0['nr'], 1);
      expect(afterB0['skipped'], isEmpty);
      final chainAt1 = unhex(afterB0['ckr'] as String);

      // b2 skipped b1: one entry under bob's key, chain two steps on.
      expect(ratchetStateWithoutTs(c.aliceAfterB2), {
        ...afterB0,
        'ckr': hex(refRatchetChainAt(chainAt1, 2)),
        'nr': 3,
        'skipped': [refSkippedKey(bobKey, 1, chainAt1)],
      });
      // b1 came from the store: only the entry is gone.
      expect(
        c.aliceAfterB1,
        jsonEncode({
          ...afterB0,
          'ckr': hex(refRatchetChainAt(chainAt1, 2)),
          'nr': 3,
          'skipped': <dynamic>[],
        }),
      );
      // And the reference opens b1 with the stored key.
      final stored =
          ((jsonDecode(c.aliceAfterB2) as Map)['skipped'] as List).single
              as Map;
      expect(
        hex(
          await RefEnvelopeV4(
            c.envelopesB[1],
          ).open(unhex(stored['mk'] as String), channelId),
        ),
        hex(b[1].encode()),
      );
    });
  });

  group('persisted states and stored envelopes of main', () {
    // Produced once on main (record mode): the conversation above, the states
    // around the interesting steps and the envelopes.
    Future<Map<String, dynamic>> frozenConversation() {
      return golden.frozen<Map<String, dynamic>>('conversation', () async {
        final c = await conversation();
        final out = <String, dynamic>{
          for (var i = 0; i < 4; i++) 'a$i': hex(c.envelopesA[i]),
          for (var i = 0; i < 3; i++) 'b$i': hex(c.envelopesB[i]),
          'aliceAfterB0': c.aliceAfterB0,
          'aliceAfterB2': ratchetStateWithFarFutureTs(c.aliceAfterB2),
          'aliceAfterB1': c.aliceAfterB1,
          'bobBeforeA3': c.bob.toJson(),
        };
        await c.bob.decrypt(c.envelopesA[3], channelId);
        out['bobAfterA3'] = ratchetStateWithFarFutureTs(c.bob.toJson());
        await c.bob.decrypt(c.envelopesA[2], channelId);
        out['bobAfterLateA2'] = ratchetStateWithFarFutureTs(c.bob.toJson());
        await c.bob.decrypt(c.envelopesA[1], channelId);
        out['bobAfterLateA1'] = c.bob.toJson();
        return out;
      });
    }

    test(
      'frozen: the stored states load and re-serialise identically',
      () async {
        final fx = await frozenConversation();
        for (final name in [
          'aliceAfterB0', 'aliceAfterB2', 'aliceAfterB1', 'bobBeforeA3', //
          'bobAfterA3', 'bobAfterLateA2', 'bobAfterLateA1',
        ]) {
          final stored = fx[name] as String;
          expect(
            RatchetSession.fromJson(stored).toJson(),
            stored,
            reason: '$name: fromJson → toJson must be the identity',
          );
        }
        // What main stored is what the reference expects (the two skipped
        // entries under the bootstrap key).
        final afterA3 = jsonDecode(fx['bobAfterA3'] as String) as Map;
        expect(afterA3['skipped'], [
          {
            ...refSkippedKey(
              boot.bootPublic,
              1,
              refRatchetChainAt(boot.bootChain, 1),
            ),
            'ts': farFutureMs,
          },
          {
            ...refSkippedKey(
              boot.bootPublic,
              2,
              refRatchetChainAt(boot.bootChain, 2),
            ),
            'ts': farFutureMs,
          },
        ]);
      },
    );

    test('frozen: the state main stored before the DH step performs it on '
        'the stored envelope and stores the same skipped keys', () async {
      final fx = await frozenConversation();
      final a3 = RefEnvelopeV4(unhex(fx['a3'] as String));
      final bob = RatchetSession.fromJson(fx['bobBeforeA3'] as String);
      final before = _stateOf(bob);
      expectMessage(await bob.decrypt(a3.bytes, channelId), a[3]);
      final after = _withoutTs(bob);
      expect(
        after,
        await refStateAfterDhStep(
          before: before,
          envelope: a3,
          freshPrivate: unhex(after['ownPriv'] as String),
        ),
      );
      // Everything that does not depend on the fresh key pair equals what
      // main stored after its own step — the skipped entries included.
      final stored = ratchetStateWithoutTs(fx['bobAfterA3'] as String);
      for (final field in [
        'v', 'remotePub', 'ckr', 'nr', 'pn', 'ns', 'skipped', //
      ]) {
        expect(after[field], stored[field], reason: field);
      }
      expect(after['skipped'], hasLength(2));

      // The late messages open from the freshly stored keys as well.
      expectMessage(
        await bob.decrypt(unhex(fx['a1'] as String), channelId),
        a[1],
      );
      expectMessage(
        await bob.decrypt(unhex(fx['a2'] as String), channelId),
        a[2],
      );
      expect(_stateOf(bob)['skipped'], isEmpty);
    });

    test('frozen: the state main stored after the DH step serves the late '
        'messages from its skipped keys, byte for byte as main did', () async {
      final fx = await frozenConversation();
      // Receiving is deterministic: stored state + stored envelope give the
      // stored next state exactly.
      final bob = RatchetSession.fromJson(fx['bobAfterA3'] as String);
      expectMessage(
        await bob.decrypt(unhex(fx['a2'] as String), channelId),
        a[2],
      );
      expect(bob.toJson(), fx['bobAfterLateA2']);
      expectMessage(
        await bob.decrypt(unhex(fx['a1'] as String), channelId),
        a[1],
      );
      expect(bob.toJson(), fx['bobAfterLateA1']);

      // The other order, from the same stored state.
      final other = RatchetSession.fromJson(fx['bobAfterA3'] as String);
      expectMessage(
        await other.decrypt(unhex(fx['a1'] as String), channelId),
        a[1],
      );
      expect((_stateOf(other)['skipped'] as List).map((e) => (e as Map)['n']), [
        2,
      ]);
      expectMessage(
        await other.decrypt(unhex(fx['a2'] as String), channelId),
        a[2],
      );
      expect(other.toJson(), fx['bobAfterLateA1']);

      // From the state in between.
      final late = RatchetSession.fromJson(fx['bobAfterLateA2'] as String);
      expectMessage(
        await late.decrypt(unhex(fx['a1'] as String), channelId),
        a[1],
      );
      expect(late.toJson(), fx['bobAfterLateA1']);
    });

    test('frozen: a skipped key on a non-bootstrap chain — stored states of '
        'main open the stored envelopes', () async {
      final fx = await frozenConversation();
      final alice = RatchetSession.fromJson(fx['aliceAfterB0'] as String);
      expectMessage(
        await alice.decrypt(unhex(fx['b2'] as String), channelId),
        b[2],
      );
      expect(
        _withoutTs(alice),
        ratchetStateWithoutTs(fx['aliceAfterB2'] as String),
      );
      expectMessage(
        await alice.decrypt(unhex(fx['b1'] as String), channelId),
        b[1],
      );
      expect(alice.toJson(), fx['aliceAfterB1']);

      final late = RatchetSession.fromJson(fx['aliceAfterB2'] as String);
      expectMessage(
        await late.decrypt(unhex(fx['b1'] as String), channelId),
        b[1],
      );
      expect(late.toJson(), fx['aliceAfterB1']);
    });
  });

  group('a refused message moves nothing, also after a DH ratchet step was '
      'computed for it', () {
    test('fixed: the creator gets the joiner\'s first message with a broken '
        'tag', () async {
      final alice = await creator();
      final bob = await joiner();
      final b0 = await bob.encrypt(b[0], channelId);
      final before = alice.toJson();
      expect(_stateOf(alice)['remotePub'], isNull, reason: 'a DH step is due');

      await expectAuthenticationFailure(
        () => alice.decrypt(lastByteFlipped(b0), channelId),
        what: 'ratchet, DH step, tampered tag',
      );
      expect(alice.toJson(), before);
      await expectAuthenticationFailure(
        () => alice.decrypt(b0, '${channelId}x'),
        what: 'ratchet, DH step, other channel',
      );
      expect(alice.toJson(), before);
      // A header that announces another ratchet key: the step runs on it.
      await expectAuthenticationFailure(
        () => alice.decrypt(Uint8List.fromList(b0)..[1] ^= 1, channelId),
        what: 'ratchet, DH step, changed ratchet key',
      );
      expect(alice.toJson(), before);

      // The genuine message still decrypts, and the session still sends from
      // its untouched bootstrap state before that.
      final again = RatchetSession.fromJson(before);
      expectMessage(await alice.decrypt(b0, channelId), b[0]);
      expectMessage(await again.decrypt(b0, channelId), b[0]);
      expect(_stateOf(alice)['nr'], 1);
    });

    test('fixed: a broken tag on the message that would store skipped keys '
        'of the old chain', () async {
      final c = await conversation();
      final before = c.bob.toJson();
      await expectAuthenticationFailure(
        () => c.bob.decrypt(lastByteFlipped(c.envelopesA[3]), channelId),
        what: 'ratchet, DH step with skipped keys, tampered tag',
      );
      expect(c.bob.toJson(), before, reason: 'no skipped key was kept');
      // A changed PN (the header is authenticated).
      await expectAuthenticationFailure(
        () => c.bob.decrypt(
          Uint8List.fromList(c.envelopesA[3])..[36] ^= 1,
          channelId,
        ),
        what: 'ratchet, DH step with skipped keys, changed PN',
      );
      expect(c.bob.toJson(), before);
      expectMessage(await c.bob.decrypt(c.envelopesA[3], channelId), a[3]);
      expect(_stateOf(c.bob)['skipped'], hasLength(2));
    });

    test('fixed: a gap above the limit on the NEW chain — 513 is refused '
        'after the DH step, 512 is accepted', () async {
      final alice = await creator();
      final bob = await joiner();
      final envelopes = <Uint8List>[];
      for (var i = 0; i < 514; i++) {
        envelopes.add(await bob.encrypt(b[i % 3], channelId));
      }
      expect(RefEnvelopeV4(envelopes[513]).chainCounter, 513);
      final beforeJson = alice.toJson();

      Object? thrown;
      try {
        await alice.decrypt(envelopes[513], channelId);
      } catch (e) {
        thrown = e;
      }
      expect(thrown, isA<RatchetException>());
      expect(
        thrown.toString(),
        endsWith(
          ': gap of 513 messages exceeds the maximum of 512 skipped keys',
        ),
      );
      expect(alice.toJson(), beforeJson);

      // One less is within the limit: 512 keys are stored under bob's key.
      final before = _stateOf(alice);
      expectMessage(await alice.decrypt(envelopes[512], channelId), b[512 % 3]);
      final after = _withoutTs(alice);
      expect(after['skipped'], hasLength(512));
      expect(
        after,
        await refStateAfterDhStep(
          before: before,
          envelope: RefEnvelopeV4(envelopes[512]),
          freshPrivate: unhex(after['ownPriv'] as String),
        ),
      );
      // First, last and the following message.
      expectMessage(await alice.decrypt(envelopes[0], channelId), b[0]);
      expectMessage(await alice.decrypt(envelopes[511], channelId), b[511 % 3]);
      expectMessage(await alice.decrypt(envelopes[513], channelId), b[513 % 3]);
      expect(_stateOf(alice)['skipped'], hasLength(510));
      expect(_stateOf(alice)['nr'], 514);
    });

    test('fixed: a gap above the limit on the OLD chain (PN) is refused '
        'before the DH step; 512 is accepted', () async {
      final alice = await creator();
      final bob = await joiner();
      final onBootChain = <Uint8List>[];
      for (var i = 0; i < 514; i++) {
        onBootChain.add(await alice.encrypt(a[i % 4], channelId));
      }
      await alice.decrypt(await bob.encrypt(b[0], channelId), channelId);
      final next = await alice.encrypt(a[0], channelId);
      expect(RefEnvelopeV4(next).previousChainLength, 514);
      expect(RefEnvelopeV4(next).chainCounter, 0);

      final beforeJson = bob.toJson();
      Object? thrown;
      try {
        await bob.decrypt(next, channelId);
      } catch (e) {
        thrown = e;
      }
      expect(thrown, isA<RatchetException>());
      expect(
        thrown.toString(),
        endsWith(
          ': gap of 514 messages exceeds the maximum of 512 skipped keys',
        ),
      );
      expect(bob.toJson(), beforeJson);

      // After two more messages of the old chain the gap is 512.
      expectMessage(await bob.decrypt(onBootChain[0], channelId), a[0]);
      expectMessage(await bob.decrypt(onBootChain[1], channelId), a[1]);
      final before = _stateOf(bob);
      expectMessage(await bob.decrypt(next, channelId), a[0]);
      final after = _withoutTs(bob);
      expect(after['skipped'], hasLength(512));
      expect((after['skipped'] as List).first, {
        'pub': hex(boot.bootPublic),
        'n': 2,
        'mk': hex(refRatchetMessageKey(refRatchetChainAt(boot.bootChain, 2))),
      });
      expect(((after['skipped'] as List).last as Map)['n'], 513);
      expect(
        after,
        await refStateAfterDhStep(
          before: before,
          envelope: RefEnvelopeV4(next),
          freshPrivate: unhex(after['ownPriv'] as String),
        ),
      );
      expectMessage(await bob.decrypt(onBootChain[513], channelId), a[513 % 4]);
      expectMessage(await bob.decrypt(onBootChain[2], channelId), a[2]);
      expect(_stateOf(bob)['skipped'], hasLength(510));
    });
  });
}
