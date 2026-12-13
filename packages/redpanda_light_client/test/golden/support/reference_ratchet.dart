/// Reference for the 1:1 double ratchet (T189 / MS-CA phase 1): its key
/// schedule, envelope v4 and one DH ratchet step, written out with the
/// reference cryptography only — no code under test is involved. Also the
/// helpers for the wall-clock fields of persisted ratchet and group states.
///
/// (`ratchet_e2e_golden_test.dart` carries its own copy of the first part;
/// that file is frozen, so the golden tests added later share this one.)
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';

import 'reference_crypto.dart';

/// `mk = HKDF(chain key, no salt, "redpanda-fs-msg")`.
Uint8List refRatchetMessageKey(List<int> chainKey) =>
    refHkdf(ikm: chainKey, salt: const [], info: 'redpanda-fs-msg', length: 32);

/// `ck' = HKDF(chain key, no salt, "redpanda-fs-step")`.
Uint8List refRatchetChainStep(List<int> chainKey) => refHkdf(
  ikm: chainKey,
  salt: const [],
  info: 'redpanda-fs-step',
  length: 32,
);

/// The chain key [steps] messages after [chainKey].
Uint8List refRatchetChainAt(List<int> chainKey, int steps) {
  var chain = Uint8List.fromList(chainKey);
  for (var i = 0; i < steps; i++) {
    chain = refRatchetChainStep(chain);
  }
  return chain;
}

/// Root KDF: `HKDF(ikm = DH output, salt = root key, "redpanda-fs-root", 64)`
/// → `(next root key, chain key)`.
(Uint8List, Uint8List) refRatchetKdfRoot(
  List<int> rootKey,
  List<int> dhOutput,
) {
  final out = refHkdf(
    ikm: dhOutput,
    salt: rootKey,
    info: 'redpanda-fs-root',
    length: 64,
  );
  return (out.sublist(0, 32), out.sublist(32));
}

/// What both sides derive from the channel key alone.
class RefRatchetBootstrap {
  RefRatchetBootstrap._(
    this.rootInit,
    this.bootPrivate,
    this.bootPublic,
    this.bootChain,
  );

  static Future<RefRatchetBootstrap> of(List<int> channelKey) async {
    Uint8List derive(String info) =>
        refHkdf(ikm: channelKey, salt: const [], info: info, length: 32);
    final bootPrivate = derive('redpanda-fs-boot-ratchet');
    return RefRatchetBootstrap._(
      derive('redpanda-fs-root-init'),
      bootPrivate,
      await refX25519Public(bootPrivate),
      derive('redpanda-fs-chain-init'),
    );
  }

  final Uint8List rootInit;
  final Uint8List bootPrivate;
  final Uint8List bootPublic;
  final Uint8List bootChain;
}

/// Envelope v4 as the reference reads it:
/// `[0x04][32 ratchet_pub][4 PN][4 N][12 nonce][ct + tag]`,
/// AAD = utf8(channelId) ‖ the 41 header bytes.
class RefEnvelopeV4 {
  RefEnvelopeV4(List<int> payload) : bytes = Uint8List.fromList(payload) {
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

/// One stored skipped key as the reference expects it, without its
/// wall-clock `ts`: the message key of counter [counter] under the sender key
/// [ratchetPublic], derived from [chainKey] — the chain key AT that counter.
Map<String, dynamic> refSkippedKey(
  List<int> ratchetPublic,
  int counter,
  List<int> chainKey,
) => {
  'pub': hex(ratchetPublic),
  'n': counter,
  'mk': hex(refRatchetMessageKey(chainKey)),
};

/// The persisted state a receiver must hold after a DH ratchet step, derived
/// by the reference from its state [before] the step and the envelope header
/// that triggered it — everything except the fresh own key pair, which is
/// random: [freshPrivate] is read from the state after the step, and the
/// reference derives the public key, the root key and the sending chain from
/// it.
///
/// [oldChainSkipped] are the entries the step must have stored for the old
/// receiving chain (counters `before.nr … PN-1` under the OLD remote key),
/// followed by the entries for the new chain (counters `0 … N-1` under the
/// NEW remote key). `ts` fields are left out.
Future<Map<String, dynamic>> refStateAfterDhStep({
  required Map<String, dynamic> before,
  required RefEnvelopeV4 envelope,
  required List<int> freshPrivate,
}) async {
  final newRemote = envelope.ratchetPublicKey;
  final skipped = <Map<String, dynamic>>[
    for (final entry in before['skipped'] as List)
      Map<String, dynamic>.of(entry as Map<String, dynamic>)..remove('ts'),
  ];
  final oldChain = before['ckr'] as String?;
  if (oldChain != null) {
    final oldRemote = unhex(before['remotePub'] as String);
    final from = before['nr'] as int;
    for (var n = from; n < envelope.previousChainLength; n++) {
      skipped.add(
        refSkippedKey(
          oldRemote,
          n,
          refRatchetChainAt(unhex(oldChain), n - from),
        ),
      );
    }
  }
  final (rootAfterReceive, receiveChain) = refRatchetKdfRoot(
    unhex(before['rk'] as String),
    await refX25519(unhex(before['ownPriv'] as String), newRemote),
  );
  for (var n = 0; n < envelope.chainCounter; n++) {
    skipped.add(
      refSkippedKey(newRemote, n, refRatchetChainAt(receiveChain, n)),
    );
  }
  final (rootAfterSend, sendChain) = refRatchetKdfRoot(
    rootAfterReceive,
    await refX25519(freshPrivate, newRemote),
  );
  return {
    'v': 1,
    'rk': hex(rootAfterSend),
    'ownPriv': hex(freshPrivate),
    'ownPub': hex(await refX25519Public(freshPrivate)),
    'remotePub': hex(newRemote),
    'cks': hex(sendChain),
    'ns': 0,
    'ckr': hex(refRatchetChainAt(receiveChain, envelope.chainCounter + 1)),
    'nr': envelope.chainCounter + 1,
    'pn': before['ns'],
    'skipped': skipped,
  };
}

// --- wall-clock fields of persisted states ---------------------------------

/// Far in the future (2100-01-01): stored skipped keys and archived group
/// epochs carry a creation time and are pruned 30 days later, so a frozen
/// state must not hold a real one.
const int farFutureMs = 4102444800000;

void _eachRatchetTs(
  Map<String, dynamic> state,
  void Function(Map<String, dynamic> holder) visit,
) {
  for (final entry in state['skipped'] as List) {
    visit(entry as Map<String, dynamic>);
  }
}

void _eachGroupTs(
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

/// A persisted ratchet state with every skipped key's `ts` set to
/// [farFutureMs] (field order kept).
String ratchetStateWithFarFutureTs(String stateJson) {
  final map = jsonDecode(stateJson) as Map<String, dynamic>;
  _eachRatchetTs(map, (holder) => holder['ts'] = farFutureMs);
  return jsonEncode(map);
}

/// A persisted ratchet state without the `ts` of its skipped keys.
Map<String, dynamic> ratchetStateWithoutTs(String stateJson) {
  final map = jsonDecode(stateJson) as Map<String, dynamic>;
  _eachRatchetTs(map, (holder) => holder.remove('ts'));
  return map;
}

/// A persisted group session with every `ts` (skipped keys, archived
/// epochs) set to [farFutureMs] (field order kept).
String groupStateWithFarFutureTs(String stateJson) {
  final map = jsonDecode(stateJson) as Map<String, dynamic>;
  _eachGroupTs(map, (holder) => holder['ts'] = farFutureMs);
  return jsonEncode(map);
}

/// A persisted group session without its wall-clock fields.
Map<String, dynamic> groupStateWithoutTs(String stateJson) {
  final map = jsonDecode(stateJson) as Map<String, dynamic>;
  _eachGroupTs(map, (holder) => holder.remove('ts'));
  return map;
}
