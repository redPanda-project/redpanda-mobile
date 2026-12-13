// Seeded replay of the "direct identity" steps of
// `test/golden/fixtures/replay_vectors.json` (T189 / MS-CA phase 1): the
// mailbox auth key, the channel, the rendezvous record and the client's
// group key rotation as a whole.
//
// Same contract as `replay_link_onion_test.dart` and `replay_e2e_test.dart`:
// the vectors were produced with `Random(18901)` in place of the secure
// source, the same stream feeds the `RandomSource` port here, and every
// replayed step must reproduce its recorded bytes and its recorded draw
// sizes exactly. The stream is ONE sequence over the whole scenario, so the
// draws of the steps that are not replayed here are consumed in between.
//
// Together the three files replay every step of the vectors (checked
// below); `replay_full_scenario_test.dart` runs them all in one go.
import 'dart:convert';
import 'dart:io';

import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/channel_rendezvous.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/oh_keypair.dart';
import 'package:redpanda_light_client/src/domain/channel.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';
import 'package:redpanda_light_client/src/domain/oh_descriptor.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import 'package:test/test.dart';

import 'support/hex.dart';
import 'support/test_random_sources.dart';

typedef _Inputs = Map<String, dynamic>;
typedef _Step = Map<String, dynamic>;
typedef _Body = Future<Map<String, dynamic>> Function(_Inputs inputs);

const _rotate =
    'RedPandaLightClient.rotateGroupKey (offline admin, one other member)';

List<RendezvousEntry> _entries(_Inputs inputs) => [
  for (final entry in (inputs['entries'] as List).cast<Map<String, dynamic>>())
    RendezvousEntry(
      participantId: unhex(entry['participantId'] as String),
      name: entry['name'] as String,
      entryTs: entry['entryTs'] as int,
      ohs: [
        for (final oh in (entry['ohs'] as List).cast<Map<String, dynamic>>())
          OHDescriptor.fromJsonMap(oh),
      ],
    ),
];

List<GroupMemberInfo> _members(_Inputs inputs) => [
  for (final m in (inputs['members'] as List).cast<Map<String, dynamic>>())
    GroupMemberInfo(
      memberIdHex: m['memberIdHex'] as String,
      displayName: m['displayName'] as String,
      ohId: m['ohId'] == null ? null : unhex(m['ohId'] as String),
      ohEndpoint: m['ohEndpoint'] as String?,
      x25519PubHex: m['x25519PubHex'] as String,
      role: m['role'] as int,
    ),
];

/// The replayed steps by their name in the vectors. Each body repeats what
/// `test/golden/tool/generate_replay_vectors.dart` did for that step and
/// returns the outputs under the recorded keys.
final Map<String, _Body> _replayed = {
  'OHKeypair.generate': (inputs) async {
    final keypair = await OHKeypair.generate();
    return {
      'privateKeyBytes': hex(keypair.privateKeyBytes),
      'publicKeyBytes': hex(keypair.publicKeyBytes),
    };
  },
  'Channel.generate': (inputs) async {
    final channel = await Channel.generate(inputs['label'] as String);
    return {
      'channelSecret': hex(channel.channelSecret),
      'id': channel.id,
      'authPublicKey': hex(channel.authPublicKey),
      'encryptionKey': hex(channel.encryptionKey),
      'qr': channel.toJson(),
    };
  },
  'ChannelRendezvous.encryptRecordContent': (inputs) async {
    final entries = _entries(inputs);
    expect(
      hex(ChannelRendezvous.encodeEntries(entries)),
      inputs['plaintext'],
      reason: 'the entries rebuilt from the inputs are the recorded ones',
    );
    return {
      'content': hex(
        await ChannelRendezvous.encryptRecordContent(
          unhex(inputs['channelSecret'] as String),
          entries,
        ),
      ),
    };
  },
  'ChannelRendezvous.buildSignedRecord': (inputs) async {
    final record = await ChannelRendezvous.buildSignedRecord(
      unhex(inputs['channelSecret'] as String),
      _entries(inputs),
      inputs['timestampMs'] as int,
    );
    return {
      'timestampMs': record.timestampMs,
      'publicKey': hex(record.publicKey),
      'content': hex(record.content),
      'signature': hex(record.signature),
    };
  },
  // The whole client operation: identity (32, 32), then the new group secret
  // (32), then the sealed box for the one other member (32, 12).
  _rotate: (inputs) async {
    final groupId = inputs['groupId'] as String;
    final members = _members(inputs);
    final keys = await KeyPair.generate();
    final client = RedPandaLightClient(
      selfNodeId: NodeId.fromPublicKey(keys),
      selfKeys: keys,
      seeds: const [],
      socketFactory: (h, p) async => throw const SocketException('offline'),
      lookup: (host) async => const <InternetAddress>[],
    );
    // Also on a failing step: no client may outlive the test and run
    // against the reset root.
    addTearDown(client.disconnect);
    client.registerGroup(
      GroupRegistration(
        groupId: groupId,
        label: inputs['label'] as String,
        isAdmin: true,
        myMemberIdHex: members.first.memberIdHex,
        mySignSeed: unhex(inputs['adminSignSeed'] as String),
        myX25519Priv: unhex(inputs['adminX25519Private'] as String),
        keyEpoch: 0,
        members: members,
      ),
    );
    final updates = <GroupStateUpdate>[];
    final subscription = client.stateUpdates.listen((update) {
      if (update is GroupStateUpdate) updates.add(update);
    });
    try {
      await client.rotateGroupKey(groupId, members: members);
    } catch (_) {
      // Expected: no peer to deliver the box over; it stays pending.
    }
    await Future<void>.delayed(Duration.zero);
    await subscription.cancel();
    await client.disconnect();
    final update = updates.last;
    return {
      'keyEpoch': update.keyEpoch,
      'cryptoStateJson': update.cryptoStateJson,
      'sealedRotationForMember': hex(
        update.pendingRotations[members[1].memberIdHex]!,
      ),
    };
  },
};

/// The steps `replay_link_onion_test.dart` replays.
const Set<String> _replayedByLinkOnion = {
  'KeyPair.generate',
  'NodeId.random',
  'ActivePeer.connect (handshake against the scripted reference node)',
  'GarlicBuilder.build plain, hops 0..3',
  'GarlicBuilder.build tagged, hops 0..3',
  'GarlicBuilder.build acked + tagged, hops 0..3, return path hops 3..6',
  'GarlicBuilder.buildRecordStore, hops 0..3',
  'GarlicBuilder.buildRecordLookup, hops 0..3, return path hops 3..5',
  'GarlicBuilder.encryptLayer, hop 2',
  'GarlicBuilder.buildPacket (packet id and padding)',
  'RgbBuilder.build (session tag)',
};

/// The steps `replay_e2e_test.dart` replays.
const Set<String> _replayedByE2e = {
  'RatchetSession.create creator, then joiner',
  'ratchet a0: alice.encrypt, bob.decrypt',
  'ratchet a1: alice.encrypt, bob.decrypt',
  'ratchet b0: bob.encrypt, alice.decrypt (DH ratchet step at alice: '
      'nonce 12, then fresh key 32)',
  'ratchet a2: alice.encrypt, bob.decrypt (DH ratchet step at bob: '
      'nonce 12, then fresh key 32)',
  'ratchet b1: bob.encrypt, alice.decrypt (DH ratchet step at alice: '
      'nonce 12, then fresh key 32)',
  'MessageCryptoV3.encrypt',
  'MessageCryptoV4.seal',
  'GroupCryptoSession.encrypt x2',
  'GroupCryptoSession.seal',
};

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
  Future<void> replay(_Step step) async {
    final name = step['name'] as String;
    random.draws.clear();
    final actual = await _replayed[name]!(
      step['inputs'] as Map<String, dynamic>,
    );
    expect(actual, step['outputs'], reason: 'outputs of "$name"');
    expect(
      [for (final draw in random.draws) draw.length],
      drawsOf(step),
      reason: 'order and sizes of the random draws of "$name"',
    );
    random.draws.clear();
  }

  tearDown(resetCryptoForTesting);

  test('the vectors are the ones this test was written for, and the three '
      'step-wise replay tests cover every step', () {
    expect(seed, 18901);
    expect(names.toSet(), hasLength(names.length), reason: 'unique names');
    expect(names, containsAll(_replayed.keys));
    expect(names.toSet(), {
      ..._replayed.keys,
      ..._replayedByLinkOnion,
      ..._replayedByE2e,
    });
    expect(
      _replayed.length + _replayedByLinkOnion.length + _replayedByE2e.length,
      names.length,
      reason: 'no step is claimed twice',
    );
    expect(drawsOf(steps[names.indexOf(_rotate)]), [32, 32, 32, 32, 12]);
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

  group('each step alone, the stream fast-forwarded to its offset', () {
    for (var i = 0; i < steps.length; i++) {
      if (!_replayed.containsKey(names[i])) continue;
      test('${names[i]} (offset ${offsetOf(i)})', () async {
        seedCrypto();
        steps.sublist(0, i).forEach(consume);
        await replay(steps[i]);
      });
    }
  });

  test('all direct-identity steps in scenario order on one stream; the '
      'draws of the steps in between are consumed', () async {
    seedCrypto();
    var replayedCount = 0;
    for (final step in steps) {
      if (_replayed.containsKey(step['name'])) {
        await replay(step);
        replayedCount++;
      } else {
        consume(step);
      }
    }
    expect(replayedCount, _replayed.length);
  });

  // What the recorded outputs of the rotation do not show on their own: the
  // group secret is the third draw of the step, as drawn.
  test(
    '$_rotate: the installed epoch is derived from the third draw',
    () async {
      final index = names.indexOf(_rotate);
      seedCrypto();
      steps.sublist(0, index).forEach(consume);
      final probe = SeededRandomSource(seed)..bytes(offsetOf(index) + 64);
      final secret = probe.bytes(32);

      final outputs = await _replayed[_rotate]!(
        steps[index]['inputs'] as Map<String, dynamic>,
      );
      expect(hex(random.draws[2]), hex(secret));
      final state =
          jsonDecode(outputs['cryptoStateJson'] as String)
              as Map<String, dynamic>;
      final outerKey = await crypto.e2e.kdf.derive(
        ikm: secret,
        salt: const [],
        info: utf8.encode('ms08-outer-v1'),
        length: 32,
      );
      expect(state['ko'], hex(outerKey));
    },
  );
}
