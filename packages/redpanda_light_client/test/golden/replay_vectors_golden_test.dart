// Golden test of the replay vectors' random contract — T189 / MS-CA phase 1.
// See test/golden/README.md. `fixtures/replay_vectors.json` holds the outputs
// of one scenario run with `Random(seed)` in place of `Random.secure()`. The
// byte-equality replay of that scenario is written in a later step (it needs
// the `RandomSource` port). This test pins what that replay relies on and
// needs no code under test at all: the draws are cut, in the recorded order
// and sizes, from one `dart:math` `Random(seed)` stream, and they sit where
// the formats put their random fields.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:test/test.dart';

import 'support/reference_crypto.dart';

void main() {
  final document =
      jsonDecode(
            File('test/golden/fixtures/replay_vectors.json').readAsStringSync(),
          )
          as Map<String, dynamic>;
  final steps = (document['steps'] as List).cast<Map<String, dynamic>>();
  final trace = (document['randomDrawTrace'] as List).cast<int>();
  final seed = document['seed'] as int;

  // The stream, cut into the recorded draws.
  final random = Random(seed);
  final draws = <String, List<Uint8List>>{};
  for (final step in steps) {
    draws[step['name'] as String] = [
      for (final size in (step['randomDraws'] as List).cast<int>())
        Uint8List.fromList(List.generate(size, (_) => random.nextInt(256))),
    ];
  }

  /// Draw [index] of the step whose name starts with [prefix].
  Uint8List draw(String prefix, int index) {
    final name = draws.keys.singleWhere((n) => n.startsWith(prefix));
    return draws[name]![index];
  }

  /// Output [key] of the step whose name starts with [prefix].
  dynamic output(String prefix, String key) {
    final step = steps.singleWhere(
      (s) => (s['name'] as String).startsWith(prefix),
    );
    return (step['outputs'] as Map<String, dynamic>)[key];
  }

  test('fixed: the trace is complete and Random(seed) is the pinned '
      'stream', () {
    expect(seed, 18901);
    expect([
      for (final step in steps) ...(step['randomDraws'] as List).cast<int>(),
    ], trace);
    expect(trace.fold<int>(0, (a, b) => a + b), document['totalRandomBytes']);
    // If this fails, dart:math's seeded generator changed and the vectors
    // cannot be replayed with `Random(seed)` any more — that is not a change
    // of the code under test.
    final first = Random(seed);
    expect(
      hex(List.generate(64, (_) => first.nextInt(256))),
      document['randomStreamFirst64Bytes'],
    );
    expect(
      document['randomStreamFirst64Bytes'],
      '88512e1374caa5fe76e81b3ca61d13d228e4ea401a89167b47e74fe6b39defb5'
      'ff529143d5f850aa39cb188cfd097f971b2572aed4f178ef312766f9649a0f51',
    );
  });

  test('fixed: the draw sizes per step', () {
    expect({
      for (final step in steps) step['name'] as String: step['randomDraws'],
    }, _expectedDraws);
  });

  test('reference: the draws sit where the formats put their random '
      'fields', () async {
    // Key generation: a draw is the private key / seed itself.
    final identity = unhex(
      output('KeyPair.generate', 'publicKeyBytes') as String,
    );
    expect(
      hex(identity.sublist(0, 32)),
      hex(await refEd25519Public(draw('KeyPair.generate', 0))),
    );
    expect(
      hex(identity.sublist(32)),
      hex(await refX25519Public(draw('KeyPair.generate', 1))),
    );
    expect(
      output('OHKeypair.generate', 'privateKeyBytes'),
      hex(draw('OHKeypair.generate', 0)),
    );
    expect(output('NodeId.random', 'nodeId'), hex(draw('NodeId.random', 0)));
    expect(
      output('Channel.generate', 'channelSecret'),
      hex(draw('Channel.generate', 0)),
    );
    expect(
      output('ActivePeer.connect', 'clientEphemeralPublic'),
      hex(await refX25519Public(draw('ActivePeer.connect', 2))),
    );

    // Garlic: layers are built innermost first, so the OUTER layer of a
    // 3-hop packet uses draws 4 (ephemeral key) and 5 (nonce); then the
    // packet id (4 bytes) and the padding up to 2048.
    for (final name in [
      'GarlicBuilder.build plain',
      'GarlicBuilder.build tagged',
      'GarlicBuilder.build acked',
      'GarlicBuilder.buildRecordStore',
      'GarlicBuilder.buildRecordLookup',
    ]) {
      final packet = unhex(output(name, 'packet') as String);
      expect(packet.length, 2048, reason: name);
      expect(hex(packet.sublist(1, 5)), hex(draw(name, 6)), reason: name);
      expect(hex(packet.sublist(25, 37)), hex(draw(name, 5)), reason: name);
      expect(
        hex(packet.sublist(37, 69)),
        hex(await refX25519Public(draw(name, 4))),
        reason: name,
      );
      final padding = draw(name, 7);
      expect(
        hex(packet.sublist(2048 - padding.length)),
        hex(padding),
        reason: name,
      );
    }
    final body = unhex(output('GarlicBuilder.encryptLayer', 'body') as String);
    expect(
      hex(body.sublist(12, 44)),
      hex(await refX25519Public(draw('GarlicBuilder.encryptLayer', 0))),
    );
    expect(
      hex(body.sublist(0, 12)),
      hex(draw('GarlicBuilder.encryptLayer', 1)),
    );
    final assembled = unhex(
      output('GarlicBuilder.buildPacket', 'packet') as String,
    );
    expect(
      hex(assembled.sublist(1, 5)),
      hex(draw('GarlicBuilder.buildPacket', 0)),
    );
    expect(
      hex(assembled.sublist(525)),
      hex(draw('GarlicBuilder.buildPacket', 1)),
    );
    expect(
      output('RgbBuilder.build', 'sessionTag'),
      hex(draw('RgbBuilder.build', 0)),
    );

    // 1:1: the joiner's first ratchet key, the envelope nonces, the fresh
    // key of a DH ratchet step.
    final bobState =
        jsonDecode(output('RatchetSession.create', 'bobState') as String)
            as Map<String, dynamic>;
    expect(bobState['ownPriv'], hex(draw('RatchetSession.create', 0)));
    for (final name in ['a0', 'a1', 'b0', 'a2', 'b1']) {
      final envelope = unhex(output('ratchet $name', 'envelope') as String);
      expect(
        hex(envelope.sublist(41, 53)),
        hex(draw('ratchet $name', 0)),
        reason: name,
      );
    }
    for (final name in ['b0', 'a2', 'b1']) {
      final receiver =
          jsonDecode(
                output('ratchet $name', 'receiverStateAfterDecrypt') as String,
              )
              as Map<String, dynamic>;
      expect(
        receiver['ownPriv'],
        hex(draw('ratchet $name', 1)),
        reason: '$name: fresh ratchet key of the DH step',
      );
    }
    expect(
      (output('MessageCryptoV3.encrypt', 'payload') as String).substring(2, 26),
      hex(draw('MessageCryptoV3.encrypt', 0)),
    );
    expect(
      (output('MessageCryptoV4.seal', 'payload') as String).substring(82, 106),
      hex(draw('MessageCryptoV4.seal', 0)),
    );

    // Groups: per envelope the inner nonce is drawn BEFORE the outer one;
    // the sealed box draws its ephemeral key before its nonce.
    final envelopes =
        (output('GroupCryptoSession.encrypt', 'envelopes') as List)
            .cast<String>();
    for (var i = 0; i < envelopes.length; i++) {
      expect(
        envelopes[i].substring(10, 34),
        hex(draw('GroupCryptoSession.encrypt', 2 * i + 1)),
        reason: 'outer nonce of envelope $i',
      );
    }
    final box = unhex(output('GroupCryptoSession.seal', 'box') as String);
    expect(
      hex(box.sublist(1, 33)),
      hex(await refX25519Public(draw('GroupCryptoSession.seal', 0))),
    );
    expect(hex(box.sublist(33, 45)), hex(draw('GroupCryptoSession.seal', 1)));

    // Rendezvous record: the content starts with its nonce.
    expect(
      (output('ChannelRendezvous.encryptRecordContent', 'content') as String)
          .substring(0, 24),
      hex(draw('ChannelRendezvous.encryptRecordContent', 0)),
    );
    expect(
      (output('ChannelRendezvous.buildSignedRecord', 'content') as String)
          .substring(0, 24),
      hex(draw('ChannelRendezvous.buildSignedRecord', 0)),
    );

    // Client: the new group secret is drawn before the box is sealed.
    final state =
        jsonDecode(
              output('RedPandaLightClient.rotateGroupKey', 'cryptoStateJson')
                  as String,
            )
            as Map<String, dynamic>;
    final secret = draw('RedPandaLightClient.rotateGroupKey', 2);
    expect(
      state['ko'],
      hex(
        refHkdf(ikm: secret, salt: const [], info: 'ms08-outer-v1', length: 32),
      ),
    );
    final rotation = unhex(
      output('RedPandaLightClient.rotateGroupKey', 'sealedRotationForMember')
          as String,
    );
    expect(
      hex(rotation.sublist(1, 33)),
      hex(await refX25519Public(draw('RedPandaLightClient.rotateGroupKey', 3))),
    );
    expect(
      hex(rotation.sublist(33, 45)),
      hex(draw('RedPandaLightClient.rotateGroupKey', 4)),
    );
  });
}

/// The sizes of the random draws per scenario step, in order — what the
/// crypto refactoring must not change.
const Map<String, List<int>> _expectedDraws = {
  'KeyPair.generate': [32, 32],
  'OHKeypair.generate': [32],
  'NodeId.random': [20],
  'Channel.generate': [32],
  'ActivePeer.connect (handshake against the scripted reference node)': [
    32,
    32,
    32,
  ],
  'GarlicBuilder.build plain, hops 0..3': [32, 12, 32, 12, 32, 12, 4, 1464],
  'GarlicBuilder.build tagged, hops 0..3': [32, 12, 32, 12, 32, 12, 4, 1448],
  'GarlicBuilder.build acked + tagged, hops 0..3, return path hops 3..6': [
    32,
    12,
    32,
    12,
    32,
    12,
    4,
    1254,
  ],
  'GarlicBuilder.buildRecordStore, hops 0..3': [32, 12, 32, 12, 32, 12, 4, 613],
  'GarlicBuilder.buildRecordLookup, hops 0..3, return path hops 3..5': [
    32,
    12,
    32,
    12,
    32,
    12,
    4,
    1627,
  ],
  'GarlicBuilder.encryptLayer, hop 2': [32, 12],
  'GarlicBuilder.buildPacket (packet id and padding)': [4, 1523],
  'RgbBuilder.build (session tag)': [16],
  'RatchetSession.create creator, then joiner': [32],
  'ratchet a0: alice.encrypt, bob.decrypt': [12],
  'ratchet a1: alice.encrypt, bob.decrypt': [12],
  'ratchet b0: bob.encrypt, alice.decrypt (DH ratchet step at alice: nonce 12, then fresh key 32)':
      [12, 32],
  'ratchet a2: alice.encrypt, bob.decrypt (DH ratchet step at bob: nonce 12, then fresh key 32)':
      [12, 32],
  'ratchet b1: bob.encrypt, alice.decrypt (DH ratchet step at alice: nonce 12, then fresh key 32)':
      [12, 32],
  'MessageCryptoV3.encrypt': [12],
  'MessageCryptoV4.seal': [12],
  'GroupCryptoSession.encrypt x2': [12, 12, 12, 12],
  'GroupCryptoSession.seal': [32, 12],
  'ChannelRendezvous.encryptRecordContent': [12],
  'ChannelRendezvous.buildSignedRecord': [12],
  'RedPandaLightClient.rotateGroupKey (offline admin, one other member)': [
    32,
    32,
    32,
    32,
    12,
  ],
};
