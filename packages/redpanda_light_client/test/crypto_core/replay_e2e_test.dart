// Seeded replay of the end-to-end (E2E) steps of
// `test/golden/fixtures/replay_vectors.json` (T189 / MS-CA phase 1): the 1:1
// ratchet, the v3 and v4 envelopes, group messages and sealed boxes.
//
// Same contract as `replay_link_onion_test.dart`: the vectors were produced
// with `Random(18901)` in place of the secure source, the same stream feeds
// the `RandomSource` port here, and every replayed step must reproduce its
// recorded bytes and its recorded draw sizes exactly. The stream is ONE
// sequence over the whole scenario, so the draws of the steps before a
// replayed one are consumed first.
//
// The ratchet steps build on each other. They are replayed twice: each one
// alone, with both sessions loaded from the states the earlier steps
// recorded (which also shows that recorded state loads), and all of them in
// scenario order with the live sessions carried through.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/channel_message.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/group_crypto.dart';
import 'package:redpanda_light_client/src/crypto/message_crypto_v3.dart';
import 'package:redpanda_light_client/src/crypto/message_crypto_v4.dart';
import 'package:redpanda_light_client/src/crypto/ratchet.dart';
import 'package:test/test.dart';

import 'support/hex.dart';
import 'support/replay_steps.dart';
import 'support/test_random_sources.dart';

typedef _Inputs = Map<String, dynamic>;
typedef _Step = Map<String, dynamic>;
typedef _Body =
    Future<Map<String, dynamic>> Function(_Inputs inputs, _Sessions sessions);

/// The two ratchet sessions of the scenario.
class _Sessions {
  RatchetSession? alice;
  RatchetSession? bob;
}

ChannelMessage _message(_Inputs inputs) {
  final message = inputs['message'] as Map<String, dynamic>;
  return ChannelMessage(
    messageId: unhex(message['messageId'] as String),
    timestampMs: message['timestampMs'] as int,
    content: message['content'] as String,
  );
}

/// One message from [sender] to [receiver], as the generator's `exchange`.
Future<Map<String, dynamic>> _exchange(
  _Inputs inputs,
  RatchetSession sender,
  RatchetSession receiver,
) async {
  final channelId = inputs['channelId'] as String;
  final envelope = await sender.encrypt(_message(inputs), channelId);
  final senderState = sender.toJson();
  final received = await receiver.decrypt(envelope, channelId);
  return {
    'envelope': hex(envelope),
    'senderStateAfterEncrypt': senderState,
    'decryptedEncoded': hex(received.encode()),
    'receiverStateAfterDecrypt': receiver.toJson(),
  };
}

const _create = 'RatchetSession.create creator, then joiner';
const _a0 = 'ratchet a0: alice.encrypt, bob.decrypt';
const _a1 = 'ratchet a1: alice.encrypt, bob.decrypt';
const _b0 =
    'ratchet b0: bob.encrypt, alice.decrypt (DH ratchet step at alice: '
    'nonce 12, then fresh key 32)';
const _a2 =
    'ratchet a2: alice.encrypt, bob.decrypt (DH ratchet step at bob: '
    'nonce 12, then fresh key 32)';
const _b1 =
    'ratchet b1: bob.encrypt, alice.decrypt (DH ratchet step at alice: '
    'nonce 12, then fresh key 32)';
const _rotate =
    'RedPandaLightClient.rotateGroupKey (offline admin, one other member)';

/// The ratchet exchanges in which Alice sends; in the others Bob sends.
const Set<String> _aliceSends = {_a0, _a1, _a2};
const Set<String> _bobSends = {_b0, _b1};

Future<Map<String, dynamic>> _aliceToBob(_Inputs inputs, _Sessions s) =>
    _exchange(inputs, s.alice!, s.bob!);

Future<Map<String, dynamic>> _bobToAlice(_Inputs inputs, _Sessions s) =>
    _exchange(inputs, s.bob!, s.alice!);

/// The replayed steps by their name in the vectors. Each body repeats what
/// `test/golden/tool/generate_replay_vectors.dart` did for that step and
/// returns the outputs under the recorded keys.
final Map<String, _Body> _replayed = {
  _create: (inputs, sessions) async {
    final channelKey = unhex(inputs['channelKey'] as String);
    sessions.alice = await RatchetSession.create(
      channelKey: channelKey,
      isChannelCreator: true,
    );
    sessions.bob = await RatchetSession.create(
      channelKey: channelKey,
      isChannelCreator: false,
    );
    return {
      'aliceState': sessions.alice!.toJson(),
      'bobState': sessions.bob!.toJson(),
    };
  },
  _a0: _aliceToBob,
  _a1: _aliceToBob,
  _b0: _bobToAlice,
  _a2: _aliceToBob,
  _b1: _bobToAlice,
  'MessageCryptoV3.encrypt': (inputs, _) async {
    return {
      'payload': hex(
        await MessageCryptoV3.encrypt(
          _message(inputs),
          unhex(inputs['channelKey'] as String),
          inputs['channelId'] as String,
        ),
      ),
    };
  },
  'MessageCryptoV4.seal': (inputs, _) async {
    return {
      'payload': hex(
        await MessageCryptoV4.seal(
          messageKey: unhex(inputs['messageKey'] as String),
          ratchetPublicKey: unhex(inputs['ratchetPublicKey'] as String),
          previousChainLength: inputs['previousChainLength'] as int,
          chainCounter: inputs['chainCounter'] as int,
          plaintext: unhex(inputs['plaintext'] as String),
          channelId: inputs['channelId'] as String,
        ),
      ),
    };
  },
  'GroupCryptoSession.encrypt x2': (inputs, _) async {
    final members = (inputs['members'] as List).cast<String>();
    final session = GroupCryptoSession.empty(inputs['groupId'] as String);
    await session.installEpoch(
      inputs['epoch'] as int,
      unhex(inputs['groupSecret'] as String),
      members,
    );
    final envelopes = <String>[];
    for (final plaintext in (inputs['plaintexts'] as List).cast<String>()) {
      envelopes.add(
        hex(
          await session.encrypt(
            unhex(plaintext),
            myMemberIdHex: members.first,
            mySignSeed: unhex(inputs['senderSignSeed'] as String),
          ),
        ),
      );
    }
    return {'envelopes': envelopes, 'stateAfter': session.toJson()};
  },
  'GroupCryptoSession.seal': (inputs, _) async {
    return {
      'box': hex(
        await GroupCryptoSession.seal(
          unhex(inputs['plaintext'] as String),
          memberX25519Pub: unhex(inputs['memberX25519Public'] as String),
          groupId: inputs['groupId'] as String,
        ),
      ),
    };
  },
};

/// The steps between the first and the last replayed one that are not E2E
/// formats. None today: the E2E steps are contiguous in the scenario.
const Set<String> _skippedInBetween = {};

/// True iff [needle] occurs in [haystack].
bool _contains(Uint8List haystack, Uint8List needle) {
  for (var i = 0; i + needle.length <= haystack.length; i++) {
    var equal = true;
    for (var j = 0; j < needle.length && equal; j++) {
      equal = haystack[i + j] == needle[j];
    }
    if (equal) return true;
  }
  return false;
}

void main() {
  final document =
      jsonDecode(
            File('test/golden/fixtures/replay_vectors.json').readAsStringSync(),
          )
          as Map<String, dynamic>;
  final seed = document['seed'] as int;
  final steps = (document['steps'] as List).cast<_Step>();
  final names = [for (final step in steps) step['name'] as String];
  List<int> drawsOf(_Step step) => (step['randomDraws'] as List).cast<int>();
  int offsetOf(int index) => [
    for (final before in steps.sublist(0, index)) ...drawsOf(before),
  ].fold<int>(0, (a, b) => a + b);

  late RecordingRandomSource random;

  /// A fresh stream from the start, installed as the random source of every
  /// port.
  void seedCrypto() {
    random = RecordingRandomSource(SeededRandomSource(seed));
    overrideCryptoForTesting(CryptoRoot.standard(random: random));
  }

  /// Consumes the recorded draws of [step] without running it.
  void consume(_Step step) {
    for (final size in drawsOf(step)) {
      random.bytes(size);
    }
    random.draws.clear();
  }

  /// Runs [step] at the current position of the stream and requires its
  /// recorded outputs and draw sizes.
  Future<void> replay(_Step step, _Sessions sessions) async {
    final name = step['name'] as String;
    random.draws.clear();
    final actual = await _replayed[name]!(
      step['inputs'] as Map<String, dynamic>,
      sessions,
    );
    expect(actual, step['outputs'], reason: 'outputs of "$name"');
    expect(
      [for (final draw in random.draws) draw.length],
      drawsOf(step),
      reason: 'order and sizes of the random draws of "$name"',
    );
    random.draws.clear();
  }

  /// Both ratchet sessions as the steps before [index] recorded them.
  _Sessions recordedSessionsBefore(int index) {
    String? alice;
    String? bob;
    for (var i = 0; i < index; i++) {
      final name = names[i];
      final outputs = steps[i]['outputs'] as Map<String, dynamic>;
      if (name == _create) {
        alice = outputs['aliceState'] as String;
        bob = outputs['bobState'] as String;
      } else if (_aliceSends.contains(name)) {
        alice = outputs['senderStateAfterEncrypt'] as String;
        bob = outputs['receiverStateAfterDecrypt'] as String;
      } else if (_bobSends.contains(name)) {
        bob = outputs['senderStateAfterEncrypt'] as String;
        alice = outputs['receiverStateAfterDecrypt'] as String;
      }
    }
    return _Sessions()
      ..alice = alice == null ? null : RatchetSession.fromJson(alice)
      ..bob = bob == null ? null : RatchetSession.fromJson(bob);
  }

  tearDown(resetCryptoForTesting);

  test('the vectors are the ones this test was written for', () {
    expect(seed, 18901);
    expect(names.toSet(), hasLength(names.length), reason: 'unique names');
    expect(
      _replayed.keys.toSet(),
      e2eReplaySteps,
      reason: 'a body for exactly the steps this file claims',
    );
    expect(names, containsAll(e2eReplaySteps));
    expect(names, contains(_rotate));
    expect(e2eReplaySteps, containsAll({..._aliceSends, ..._bobSends}));
    // From the first to the last replayed step nothing is passed over
    // silently, and the ratchet steps are in the order the bodies assume.
    final first = names.indexWhere(e2eReplaySteps.contains);
    final last = names.lastIndexWhere(e2eReplaySteps.contains);
    expect(names.sublist(first, last + 1).toSet(), {
      ...e2eReplaySteps,
      ..._skippedInBetween,
    });
    expect(names.sublist(first, first + 6), [_create, _a0, _a1, _b0, _a2, _b1]);
    expect([
      for (final step in steps) ...drawsOf(step),
    ], document['randomDrawTrace']);
  });

  test('the seeded source yields the recorded stream', () {
    expect(
      hex(SeededRandomSource(seed).bytes(64)),
      document['randomStreamFirst64Bytes'],
    );
  });

  group('each step alone, the stream fast-forwarded to its offset, the '
      'ratchet sessions loaded from the recorded states', () {
    for (var i = 0; i < steps.length; i++) {
      if (!e2eReplaySteps.contains(names[i])) continue;
      test('${names[i]} (offset ${offsetOf(i)})', () async {
        seedCrypto();
        steps.sublist(0, i).forEach(consume);
        await replay(steps[i], recordedSessionsBefore(i));
      });
    }
  });

  test('all end-to-end steps in scenario order on one stream, the live '
      'ratchet sessions carried through', () async {
    seedCrypto();
    final sessions = _Sessions();
    var replayedCount = 0;
    final first = names.indexWhere(e2eReplaySteps.contains);
    steps.sublist(0, first).forEach(consume);
    for (final step in steps.sublist(first)) {
      final name = step['name'] as String;
      if (e2eReplaySteps.contains(name)) {
        await replay(step, sessions);
        replayedCount++;
        if (replayedCount == e2eReplaySteps.length) break;
      } else {
        expect(_skippedInBetween, contains(name));
        consume(step);
      }
    }
    expect(replayedCount, e2eReplaySteps.length);
  });

  // `rotateGroupKey` as a whole is replayed in
  // `replay_direct_identities_test.dart`. This case stays as the E2E view
  // of it: the plaintext the client sealed is recovered from the recorded
  // box with the member's private key, and sealing it again at the recorded
  // position of the stream must give the recorded box.
  test('$_rotate: the seal for the member, at its offset inside the step '
      '(after identity 32 + 32 and the group secret 32)', () async {
    final index = names.indexOf(_rotate);
    final step = steps[index];
    final inputs = step['inputs'] as Map<String, dynamic>;
    final outputs = step['outputs'] as Map<String, dynamic>;
    expect(drawsOf(step), [32, 32, 32, 32, 12]);
    final recordedBox = unhex(outputs['sealedRotationForMember'] as String);
    final member = (inputs['members'] as List).cast<Map<String, dynamic>>()[1];

    seedCrypto();
    steps.sublist(0, index).forEach(consume);
    random.bytes(32); // client identity: Ed25519 seed
    random.bytes(32); // client identity: X25519 private key
    final groupSecret = random.bytes(32);
    random.draws.clear();

    final plaintext = await GroupCryptoSession.unseal(
      recordedBox,
      myX25519Priv: unhex(inputs['memberX25519Private'] as String),
      groupId: inputs['groupId'] as String,
    );
    expect(
      _contains(plaintext, groupSecret),
      isTrue,
      reason: 'the sealed rotation carries the group secret of the stream',
    );
    expect(random.draws, isEmpty, reason: 'unseal draws nothing');

    final box = await GroupCryptoSession.seal(
      plaintext,
      memberX25519Pub: unhex(member['x25519PubHex'] as String),
      groupId: inputs['groupId'] as String,
    );
    expect(hex(box), hex(recordedBox));
    expect([for (final draw in random.draws) draw.length], [32, 12]);
  });
}
