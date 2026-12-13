// Golden tests, format (d): the skipped-key store of a group session across
// a key rotation — T189 / MS-CA phase 1. See test/golden/README.md. These
// tests must stay unchanged and green while the light client's cryptography
// moves behind ports.
//
// `group_e2e_golden_test.dart` pins a counter gap inside the current epoch
// and one late message to an archived epoch whose chain had no gap. This
// file pins what that one leaves out:
//
// - skipped keys that are still open when the epoch is archived move into
//   the archive and serve late messages from there;
// - a late message to an archived epoch that itself skips counters stores
//   the keys in the ARCHIVED chain, not in the current one;
// - a gap in the new epoch and in the archived epoch at the same time;
// - the limit: a gap of 512 is accepted, 513 is not;
// - a refused message (replay, broken inner tag after a gap) moves nothing.
import 'dart:convert';
import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/group_crypto.dart';
import 'package:test/test.dart';

import 'support/auth_failure.dart';
import 'support/golden_file.dart';
import 'support/reference_crypto.dart';
import 'support/reference_group.dart';
import 'support/reference_ratchet.dart'
    show farFutureMs, groupStateWithFarFutureTs, groupStateWithoutTs;

Map<String, dynamic> _withoutTs(GroupCryptoSession session) =>
    groupStateWithoutTs(session.toJson());

void main() {
  final golden = GoldenFile('group_skipped');
  tearDownAll(golden.saveIfRecording);

  const groupId =
      '9f3c2b1a0d4e5f60718293a4b5c6d7e8f9a0b1c2d3e4f5061728394a5b6c7d8e';
  final secret1 = pattern(32, 0x61, 7);
  final secret2 = pattern(32, 0x1d, 11);
  final aliceSeed = pattern(32, 0x01, 3);
  final bobSeed = pattern(32, 0x02, 5);
  final carolSeed = pattern(32, 0x03, 9);

  late Uint8List alice; // member id = Ed25519 verify key
  late Uint8List bob;
  late Uint8List carol;
  late List<String> members1; // epoch 1
  late List<String> members2; // epoch 2: carol removed
  setUpAll(() async {
    alice = await refEd25519Public(aliceSeed);
    bob = await refEd25519Public(bobSeed);
    carol = await refEd25519Public(carolSeed);
    members1 = [hex(alice), hex(bob), hex(carol)];
    members2 = [hex(alice), hex(bob)];
  });

  Uint8List plaintext(String name) =>
      Uint8List.fromList(utf8.encode('group message $name — ä€'));

  Future<GroupCryptoSession> sessionAtEpoch1() async {
    final session = GroupCryptoSession.empty(groupId);
    expect(await session.installEpoch(1, secret1, members1), isTrue);
    return session;
  }

  /// The state the reference expects: alice's chain of the current epoch
  /// [epoch] at [next] with keys kept for [skipped]; if [archived] is given,
  /// epoch 1 sits in the archive with alice's chain at `archived.next` and
  /// keys kept for `archived.skipped`.
  Map<String, dynamic> expectedState({
    required int epoch,
    required int next,
    List<int> skipped = const [],
    ({int next, List<int> skipped})? archived,
  }) {
    final secret = epoch == 1 ? secret1 : secret2;
    return {
      'v': 1,
      'epoch': epoch,
      'ko': hex(refOuterKey(secret)),
      'chains': {
        hex(alice): refChainState(secret, alice, next, skipped: skipped),
        hex(bob): refChainState(secret, bob, 0),
        if (epoch == 1) hex(carol): refChainState(secret, carol, 0),
      },
      'archive': {
        if (archived != null)
          '1': {
            'ko': hex(refOuterKey(secret1)),
            'chains': {
              hex(alice): refChainState(
                secret1,
                alice,
                archived.next,
                skipped: archived.skipped,
              ),
              hex(bob): refChainState(secret1, bob, 0),
              hex(carol): refChainState(secret1, carol, 0),
            },
          },
      },
    };
  }

  /// The steps after the rotation, in delivery order: envelope name, and the
  /// state the reference expects after it.
  List<(String, Map<String, dynamic>)> lateDeliveries() => [
    // A gap in the new epoch.
    (
      'f1',
      expectedState(
        epoch: 2,
        next: 2,
        skipped: [0],
        archived: (next: 4, skipped: [1, 2]),
      ),
    ),
    // Served from a key that was skipped BEFORE the rotation.
    (
      'e2',
      expectedState(
        epoch: 2,
        next: 2,
        skipped: [0],
        archived: (next: 4, skipped: [1]),
      ),
    ),
    // A late message that itself skips one: the key lands in the archive.
    (
      'e5',
      expectedState(
        epoch: 2,
        next: 2,
        skipped: [0],
        archived: (next: 6, skipped: [1, 4]),
      ),
    ),
    (
      'e4',
      expectedState(
        epoch: 2,
        next: 2,
        skipped: [0],
        archived: (next: 6, skipped: [1]),
      ),
    ),
    (
      'e1',
      expectedState(
        epoch: 2,
        next: 2,
        skipped: [0],
        archived: (next: 6, skipped: []),
      ),
    ),
    ('f0', expectedState(epoch: 2, next: 2, archived: (next: 6, skipped: []))),
  ];

  Future<void> expectOpens(
    GroupCryptoSession session,
    List<int> envelope,
    String name,
  ) async {
    final result = await session.decrypt(envelope);
    expect(hex(result.plaintext), hex(plaintext(name)), reason: name);
    expect(result.senderMemberIdHex, hex(alice), reason: name);
    expect(result.epoch, name.startsWith('e') ? 1 : 2, reason: name);
  }

  /// Envelope [name] (`e0`…`e5` in epoch 1, `f0`/`f1` in epoch 2) as the
  /// reference builds it — every random input fixed.
  Future<Uint8List> referenceEnvelope(String name) {
    final counter = int.parse(name.substring(1));
    final epoch1 = name.startsWith('e');
    return refGroupEnvelope(
      groupId: groupId,
      epoch: epoch1 ? 1 : 2,
      secret: epoch1 ? secret1 : secret2,
      memberSeed: aliceSeed,
      counter: counter,
      innerNonce: pattern(12, (epoch1 ? 0x20 : 0x60) + counter, 3),
      outerNonce: pattern(12, (epoch1 ? 0xa0 : 0xe0) + counter, 5),
      plaintext: plaintext(name),
    );
  }

  /// A v5 envelope of alice whose outer layer and sender signature are valid
  /// but whose inner ciphertext was sealed under a wrong message key.
  Future<Uint8List> envelopeWithBrokenInnerTag({
    required int epoch,
    required int counter,
  }) async {
    final secret = epoch == 1 ? secret1 : secret2;
    final innerNonce = pattern(12, 0x90, 3);
    final outerNonce = pattern(12, 0x91, 5);
    final aad = refInnerAad(groupId, epoch, alice, counter);
    final innerCt = await refGcmSeal(
      key: pattern(32, 0xee, 1),
      nonce: innerNonce,
      plaintext: plaintext('never delivered'),
      aad: aad,
    );
    final signature = await refEd25519Sign(
      aliceSeed,
      cat([aad, innerNonce, innerCt]),
    );
    return cat([
      [0x05],
      u32(epoch),
      outerNonce,
      await refGcmSeal(
        key: refOuterKey(secret),
        nonce: outerNonce,
        plaintext: cat([alice, u32(counter), innerNonce, innerCt, signature]),
        aad: utf8.encode(groupId),
      ),
    ]);
  }

  group('skipped keys across a rotation', () {
    test('reference: open keys move into the archive, late messages are '
        'served from it and store their own skipped keys there', () async {
      final session = await sessionAtEpoch1();
      await expectOpens(session, await referenceEnvelope('e0'), 'e0');
      await expectOpens(session, await referenceEnvelope('e3'), 'e3');
      expect(
        _withoutTs(session),
        expectedState(epoch: 1, next: 4, skipped: [1, 2]),
      );

      expect(await session.installEpoch(2, secret2, members2), isTrue);
      expect(
        _withoutTs(session),
        expectedState(epoch: 2, next: 0, archived: (next: 4, skipped: [1, 2])),
      );
      // The persisted shape of an archived epoch that holds skipped keys.
      final archived =
          ((jsonDecode(session.toJson()) as Map)['archive'] as Map)['1'] as Map;
      expect(archived.keys.toList(), ['ko', 'chains', 'ts']);
      final archivedChain = (archived['chains'] as Map)[hex(alice)] as Map;
      expect(archivedChain.keys.toList(), ['ck', 'n', 'skipped']);
      expect(((archivedChain['skipped'] as List).first as Map).keys.toList(), [
        'n',
        'mk',
        'ts',
      ]);

      for (final (name, expected) in lateDeliveries()) {
        await expectOpens(session, await referenceEnvelope(name), name);
        expect(_withoutTs(session), expected, reason: 'state after $name');
      }

      // Every key served exactly once; a refusal moves nothing.
      final settled = session.toJson();
      for (final name in ['e1', 'e2', 'e5', 'f0', 'f1']) {
        await expectLater(
          session.decrypt(await referenceEnvelope(name)),
          throwsA(isA<GroupCryptoException>()),
          reason: 'replay of $name',
        );
      }
      expect(session.toJson(), settled);
    });

    test('fixed: a broken inner tag behind a gap stores no skipped key — in '
        'the current and in the archived epoch', () async {
      final session = await sessionAtEpoch1();
      await expectOpens(session, await referenceEnvelope('e0'), 'e0');
      var before = session.toJson();
      await expectAuthenticationFailure(
        () async => session.decrypt(
          await envelopeWithBrokenInnerTag(epoch: 1, counter: 3),
        ),
        what: 'group, inner tag behind a gap',
      );
      expect(session.toJson(), before);

      expect(await session.installEpoch(2, secret2, members2), isTrue);
      before = session.toJson();
      await expectAuthenticationFailure(
        () async => session.decrypt(
          await envelopeWithBrokenInnerTag(epoch: 1, counter: 3),
        ),
        what: 'group, inner tag behind a gap, archived epoch',
      );
      await expectAuthenticationFailure(
        () async => session.decrypt(
          await envelopeWithBrokenInnerTag(epoch: 2, counter: 2),
        ),
        what: 'group, inner tag behind a gap, epoch 2',
      );
      expect(session.toJson(), before);

      // The genuine messages behind the same gaps still open.
      await expectOpens(session, await referenceEnvelope('e3'), 'e3');
      await expectOpens(session, await referenceEnvelope('f1'), 'f1');
      expect(
        _withoutTs(session),
        expectedState(
          epoch: 2,
          next: 2,
          skipped: [0],
          archived: (next: 4, skipped: [1, 2]),
        ),
      );
    });

    test('fixed: only the exact archived epoch is looked up — an epoch that '
        'was never installed is unknown, whatever its neighbours', () async {
      final session = await sessionAtEpoch1();
      // Straight from epoch 1 to epoch 3: epoch 2 never existed here.
      expect(await session.installEpoch(3, secret2, members2), isTrue);
      final before = session.toJson();
      for (final epoch in [0, 2, 4]) {
        final envelope = await refGroupEnvelope(
          groupId: groupId,
          epoch: epoch,
          secret: epoch == 4 ? secret2 : secret1,
          memberSeed: aliceSeed,
          counter: 0,
          innerNonce: pattern(12, 0x41, 3),
          outerNonce: pattern(12, 0x42, 5),
          plaintext: plaintext('e0'),
        );
        Object? thrown;
        try {
          await session.decrypt(envelope);
        } catch (e) {
          thrown = e;
        }
        expect(
          thrown,
          isA<GroupUnknownEpochException>(),
          reason: 'epoch $epoch',
        );
        expect((thrown! as GroupUnknownEpochException).epoch, epoch);
      }
      expect(session.toJson(), before);
      // Epoch 1 is still served from the archive.
      await expectOpens(session, await referenceEnvelope('e0'), 'e0');
    });

    test('fixed: a gap of 513 is refused, 512 is accepted', () async {
      Future<Uint8List> at(int counter) => refGroupEnvelope(
        groupId: groupId,
        epoch: 1,
        secret: secret1,
        memberSeed: aliceSeed,
        counter: counter,
        innerNonce: pattern(12, 0x31, 3),
        outerNonce: pattern(12, 0x32 + (counter & 0x3f), 5),
        plaintext: plaintext('e$counter'),
      );
      final session = await sessionAtEpoch1();
      final before = session.toJson();
      Object? thrown;
      try {
        await session.decrypt(await at(513));
      } catch (e) {
        thrown = e;
      }
      expect(thrown, isA<GroupCryptoException>());
      expect(
        thrown.toString(),
        endsWith(
          ': gap of 513 messages exceeds the maximum of 512 skipped keys',
        ),
      );
      expect(session.toJson(), before);

      await expectOpens(session, await at(512), 'e512');
      final chain =
          (_withoutTs(session)['chains'] as Map)[hex(alice)]
              as Map<String, dynamic>;
      // The reference's chain, stepped once through all 513 counters.
      var chainKey = refChainSeed(secret1, alice);
      final expectedSkipped = <Map<String, dynamic>>[];
      for (var n = 0; n < 512; n++) {
        expectedSkipped.add({'n': n, 'mk': hex(refGroupMessageKey(chainKey))});
        chainKey = refGroupChainStep(chainKey);
      }
      expect(chain, {
        'ck': hex(refGroupChainStep(chainKey)),
        'n': 513,
        'skipped': expectedSkipped,
      });
      await expectOpens(session, await at(0), 'e0');
      await expectOpens(session, await at(511), 'e511');
      await expectOpens(session, await at(513), 'e513');
    });
  });

  group('persisted sessions and stored envelopes of main', () {
    // Produced once on main (record mode): alice sends e0..e5 in epoch 1 and
    // f0, f1 in epoch 2; bob reads e0 and e3, rotates, and then gets the
    // rest in the order of `lateDeliveries`.
    Future<Map<String, dynamic>> frozenConversation() {
      return golden.frozen<Map<String, dynamic>>('conversation', () async {
        final a = await sessionAtEpoch1();
        final b = await sessionAtEpoch1();
        final out = <String, dynamic>{};
        Future<String> send(String name) async => hex(
          await a.encrypt(
            plaintext(name),
            myMemberIdHex: hex(alice),
            mySignSeed: aliceSeed,
          ),
        );
        for (var i = 0; i < 6; i++) {
          out['e$i'] = await send('e$i');
        }
        await a.installEpoch(2, secret2, members2);
        out['f0'] = await send('f0');
        out['f1'] = await send('f1');

        await b.decrypt(unhex(out['e0'] as String));
        await b.decrypt(unhex(out['e3'] as String));
        out['bobAfterGap'] = groupStateWithFarFutureTs(b.toJson());
        await b.installEpoch(2, secret2, members2);
        out['bobRotated'] = groupStateWithFarFutureTs(b.toJson());
        for (final (name, _) in lateDeliveries()) {
          await b.decrypt(unhex(out[name] as String));
          out['bobAfter_$name'] = groupStateWithFarFutureTs(b.toJson());
        }
        return out;
      });
    }

    const stateNames = [
      'bobAfterGap', 'bobRotated', 'bobAfter_f1', 'bobAfter_e2', //
      'bobAfter_e5', 'bobAfter_e4', 'bobAfter_e1', 'bobAfter_f0',
    ];

    test('frozen: the stored sessions load, re-serialise identically and are '
        'what the reference expects', () async {
      final fx = await frozenConversation();
      for (final name in stateNames) {
        final stored = fx[name] as String;
        expect(
          GroupCryptoSession.fromJson(groupId, stored).toJson(),
          stored,
          reason: '$name: fromJson → toJson must be the identity',
        );
      }
      expect(
        groupStateWithoutTs(fx['bobAfterGap'] as String),
        expectedState(epoch: 1, next: 4, skipped: [1, 2]),
      );
      expect(
        groupStateWithoutTs(fx['bobRotated'] as String),
        expectedState(epoch: 2, next: 0, archived: (next: 4, skipped: [1, 2])),
      );
      for (final (name, expected) in lateDeliveries()) {
        expect(
          groupStateWithoutTs(fx['bobAfter_$name'] as String),
          expected,
          reason: name,
        );
      }
      // Every wall-clock field of a frozen state is the far-future constant.
      final rotated = jsonDecode(fx['bobRotated'] as String) as Map;
      final archived = (rotated['archive'] as Map)['1'] as Map;
      expect(archived['ts'], farFutureMs);
      expect(
        [
          for (final s
              in ((archived['chains'] as Map)[hex(alice)] as Map)['skipped']
                  as List)
            (s as Map)['ts'],
        ],
        [farFutureMs, farFutureMs],
      );
    });

    test('frozen: the session main stored with open skipped keys archives '
        'them on the rotation', () async {
      final fx = await frozenConversation();
      final session = GroupCryptoSession.fromJson(
        groupId,
        fx['bobAfterGap'] as String,
      );
      expect(await session.installEpoch(2, secret2, members2), isTrue);
      expect(
        _withoutTs(session),
        groupStateWithoutTs(fx['bobRotated'] as String),
      );
      // The skipped keys kept their own (frozen) time stamps.
      final archived =
          ((jsonDecode(session.toJson()) as Map)['archive'] as Map)['1'] as Map;
      expect(
        ((archived['chains'] as Map)[hex(alice)] as Map)['skipped'],
        ((((jsonDecode(fx['bobRotated'] as String) as Map)['archive']
                    as Map)['1']
                as Map)['chains']
            as Map)[hex(alice)]['skipped'],
      );
    });

    test('frozen: the rotated session of main opens the stored envelopes in '
        'the stored order and reaches the stored states', () async {
      final fx = await frozenConversation();
      final session = GroupCryptoSession.fromJson(
        groupId,
        fx['bobRotated'] as String,
      );
      for (final (name, _) in lateDeliveries()) {
        await expectOpens(session, unhex(fx[name] as String), name);
        expect(
          _withoutTs(session),
          groupStateWithoutTs(fx['bobAfter_$name'] as String),
          reason: 'state after $name',
        );
      }

      // From each stored state on its own: the next stored envelope.
      final order = [for (final (name, _) in lateDeliveries()) name];
      for (var i = 1; i < order.length; i++) {
        final from = GroupCryptoSession.fromJson(
          groupId,
          fx['bobAfter_${order[i - 1]}'] as String,
        );
        await expectOpens(from, unhex(fx[order[i]] as String), order[i]);
        final expected = fx['bobAfter_${order[i]}'] as String;
        if (order[i] == 'e5') {
          // The one step that stores a key with a fresh time stamp.
          expect(_withoutTs(from), groupStateWithoutTs(expected));
        } else {
          // Served from the store: deterministic, byte for byte.
          expect(from.toJson(), expected, reason: 'state after ${order[i]}');
        }
      }

      // The reference opens what main sealed.
      for (final name in ['e1', 'e4', 'e5', 'f0']) {
        final opened = await refOpenGroupEnvelope(
          unhex(fx[name] as String),
          groupId: groupId,
          secret: name.startsWith('e') ? secret1 : secret2,
          memberSeed: aliceSeed,
        );
        expect(opened.counter, int.parse(name.substring(1)));
        expect(hex(opened.plaintext), hex(plaintext(name)));
      }
    });
  });
}
