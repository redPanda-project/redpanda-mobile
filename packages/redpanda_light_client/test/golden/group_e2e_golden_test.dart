// Golden tests, format (d): group envelopes (E2E) — epoch sender keys,
// envelope v5, sealed controls v6 and the persisted session — T189 / MS-CA
// phase 1. See test/golden/README.md. These tests must stay unchanged and
// green while the light client's cryptography moves behind ports.
import 'dart:convert';
import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/group_crypto.dart';
import 'package:test/test.dart';

import 'support/golden_file.dart';
import 'support/reference_crypto.dart';

// --- reference: the key schedule of a group epoch, written out ------------

/// `K_out = HKDF(secret, no salt, "ms08-outer-v1")`.
Uint8List refOuterKey(List<int> secret) =>
    refHkdf(ikm: secret, salt: const [], info: 'ms08-outer-v1', length: 32);

/// `ck_0(M) = HKDF(secret, salt = member id, "ms08-chain-v1")`.
Uint8List refChainSeed(List<int> secret, List<int> memberId) =>
    refHkdf(ikm: secret, salt: memberId, info: 'ms08-chain-v1', length: 32);

Uint8List refGroupMessageKey(List<int> chainKey) =>
    refHkdf(ikm: chainKey, salt: const [], info: 'ms08-msg-v1', length: 32);

Uint8List refGroupChainStep(List<int> chainKey) =>
    refHkdf(ikm: chainKey, salt: const [], info: 'ms08-adv-v1', length: 32);

/// Chain key of [memberId] after [steps] messages.
Uint8List refChainAt(List<int> secret, List<int> memberId, int steps) {
  var chain = refChainSeed(secret, memberId);
  for (var i = 0; i < steps; i++) {
    chain = refGroupChainStep(chain);
  }
  return chain;
}

/// One persisted sender chain as the reference expects it (without the
/// wall-clock `ts` of skipped keys): chain at [next], keys kept for the
/// [skipped] counters.
Map<String, dynamic> refChainState(
  List<int> secret,
  List<int> memberId,
  int next, {
  List<int> skipped = const [],
}) => {
  'ck': hex(refChainAt(secret, memberId, next)),
  'n': next,
  'skipped': [
    for (final n in skipped)
      {'n': n, 'mk': hex(refGroupMessageKey(refChainAt(secret, memberId, n)))},
  ],
};

/// Inner AAD: `utf8(group id) ‖ epoch (4 BE) ‖ member id ‖ N (4 BE)`.
Uint8List refInnerAad(
  String groupId,
  int epoch,
  List<int> memberId,
  int counter,
) => cat([utf8.encode(groupId), u32(epoch), memberId, u32(counter)]);

/// A v5 envelope as the reference builds it — every random input explicit.
Future<Uint8List> refGroupEnvelope({
  required String groupId,
  required int epoch,
  required List<int> secret,
  required List<int> memberSeed,
  required int counter,
  required List<int> innerNonce,
  required List<int> outerNonce,
  required List<int> plaintext,
}) async {
  final memberId = await refEd25519Public(memberSeed);
  final aad = refInnerAad(groupId, epoch, memberId, counter);
  final innerCt = await refGcmSeal(
    key: refGroupMessageKey(refChainAt(secret, memberId, counter)),
    nonce: innerNonce,
    plaintext: plaintext,
    aad: aad,
  );
  final signature = await refEd25519Sign(
    memberSeed,
    cat([aad, innerNonce, innerCt]),
  );
  final inner = cat([memberId, u32(counter), innerNonce, innerCt, signature]);
  final outerCt = await refGcmSeal(
    key: refOuterKey(secret),
    nonce: outerNonce,
    plaintext: inner,
    aad: utf8.encode(groupId),
  );
  return cat([
    [0x05],
    u32(epoch),
    outerNonce,
    outerCt,
  ]);
}

/// What the reference reads out of a v5 envelope.
class RefGroupEnvelope {
  RefGroupEnvelope({
    required this.epoch,
    required this.memberId,
    required this.counter,
    required this.innerNonce,
    required this.signature,
    required this.plaintext,
  });
  final int epoch;
  final Uint8List memberId;
  final int counter;
  final Uint8List innerNonce;
  final Uint8List signature;
  final Uint8List plaintext;
}

/// Opens a v5 envelope with the reference alone and checks its layout and
/// the sender signature (exact bytes — Ed25519 is deterministic).
Future<RefGroupEnvelope> refOpenGroupEnvelope(
  List<int> envelope, {
  required String groupId,
  required List<int> secret,
  required List<int> memberSeed,
}) async {
  expect(envelope[0], 0x05, reason: 'envelope version');
  final epoch = ByteData.sublistView(
    Uint8List.fromList(envelope.sublist(1, 5)),
  ).getUint32(0);
  final inner = await refGcmOpen(
    key: refOuterKey(secret),
    nonce: envelope.sublist(5, 17),
    ciphertextWithTag: envelope.sublist(17),
    aad: utf8.encode(groupId),
  );
  // inner: [member_id 32][N 4][nonce 12][ct + tag][sig 64]
  final memberId = inner.sublist(0, 32);
  expect(hex(memberId), hex(await refEd25519Public(memberSeed)));
  final counter = ByteData.sublistView(inner, 32, 36).getUint32(0);
  final innerNonce = inner.sublist(36, 48);
  final innerCt = inner.sublist(48, inner.length - 64);
  final signature = inner.sublist(inner.length - 64);
  final aad = refInnerAad(groupId, epoch, memberId, counter);
  final signed = cat([aad, innerNonce, innerCt]);
  expect(
    hex(signature),
    hex(await refEd25519Sign(memberSeed, signed)),
    reason: 'sender signature over AAD ‖ nonce ‖ ct',
  );
  expect(await refEd25519Verify(memberId, signed, signature), isTrue);
  final plaintext = await refGcmOpen(
    key: refGroupMessageKey(refChainAt(secret, memberId, counter)),
    nonce: innerNonce,
    ciphertextWithTag: innerCt,
    aad: aad,
  );
  expect(
    envelope.length,
    plaintext.length + 161,
    reason: 'fixed envelope overhead',
  );
  return RefGroupEnvelope(
    epoch: epoch,
    memberId: memberId,
    counter: counter,
    innerNonce: innerNonce,
    signature: signature,
    plaintext: plaintext,
  );
}

/// Sealed control v6 as the reference builds it:
/// `[0x06][eph_pub 32][nonce 12][ct + tag]`,
/// key = HKDF(X25519(eph, member), salt = eph_pub, "ms08-sealed-v1"),
/// AAD = utf8(group id).
Future<Uint8List> refSeal({
  required List<int> ephemeralPrivate,
  required List<int> memberPublic,
  required List<int> nonce,
  required List<int> plaintext,
  required String groupId,
}) async {
  final ephemeralPublic = await refX25519Public(ephemeralPrivate);
  final key = refHkdf(
    ikm: await refX25519(ephemeralPrivate, memberPublic),
    salt: ephemeralPublic,
    info: 'ms08-sealed-v1',
    length: 32,
  );
  return cat([
    [0x06],
    ephemeralPublic,
    nonce,
    await refGcmSeal(
      key: key,
      nonce: nonce,
      plaintext: plaintext,
      aad: utf8.encode(groupId),
    ),
  ]);
}

Future<Uint8List> refUnseal(
  List<int> box, {
  required List<int> memberPrivate,
  required String groupId,
}) async {
  expect(box[0], 0x06, reason: 'sealed control version');
  final ephemeralPublic = box.sublist(1, 33);
  final key = refHkdf(
    ikm: await refX25519(memberPrivate, ephemeralPublic),
    salt: ephemeralPublic,
    info: 'ms08-sealed-v1',
    length: 32,
  );
  return refGcmOpen(
    key: key,
    nonce: box.sublist(33, 45),
    ciphertextWithTag: box.sublist(45),
    aad: utf8.encode(groupId),
  );
}

/// Far in the future (2100-01-01): skipped keys and archived epochs carry a
/// wall-clock time and are pruned 30 days later, so a frozen state must not
/// hold a real one.
const int farFutureMs = 4102444800000;

void _eachTimestamped(
  Map<String, dynamic> state,
  void Function(Map<String, dynamic> holder) visit,
) {
  void chains(Map<String, dynamic> raw) {
    for (final chain in raw.values) {
      for (final s in (chain as Map<String, dynamic>)['skipped'] as List) {
        visit(s as Map<String, dynamic>);
      }
    }
  }

  chains(state['chains'] as Map<String, dynamic>);
  for (final archived in (state['archive'] as Map<String, dynamic>).values) {
    visit(archived as Map<String, dynamic>);
    chains(archived['chains'] as Map<String, dynamic>);
  }
}

String withFarFutureTs(String stateJson) {
  final map = jsonDecode(stateJson) as Map<String, dynamic>;
  _eachTimestamped(map, (holder) => holder['ts'] = farFutureMs);
  return jsonEncode(map);
}

/// The persisted state without its wall-clock fields.
Map<String, dynamic> withoutTs(String stateJson) {
  final map = jsonDecode(stateJson) as Map<String, dynamic>;
  _eachTimestamped(map, (holder) => holder.remove('ts'));
  return map;
}

void main() {
  final golden = GoldenFile('group_e2e');
  tearDownAll(golden.saveIfRecording);

  const groupId =
      '9f3c2b1a0d4e5f60718293a4b5c6d7e8f9a0b1c2d3e4f5061728394a5b6c7d8e';
  final secret1 = pattern(32, 0x61, 7);
  final secret2 = pattern(32, 0x1d, 11);
  final aliceSeed = pattern(32, 0x01, 3);
  final bobSeed = pattern(32, 0x02, 5);
  final carolSeed = pattern(32, 0x03, 9);
  final bobX25519Private = pattern(32, 0x58, 13);

  late Uint8List alice; // member id = Ed25519 verify key
  late Uint8List bob;
  late Uint8List carol;
  late Uint8List bobX25519Public;
  late List<String> members1; // epoch 1
  late List<String> members2; // epoch 2: carol removed
  setUpAll(() async {
    alice = await refEd25519Public(aliceSeed);
    bob = await refEd25519Public(bobSeed);
    carol = await refEd25519Public(carolSeed);
    bobX25519Public = await refX25519Public(bobX25519Private);
    members1 = [hex(alice), hex(bob), hex(carol)];
    members2 = [hex(alice), hex(bob)];
  });

  final messages = [
    for (var i = 0; i < 5; i++)
      Uint8List.fromList(utf8.encode('group message $i — ä€')),
  ];

  Future<GroupCryptoSession> sessionAtEpoch1() async {
    final session = GroupCryptoSession.empty(groupId);
    expect(await session.installEpoch(1, secret1, members1), isTrue);
    return session;
  }

  /// The state right after installing epoch 1, as the reference expects it —
  /// the persisted format spelled out, field order included.
  String expectedEpoch1State() {
    String chain(Uint8List member) =>
        '"${hex(member)}":{"ck":"${hex(refChainSeed(secret1, member))}",'
        '"n":0,"skipped":[]}';
    return '{"v":1,"epoch":1,"ko":"${hex(refOuterKey(secret1))}",'
        '"chains":{${chain(alice)},${chain(bob)},${chain(carol)}},'
        '"archive":{}}';
  }

  group('epoch install', () {
    test('fixed: derived keys and persisted state, byte for byte', () async {
      final empty = GroupCryptoSession.empty(groupId);
      expect(empty.epoch, 0);
      expect(empty.hasEpoch, isFalse);
      expect(
        empty.toJson(),
        '{"v":1,"epoch":0,"ko":null,"chains":{},"archive":{}}',
      );

      final session = await sessionAtEpoch1();
      expect(session.epoch, 1);
      expect(session.hasEpoch, isTrue);
      expect(session.toJson(), expectedEpoch1State());
      golden.pin('epoch1.outerKey', hex(refOuterKey(secret1)));
      golden.pin('epoch1.chainSeed.alice', hex(refChainSeed(secret1, alice)));
      golden.pin('epoch1.state', session.toJson());
      golden.pin('members', members1);

      // An epoch at or below the current one is ignored.
      expect(await session.installEpoch(1, secret2, members2), isFalse);
      expect(session.toJson(), expectedEpoch1State());
      await expectLater(
        session.installEpoch(2, pattern(31, 0), members2),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('fixed: the next epoch archives the previous one', () async {
      final session = await sessionAtEpoch1();
      expect(await session.installEpoch(2, secret2, members2), isTrue);
      expect(session.epoch, 2);
      expect(withoutTs(session.toJson()), {
        'v': 1,
        'epoch': 2,
        'ko': hex(refOuterKey(secret2)),
        'chains': {
          hex(alice): refChainState(secret2, alice, 0),
          hex(bob): refChainState(secret2, bob, 0),
        },
        'archive': {
          '1': {
            'ko': hex(refOuterKey(secret1)),
            'chains': {
              hex(alice): refChainState(secret1, alice, 0),
              hex(bob): refChainState(secret1, bob, 0),
              hex(carol): refChainState(secret1, carol, 0),
            },
          },
        },
      });
      golden.pin('epoch2.stateWithoutTs', withoutTs(session.toJson()));
    });
  });

  group('envelope v5', () {
    test('fixed: constants', () {
      expect(GroupCryptoSession.versionGroupMessage, 0x05);
      expect(GroupCryptoSession.versionSealedControl, 0x06);
      expect(GroupCryptoSession.envelopeOverhead, 161);
    });

    test(
      'reference: encrypt is opened by the reference, signature exact',
      () async {
        final session = await sessionAtEpoch1();
        for (var i = 0; i < 3; i++) {
          final envelope = await session.encrypt(
            messages[i],
            myMemberIdHex: hex(alice),
            mySignSeed: aliceSeed,
          );
          final opened = await refOpenGroupEnvelope(
            envelope,
            groupId: groupId,
            secret: secret1,
            memberSeed: aliceSeed,
          );
          expect(opened.epoch, 1);
          expect(opened.counter, i);
          expect(hex(opened.plaintext), hex(messages[i]));
          expect(
            envelope.length,
            messages[i].length + GroupCryptoSession.envelopeOverhead,
          );
          // The own chain advanced by exactly one step; nothing else moved.
          expect(withoutTs(session.toJson()), {
            'v': 1,
            'epoch': 1,
            'ko': hex(refOuterKey(secret1)),
            'chains': {
              hex(alice): refChainState(secret1, alice, i + 1),
              hex(bob): refChainState(secret1, bob, 0),
              hex(carol): refChainState(secret1, carol, 0),
            },
            'archive': <String, dynamic>{},
          });
        }
        // A sender without a chain in the epoch cannot send.
        await expectLater(
          session.encrypt(
            messages[0],
            myMemberIdHex: hex(pattern(32, 0xee)),
            mySignSeed: aliceSeed,
          ),
          throwsA(isA<StateError>()),
        );
      },
    );

    test('fixed + frozen: reference-built envelopes are byte-exact and '
        'decrypt, in and out of order', () async {
      Future<Uint8List> envelope(int counter) => refGroupEnvelope(
        groupId: groupId,
        epoch: 1,
        secret: secret1,
        memberSeed: aliceSeed,
        counter: counter,
        innerNonce: pattern(12, 0x10 + counter, 3),
        outerNonce: pattern(12, 0x90 + counter, 5),
        plaintext: messages[counter],
      );
      final stored = (await golden.frozen<List<dynamic>>(
        'v5.byReference',
        () async => [for (var i = 0; i < 4; i++) hex(await envelope(i))],
      )).cast<String>();
      for (var i = 0; i < 4; i++) {
        expect(stored[i], hex(await envelope(i)), reason: 'envelope $i');
      }

      final session = await sessionAtEpoch1();
      Future<void> expectOpens(int i) async {
        final result = await session.decrypt(unhex(stored[i]));
        expect(hex(result.plaintext), hex(messages[i]));
        expect(result.senderMemberIdHex, hex(alice));
        expect(result.epoch, 1);
      }

      Map<String, dynamic> expected(int next, List<int> skipped) => {
        'v': 1,
        'epoch': 1,
        'ko': hex(refOuterKey(secret1)),
        'chains': {
          hex(alice): refChainState(secret1, alice, next, skipped: skipped),
          hex(bob): refChainState(secret1, bob, 0),
          hex(carol): refChainState(secret1, carol, 0),
        },
        'archive': <String, dynamic>{},
      };

      await expectOpens(0);
      expect(withoutTs(session.toJson()), expected(1, const []));
      await expectOpens(3); // skips 1 and 2
      expect(withoutTs(session.toJson()), expected(4, const [1, 2]));
      await expectOpens(2);
      expect(withoutTs(session.toJson()), expected(4, const [1]));
      await expectOpens(1);
      expect(withoutTs(session.toJson()), expected(4, const []));
      final settled = session.toJson();

      // Replays, a forged signature, a foreign group and an unknown epoch.
      await expectLater(session.decrypt(unhex(stored[1])), throwsA(anything));
      await expectLater(session.decrypt(unhex(stored[3])), throwsA(anything));
      final other = GroupCryptoSession.empty('${groupId}00');
      await other.installEpoch(1, secret1, members1);
      await expectLater(other.decrypt(unhex(stored[0])), throwsA(anything));
      final epoch9 = await refGroupEnvelope(
        groupId: groupId,
        epoch: 9,
        secret: secret1,
        memberSeed: aliceSeed,
        counter: 4,
        innerNonce: pattern(12, 1),
        outerNonce: pattern(12, 2),
        plaintext: messages[4],
      );
      await expectLater(
        session.decrypt(epoch9),
        throwsA(isA<GroupUnknownEpochException>()),
      );
      // Signed by bob's key under alice's member id.
      final forged = await _forgedEnvelope(
        groupId: groupId,
        secret: secret1,
        memberId: alice,
        signSeed: bobSeed,
        counter: 4,
        plaintext: messages[4],
      );
      await expectLater(
        session.decrypt(forged),
        throwsA(isA<GroupCryptoException>()),
      );
      // A sender that is no member of the epoch has no chain.
      final stranger = await refGroupEnvelope(
        groupId: groupId,
        epoch: 1,
        secret: secret1,
        memberSeed: pattern(32, 0x7c, 3),
        counter: 0,
        innerNonce: pattern(12, 1),
        outerNonce: pattern(12, 2),
        plaintext: messages[4],
      );
      await expectLater(
        session.decrypt(stranger),
        throwsA(isA<GroupCryptoException>()),
      );
      expect(session.toJson(), settled, reason: 'a refusal moves nothing');
    });
  });

  group('persisted session and stored envelopes of main', () {
    // Produced once on main (record mode): alice sends, bob receives, the
    // group rotates to epoch 2 and a late epoch-1 message arrives.
    Future<Map<String, dynamic>> frozenConversation() {
      return golden.frozen<Map<String, dynamic>>('conversation', () async {
        final a = await sessionAtEpoch1();
        final b = await sessionAtEpoch1();
        final out = <String, dynamic>{};
        Future<String> send(GroupCryptoSession s, int i) async => hex(
          await s.encrypt(
            messages[i],
            myMemberIdHex: hex(alice),
            mySignSeed: aliceSeed,
          ),
        );
        out['e0'] = await send(a, 0);
        out['e1'] = await send(a, 1);
        out['e2'] = await send(a, 2);
        out['e3'] = await send(a, 3);
        out['bobInitial'] = b.toJson();
        await b.decrypt(unhex(out['e0'] as String));
        out['bobAfterE0'] = b.toJson();
        await b.decrypt(unhex(out['e2'] as String));
        out['bobAfterE2'] = withFarFutureTs(b.toJson());
        await b.decrypt(unhex(out['e1'] as String));
        out['bobAfterE1'] = b.toJson();
        await a.installEpoch(2, secret2, members2);
        await b.installEpoch(2, secret2, members2);
        out['bobEpoch2'] = withFarFutureTs(b.toJson());
        out['f0'] = await send(a, 4);
        out['aliceEpoch2AfterF0'] = withFarFutureTs(a.toJson());
        return out;
      });
    }

    test('frozen: stored states load, re-serialise identically and open the '
        'stored envelopes', () async {
      final fx = await frozenConversation();
      for (final name in [
        'bobInitial', 'bobAfterE0', 'bobAfterE2', 'bobAfterE1', //
        'bobEpoch2', 'aliceEpoch2AfterF0',
      ]) {
        final stored = fx[name] as String;
        expect(
          GroupCryptoSession.fromJson(groupId, stored).toJson(),
          stored,
          reason: '$name: fromJson → toJson must be the identity',
        );
      }
      expect(fx['bobInitial'], expectedEpoch1State());

      Future<void> expectOpens(
        GroupCryptoSession session,
        String envelope,
        int message,
        int epoch,
      ) async {
        final result = await session.decrypt(unhex(fx[envelope] as String));
        expect(hex(result.plaintext), hex(messages[message]));
        expect(result.senderMemberIdHex, hex(alice));
        expect(result.epoch, epoch);
      }

      // In order from the initial state.
      final inOrder = GroupCryptoSession.fromJson(
        groupId,
        fx['bobInitial'] as String,
      );
      await expectOpens(inOrder, 'e0', 0, 1);
      expect(inOrder.toJson(), fx['bobAfterE0']);
      await expectOpens(inOrder, 'e1', 1, 1);
      await expectOpens(inOrder, 'e2', 2, 1);
      expect(inOrder.toJson(), fx['bobAfterE1']);

      // Out of order: e2 first — the state then holds the key for e1.
      final outOfOrder = GroupCryptoSession.fromJson(
        groupId,
        fx['bobAfterE0'] as String,
      );
      await expectOpens(outOfOrder, 'e2', 2, 1);
      expect(
        withoutTs(outOfOrder.toJson()),
        withoutTs(fx['bobAfterE2'] as String),
      );
      await expectOpens(outOfOrder, 'e1', 1, 1);
      expect(outOfOrder.toJson(), fx['bobAfterE1']);

      // The same from the stored state that already holds the skipped key.
      final late = GroupCryptoSession.fromJson(
        groupId,
        fx['bobAfterE2'] as String,
      );
      await expectOpens(late, 'e1', 1, 1);
      expect(late.toJson(), fx['bobAfterE1']);

      // After the rotation: the new epoch's message and a late one from the
      // archived epoch.
      final rotated = GroupCryptoSession.fromJson(
        groupId,
        fx['bobEpoch2'] as String,
      );
      expect(rotated.epoch, 2);
      await expectOpens(rotated, 'f0', 4, 2);
      await expectOpens(rotated, 'e3', 3, 1);
      expect(withoutTs(rotated.toJson()), {
        'v': 1,
        'epoch': 2,
        'ko': hex(refOuterKey(secret2)),
        'chains': {
          hex(alice): refChainState(secret2, alice, 1),
          hex(bob): refChainState(secret2, bob, 0),
        },
        'archive': {
          '1': {
            'ko': hex(refOuterKey(secret1)),
            'chains': {
              hex(alice): refChainState(secret1, alice, 4),
              hex(bob): refChainState(secret1, bob, 0),
              hex(carol): refChainState(secret1, carol, 0),
            },
          },
        },
      });

      // The reference opens what main stored, signature included.
      for (final (name, message, secret) in [
        ('e0', 0, secret1),
        ('e3', 3, secret1),
        ('f0', 4, secret2),
      ]) {
        final opened = await refOpenGroupEnvelope(
          unhex(fx[name] as String),
          groupId: groupId,
          secret: secret,
          memberSeed: aliceSeed,
        );
        expect(hex(opened.plaintext), hex(messages[message]));
      }
    });

    test(
      'frozen + reference: a stored state sends what the reference expects',
      () async {
        final fx = await frozenConversation();
        final session = GroupCryptoSession.fromJson(
          groupId,
          fx['aliceEpoch2AfterF0'] as String,
        );
        final envelope = await session.encrypt(
          messages[0],
          myMemberIdHex: hex(alice),
          mySignSeed: aliceSeed,
        );
        final opened = await refOpenGroupEnvelope(
          envelope,
          groupId: groupId,
          secret: secret2,
          memberSeed: aliceSeed,
        );
        expect(opened.epoch, 2);
        expect(opened.counter, 1);
        expect(hex(opened.plaintext), hex(messages[0]));
      },
    );

    test('fixed: unknown versions and malformed states are refused', () {
      expect(
        () => GroupCryptoSession.fromJson(groupId, '{"v":2}'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => GroupCryptoSession.fromJson(groupId, '{"v":1}'),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('sealed control v6 (seal / unseal)', () {
    // [4 control_len][control][sig 64] in production; any bytes will do here.
    final control = pattern(180, 0x2a, 7);

    test('reference: seal is opened by the reference', () async {
      final box = await GroupCryptoSession.seal(
        control,
        memberX25519Pub: bobX25519Public,
        groupId: groupId,
      );
      expect(box.length, 1 + 32 + 12 + control.length + 16);
      expect(
        hex(
          await refUnseal(
            box,
            memberPrivate: bobX25519Private,
            groupId: groupId,
          ),
        ),
        hex(control),
      );
      // Bound to the group (AAD) and to the member key.
      await expectLater(
        refUnseal(box, memberPrivate: bobX25519Private, groupId: 'other'),
        throwsA(anything),
      );
      await expectLater(
        refUnseal(box, memberPrivate: pattern(32, 0x59, 13), groupId: groupId),
        throwsA(anything),
      );
    });

    test('frozen: boxes of main and of the reference unseal to the '
        'control', () async {
      final byMain = unhex(
        await golden.frozen<String>(
          'v6.sealedByMain',
          () async => hex(
            await GroupCryptoSession.seal(
              control,
              memberX25519Pub: bobX25519Public,
              groupId: groupId,
            ),
          ),
        ),
      );
      Future<Uint8List> referenceBox() => refSeal(
        ephemeralPrivate: pattern(32, 0x33, 17),
        memberPublic: bobX25519Public,
        nonce: pattern(12, 0xd0, 1),
        plaintext: control,
        groupId: groupId,
      );
      final byReference = unhex(
        await golden.frozen<String>(
          'v6.sealedByReference',
          () async => hex(await referenceBox()),
        ),
      );
      expect(hex(byReference), hex(await referenceBox()));
      for (final box in [byMain, byReference]) {
        expect(
          hex(
            await GroupCryptoSession.unseal(
              box,
              myX25519Priv: bobX25519Private,
              groupId: groupId,
            ),
          ),
          hex(control),
        );
        await expectLater(
          GroupCryptoSession.unseal(
            box,
            myX25519Priv: bobX25519Private,
            groupId: '${groupId}00',
          ),
          throwsA(anything),
        );
        await expectLater(
          GroupCryptoSession.unseal(
            box,
            myX25519Priv: pattern(32, 0x59, 13),
            groupId: groupId,
          ),
          throwsA(anything),
        );
      }
      await expectLater(
        GroupCryptoSession.unseal(
          byMain.sublist(0, 60),
          myX25519Priv: bobX25519Private,
          groupId: groupId,
        ),
        throwsA(isA<FormatException>()),
      );
    });
  });
}

/// A v5 envelope that claims [memberId] but is signed with [signSeed].
Future<Uint8List> _forgedEnvelope({
  required String groupId,
  required List<int> secret,
  required List<int> memberId,
  required List<int> signSeed,
  required int counter,
  required List<int> plaintext,
}) async {
  final innerNonce = pattern(12, 0x44, 3);
  final aad = refInnerAad(groupId, 1, memberId, counter);
  final innerCt = await refGcmSeal(
    key: refGroupMessageKey(refChainAt(secret, memberId, counter)),
    nonce: innerNonce,
    plaintext: plaintext,
    aad: aad,
  );
  final signature = await refEd25519Sign(
    signSeed,
    cat([aad, innerNonce, innerCt]),
  );
  final outerNonce = pattern(12, 0x55, 3);
  return cat([
    [0x05],
    u32(1),
    outerNonce,
    await refGcmSeal(
      key: refOuterKey(secret),
      nonce: outerNonce,
      plaintext: cat([memberId, u32(counter), innerNonce, innerCt, signature]),
      aad: utf8.encode(groupId),
    ),
  ]);
}
