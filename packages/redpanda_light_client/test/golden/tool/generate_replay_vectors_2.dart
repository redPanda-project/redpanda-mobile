// Generator of `test/golden/fixtures/replay_vectors_2.json` (T189 / MS-CA
// phase 1), and the second replay scenario as a library function.
//
// The first scenario (`generate_replay_vectors.dart`) delivers every message
// in order. This one is about OUT-OF-ORDER delivery: the skipped-key store of
// the 1:1 ratchet (within a chain and across DH ratchet steps in both
// directions) and of a group session (a counter gap, a rotation through
// `installEpoch`, late messages to the archived epoch), with the persisted
// state after every step.
//
// Same rules as the first generator (see test/golden/README.md):
//
// - NOT part of the test run: the file name does not end in `_test.dart`,
//   and the body of `main` is skipped unless RP_REPLAY_GENERATE=1.
// - The generator only makes sense on a tree where the randomness is seeded
//   and traced, i.e. with
//   `test/golden/fixtures/replay_seeded_random_2.patch` applied. Without the
//   patch no draw is traced and it refuses to write.
// - [runReplayScenario2] knows nothing about where the randomness comes
//   from. A replay test outside `test/golden` imports it
//   (`import '../golden/tool/generate_replay_vectors_2.dart' show
//   runReplayScenario2;`), installs its seeded random source and compares
//   every step with the JSON.
// - Only entry points the golden tests use, none of the key-pair types.
//
// Persisted states carry wall-clock fields (`ts` of a skipped key and of an
// archived epoch). The scenario reports every state with these set to 0
// ([withoutWallClock]); everything else in a state is deterministic under
// the seeded stream.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/channel_message.dart';
import 'package:redpanda_light_client/src/crypto/group_crypto.dart';
import 'package:redpanda_light_client/src/crypto/ratchet.dart';
import 'package:test/test.dart';

import '../support/golden_file.dart';
import '../support/reference_crypto.dart';
import 'generate_replay_vectors.dart' show ReplayStepSink, traceKey;

/// Seed of the patched `CryptoUtils._random` for this scenario — must equal
/// `fixtures/replay_seeded_random_2.patch`.
const int seed2 = 29017;

/// A persisted ratchet or group state with every wall-clock `ts` set to 0.
String withoutWallClock(String stateJson) =>
    stateJson.replaceAll(RegExp(r'"ts":\d+'), '"ts":0');

void main() {
  final enabled = Platform.environment['RP_REPLAY_GENERATE'] == '1';

  test(
    'generate replay_vectors_2.json',
    skip: enabled ? false : 'generator — set RP_REPLAY_GENERATE=1',
    () async {
      final trace = <int>[];
      final steps = <Map<String, dynamic>>[];
      var traced = 0;
      await runZoned(
        () => runReplayScenario2((name, inputs, outputs) {
          steps.add({
            'name': name,
            'inputs': inputs,
            'outputs': outputs,
            'randomDraws': trace.sublist(traced),
          });
          traced = trace.length;
        }),
        zoneValues: {traceKey: trace},
      );

      if (trace.isEmpty) {
        fail(
          'no random draw was traced — apply '
          'test/golden/fixtures/replay_seeded_random_2.patch first',
        );
      }
      // Self-check that the tree really drew from Random(seed2): the first
      // step creates the joiner's session, whose one draw (its ratchet
      // private key, persisted as drawn) is the first 32 bytes of the stream.
      final random = Random(seed2);
      final firstBytes = List<int>.generate(64, (_) => random.nextInt(256));
      expect(steps.first['name'], 'RatchetSession.create creator, then joiner');
      final bobState =
          jsonDecode((steps.first['outputs'] as Map)['bobState'] as String)
              as Map<String, dynamic>;
      expect(
        bobState['ownPriv'],
        hex(firstBytes.sublist(0, 32)),
        reason: 'the tree does not draw from Random($seed2)',
      );

      final document = <String, dynamic>{
        'description':
            'Replay vectors with seeded randomness, scenario 2: out-of-order '
            'delivery (T189 / MS-CA phase 1). See test/golden/README.md.',
        'generatedOn':
            'redpanda-mobile main 4f7f329 + '
            'test/golden/fixtures/replay_seeded_random_2.patch',
        'seed': seed2,
        'randomContract':
            'bytes(n) = List.generate(n, (_) => random.nextInt(256)) with '
            'one shared dart:math Random(seed), draws in exactly the order '
            'and sizes of randomDrawTrace',
        'stateContract':
            'every persisted state is reported with its wall-clock fields '
            '("ts" of skipped keys and archived epochs) set to 0',
        'randomStreamFirst64Bytes': hex(firstBytes),
        'totalRandomBytes': trace.fold<int>(0, (a, b) => a + b),
        'randomDrawTrace': trace,
        'steps': steps,
      };
      goldenFixture('replay_vectors_2.json').writeAsStringSync(
        '${const JsonEncoder.withIndent(' ').convert(document)}\n',
      );
    },
  );
}

/// The second replay scenario: every step of
/// `fixtures/replay_vectors_2.json`, in order, each awaited before the next,
/// in the calling isolate. See [ReplayStepSink] and the first scenario for
/// the contract; persisted states are reported through [withoutWallClock].
Future<void> runReplayScenario2(ReplayStepSink onStep) async {
  Future<void> step(
    String name,
    Map<String, dynamic> inputs,
    Future<Map<String, dynamic>> Function() body,
  ) async {
    onStep(name, inputs, await body());
  }

  // ---- 1:1 ratchet ---------------------------------------------------------
  final channelKey = pattern(32, 0x42, 3);
  const channelId =
      '5d0c1f0e9a7b6c5d4e3f2a1b0c9d8e7f6a5b4c3d2e1f0a9b8c7d6e5f4a3b2c1d';
  ChannelMessage message(int index, String content) => ChannelMessage(
    messageId: pattern(16, 0x30 + index, 5),
    timestampMs: 1797000000000 + index,
    content: content,
  );
  final a = [for (var i = 0; i < 7; i++) message(i, 'alice message $i — ä€')];
  final b = [for (var i = 0; i < 4; i++) message(100 + i, 'bob message $i')];
  final envelopesA = <Uint8List>[];
  final envelopesB = <Uint8List>[];
  late RatchetSession alice;
  late RatchetSession bob;

  await step(
    'RatchetSession.create creator, then joiner',
    {
      'channelKey': hex(channelKey),
      'note': 'the creator draws nothing; the joiner draws its key (32)',
    },
    () async {
      alice = await RatchetSession.create(
        channelKey: channelKey,
        isChannelCreator: true,
      );
      bob = await RatchetSession.create(
        channelKey: channelKey,
        isChannelCreator: false,
      );
      return {'aliceState': alice.toJson(), 'bobState': bob.toJson()};
    },
  );

  /// [sender] encrypts [messages] in order (one 12-byte nonce each).
  Future<void> send(
    String name,
    RatchetSession sender,
    List<ChannelMessage> messages,
    List<Uint8List> envelopes,
  ) {
    return step(
      name,
      {
        'channelId': channelId,
        'messagesEncoded': [for (final m in messages) hex(m.encode())],
      },
      () async {
        final sent = <String>[];
        for (final m in messages) {
          final envelope = await sender.encrypt(m, channelId);
          envelopes.add(envelope);
          sent.add(hex(envelope));
        }
        return {
          'envelopes': sent,
          'senderStateAfter': withoutWallClock(sender.toJson()),
        };
      },
    );
  }

  /// [receiver] decrypts the envelopes at [indices] of [envelopes], in that
  /// order; the state is reported after each one.
  Future<void> receive(
    String name,
    RatchetSession receiver,
    List<Uint8List> envelopes,
    List<int> indices,
  ) {
    return step(
      name,
      {
        'channelId': channelId,
        'envelopes': [for (final i in indices) hex(envelopes[i])],
      },
      () async {
        final decrypted = <String>[];
        final states = <String>[];
        for (final i in indices) {
          final received = await receiver.decrypt(envelopes[i], channelId);
          decrypted.add(hex(received.encode()));
          states.add(withoutWallClock(receiver.toJson()));
        }
        return {'decryptedEncoded': decrypted, 'receiverStatesAfter': states};
      },
    );
  }

  await send(
    'ratchet: alice.encrypt a0, a1, a2 (bootstrap chain)',
    alice,
    a.sublist(0, 3),
    envelopesA,
  );
  await receive('ratchet: bob.decrypt a0', bob, envelopesA, [0]);
  await receive(
    'ratchet: bob.decrypt a2 (the key of a1 goes to the skipped-key store)',
    bob,
    envelopesA,
    [2],
  );
  await receive(
    'ratchet: bob.decrypt a1 (served from the skipped-key store)',
    bob,
    envelopesA,
    [1],
  );
  await send(
    'ratchet: alice.encrypt a3, a4 (bootstrap chain, delivered late)',
    alice,
    a.sublist(3, 5),
    envelopesA,
  );
  await send(
    'ratchet: bob.encrypt b0, b1, b2',
    bob,
    b.sublist(0, 3),
    envelopesB,
  );
  await receive(
    'ratchet: alice.decrypt b1 (DH ratchet step: fresh key 32; the key of '
    'b0 is skipped on the new chain)',
    alice,
    envelopesB,
    [1],
  );
  await receive(
    'ratchet: alice.decrypt b0 (served from the skipped-key store)',
    alice,
    envelopesB,
    [0],
  );
  await send(
    'ratchet: alice.encrypt a5, a6 (fresh key, PN = 5)',
    alice,
    a.sublist(5, 7),
    envelopesA,
  );
  await receive(
    'ratchet: bob.decrypt a6 (DH ratchet step: the keys of a3, a4 are '
    'skipped on the old chain, the key of a5 on the new one; fresh key 32)',
    bob,
    envelopesA,
    [6],
  );
  await receive(
    'ratchet: bob.decrypt a4, a5, a3 (served from the skipped-key store, '
    'old and new chain)',
    bob,
    envelopesA,
    [4, 5, 3],
  );
  await send(
    'ratchet: bob.encrypt b3 (fresh key, PN = 3)',
    bob,
    b.sublist(3, 4),
    envelopesB,
  );
  await receive(
    'ratchet: alice.decrypt b3 (DH ratchet step: the key of b2 is skipped '
    'on the old chain; fresh key 32)',
    alice,
    envelopesB,
    [3],
  );
  await receive(
    'ratchet: alice.decrypt b2 (served from the skipped-key store)',
    alice,
    envelopesB,
    [2],
  );

  // ---- groups --------------------------------------------------------------
  const groupId =
      '9f3c2b1a0d4e5f60718293a4b5c6d7e8f9a0b1c2d3e4f5061728394a5b6c7d8e';
  final secret1 = pattern(32, 0x61, 7);
  final secret2 = pattern(32, 0x1d, 11);
  final aliceSeed = pattern(32, 0x01, 3);
  final aliceId = await refEd25519Public(aliceSeed);
  final bobId = await refEd25519Public(pattern(32, 0x02, 5));
  final carolId = await refEd25519Public(pattern(32, 0x03, 9));
  final members1 = [hex(aliceId), hex(bobId), hex(carolId)];
  final members2 = [hex(aliceId), hex(bobId)];
  Uint8List groupPlaintext(String name) =>
      Uint8List.fromList(utf8.encode('group message $name — ä€'));
  final groupAlice = GroupCryptoSession.empty(groupId);
  final groupBob = GroupCryptoSession.empty(groupId);
  final groupEnvelopes = <String, Uint8List>{};

  await step(
    'group: installEpoch 1 at alice and bob',
    {
      'groupId': groupId,
      'epoch': 1,
      'groupSecret': hex(secret1),
      'members': members1,
    },
    () async {
      await groupAlice.installEpoch(1, secret1, members1);
      await groupBob.installEpoch(1, secret1, members1);
      return {
        'aliceState': withoutWallClock(groupAlice.toJson()),
        'bobState': withoutWallClock(groupBob.toJson()),
      };
    },
  );

  /// Alice encrypts the messages [names] (inner nonce 12, outer nonce 12
  /// each).
  Future<void> groupSend(String name, List<String> names) {
    return step(
      name,
      {
        'senderSignSeed': hex(aliceSeed),
        'plaintexts': {for (final n in names) n: hex(groupPlaintext(n))},
      },
      () async {
        final sent = <String, String>{};
        for (final n in names) {
          final envelope = await groupAlice.encrypt(
            groupPlaintext(n),
            myMemberIdHex: hex(aliceId),
            mySignSeed: aliceSeed,
          );
          groupEnvelopes[n] = envelope;
          sent[n] = hex(envelope);
        }
        return {
          'envelopes': sent,
          'senderStateAfter': withoutWallClock(groupAlice.toJson()),
        };
      },
    );
  }

  /// Bob decrypts the envelopes [names], in that order; the state is
  /// reported after each one.
  Future<void> groupReceive(String name, List<String> names) {
    return step(
      name,
      {
        'envelopes': {for (final n in names) n: hex(groupEnvelopes[n]!)},
      },
      () async {
        final results = <Map<String, dynamic>>[];
        final states = <String>[];
        for (final n in names) {
          final result = await groupBob.decrypt(groupEnvelopes[n]!);
          results.add({
            'plaintext': hex(result.plaintext),
            'senderMemberIdHex': result.senderMemberIdHex,
            'epoch': result.epoch,
          });
          states.add(withoutWallClock(groupBob.toJson()));
        }
        return {'decrypted': results, 'receiverStatesAfter': states};
      },
    );
  }

  await groupSend('group: alice.encrypt e0..e4 (epoch 1)', [
    'e0',
    'e1',
    'e2',
    'e3',
    'e4',
  ]);
  await groupReceive(
    'group: bob.decrypt e0, e3 (the keys of e1, e2 go to the skipped-key '
    'store)',
    ['e0', 'e3'],
  );
  await groupReceive(
    'group: bob.decrypt e2 (served from the skipped-key store)',
    ['e2'],
  );
  await step(
    'group: installEpoch 2 at alice and bob (epoch 1 is archived with the '
    'open key of e1)',
    {'epoch': 2, 'groupSecret': hex(secret2), 'members': members2},
    () async {
      await groupAlice.installEpoch(2, secret2, members2);
      await groupBob.installEpoch(2, secret2, members2);
      return {
        'aliceState': withoutWallClock(groupAlice.toJson()),
        'bobState': withoutWallClock(groupBob.toJson()),
      };
    },
  );
  await groupSend('group: alice.encrypt f0, f1 (epoch 2)', ['f0', 'f1']);
  await groupReceive(
    'group: bob.decrypt f1 (the key of f0 goes to the skipped-key store)',
    ['f1'],
  );
  await groupReceive(
    'group: bob.decrypt e1 (late, archived epoch, served from the archived '
    'skipped-key store)',
    ['e1'],
  );
  await groupReceive(
    'group: bob.decrypt e4 (late, archived epoch, advances the archived '
    'chain)',
    ['e4'],
  );
  await groupReceive(
    'group: bob.decrypt f0 (served from the skipped-key store)',
    ['f0'],
  );
}
