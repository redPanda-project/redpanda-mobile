/// Reference for the group formats (T189 / MS-CA phase 1): the key schedule
/// of a group epoch, envelope v5 and the sealed control v6, written out with
/// the reference cryptography only — no code under test is involved.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';

import 'reference_crypto.dart';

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
