// Seeded replay of the transport (LINK) and garlic (ONION) steps of
// `test/golden/fixtures/replay_vectors.json` (T189 / MS-CA phase 1).
//
// The vectors were produced with `Random(18901)` in place of the secure
// source (see test/golden/README.md, "Replay vectors with seeded
// randomness"). Here the same stream feeds the `RandomSource` port, and every
// step that runs through the ports must reproduce its recorded bytes and its
// recorded draw sizes exactly.
//
// The random stream is ONE sequence over the whole scenario. The steps of
// the other formats (`OHKeypair.generate`, `Channel.generate`, everything
// from the ratchet on) are replayed by `replay_direct_identities_test.dart`
// and `replay_e2e_test.dart`; here their recorded draws are consumed from
// the stream instead, so each replayed step starts at its recorded offset.
import 'dart:convert';
import 'dart:io';

import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/garlic/garlic_builder.dart';
import 'package:redpanda_light_client/src/garlic/hop_selector.dart';
import 'package:redpanda_light_client/src/garlic/return_path.dart';
import 'package:redpanda_light_client/src/garlic/rgb_builder.dart';
import 'package:redpanda_light_client/src/models/connection_status.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';
import 'package:redpanda_light_client/src/peer_repository.dart';
import 'package:test/test.dart';

import '../golden/support/reference_node.dart';
import 'support/hex.dart';
import 'support/replay_steps.dart';
import 'support/test_random_sources.dart';

typedef _Inputs = Map<String, dynamic>;
typedef _Body = Future<Map<String, dynamic>> Function(_Inputs inputs);

List<String> _strings(dynamic list) => (list as List).cast<String>();

/// Relay hops `[from, to)` of a step's inputs.
List<GarlicHop> _hops(_Inputs inputs, int from, int to) {
  final ids = _strings(inputs['relayNodeIds']);
  final keys = _strings(inputs['relayX25519Public']);
  return [
    for (var i = from; i < to; i++)
      GarlicHop(nodeId: unhex(ids[i]), encryptionPublicKey: unhex(keys[i])),
  ];
}

ReturnPathBlock _returnPath(_Inputs inputs, int from, int to) =>
    ReturnPathBlock(
      ackOhId: unhex(inputs['ackOhId'] as String),
      ackSessionTag: unhex(inputs['ackSessionTag'] as String),
      hops: _hops(inputs, from, to),
    );

/// The replayed steps by their name in the vectors. Each body repeats what
/// `test/golden/tool/generate_replay_vectors.dart` did for that step and
/// returns the outputs it can reproduce, under the recorded keys.
final Map<String, _Body> _replayed = {
  'KeyPair.generate': (inputs) async {
    final keys = await KeyPair.generate();
    return {
      'publicKeyBytes': hex(keys.publicKeyBytes),
      'verifyKeyBytes': hex(keys.verifyKeyBytes),
      'nodeId': NodeId.fromPublicKey(keys).toHex(),
    };
  },
  'NodeId.random': (inputs) async {
    return {'nodeId': NodeId.random().toHex()};
  },
  'ActivePeer.connect (handshake against the scripted reference node)':
      (inputs) async {
        final node = await ReferenceNode.create();
        final keys = await KeyPair.generate();
        final peer = ActivePeer(
          protocol24: false,
          address: 'golden:23',
          selfNodeId: NodeId.fromPublicKey(keys),
          selfKeys: keys,
          socketFactory: (h, p) async => node,
          onStatusChange: (ConnectionStatus _) {},
          onDisconnect: () {},
        );
        // Also on a failing step: no peer (timer, socket chain) may outlive
        // the test and run against the reset root.
        addTearDown(peer.disconnect);
        await peer.connect();
        await node.keysReady.future.timeout(const Duration(seconds: 10));
        await eventually(
          () => node.clientFrames.isNotEmpty || node.failure != null,
          what: 'first encrypted client frame',
        );
        if (node.failure != null) throw StateError('node: ${node.failure}');
        final out = {
          'clientPublicExport': hex(node.clientExport!),
          'clientEphemeralPublic': hex(node.clientEphemeral!),
          'sharedSecret': hex(node.sharedSecret!),
          'clientKey': hex(node.clientKey!),
          'serverKey': hex(node.serverKey!),
          'firstClientFrame': hex(node.clientFrames.first.raw),
          'firstClientFramePlaintext': hex(node.clientFrames.first.plaintext),
        };
        return out;
      },
  'GarlicBuilder.build plain, hops 0..3': (inputs) async {
    return {
      'packet': hex(
        await GarlicBuilder.build(
          hops: _hops(inputs, 0, 3),
          ohId: unhex(inputs['ohId'] as String),
          payload: unhex(inputs['payload'] as String),
        ),
      ),
    };
  },
  'GarlicBuilder.build tagged, hops 0..3': (inputs) async {
    return {
      'packet': hex(
        await GarlicBuilder.build(
          hops: _hops(inputs, 0, 3),
          ohId: unhex(inputs['ohId'] as String),
          payload: unhex(inputs['payload'] as String),
          sessionTag: unhex(inputs['sessionTag'] as String),
        ),
      ),
    };
  },
  'GarlicBuilder.build acked + tagged, hops 0..3, return path hops 3..6':
      (inputs) async {
        return {
          'packet': hex(
            await GarlicBuilder.build(
              hops: _hops(inputs, 0, 3),
              ohId: unhex(inputs['ohId'] as String),
              payload: unhex(inputs['payload'] as String),
              sessionTag: unhex(inputs['sessionTag'] as String),
              returnPath: _returnPath(inputs, 3, 6),
            ),
          ),
        };
      },
  'GarlicBuilder.buildRecordStore, hops 0..3': (inputs) async {
    return {
      'packet': hex(
        await GarlicBuilder.buildRecordStore(
          hops: _hops(inputs, 0, 3),
          kademliaStore: unhex(inputs['kademliaStore'] as String),
        ),
      ),
    };
  },
  'GarlicBuilder.buildRecordLookup, hops 0..3, return path hops 3..5':
      (inputs) async {
        return {
          'packet': hex(
            await GarlicBuilder.buildRecordLookup(
              hops: _hops(inputs, 0, 3),
              recordKey: unhex(inputs['recordKey'] as String),
              returnPath: _returnPath(inputs, 3, 5),
            ),
          ),
        };
      },
  'GarlicBuilder.encryptLayer, hop 2': (inputs) async {
    return {
      'body': hex(
        await GarlicBuilder.encryptLayer(
          unhex(inputs['hopX25519Public'] as String),
          unhex(inputs['hopNodeId'] as String),
          unhex(inputs['plaintext'] as String),
        ),
      ),
    };
  },
  'GarlicBuilder.buildPacket (packet id and padding)': (inputs) async {
    return {
      'packet': hex(
        GarlicBuilder.buildPacket(
          unhex(inputs['firstHopNodeId'] as String),
          unhex(inputs['body'] as String),
        ),
      ),
    };
  },
  'RgbBuilder.build (session tag)': (inputs) async {
    final repository = InMemoryPeerRepository();
    await repository.load();
    repository.addAll(['10.0.0.1:59558']);
    repository.updatePeer(
      '10.0.0.1:59558',
      nodeId: inputs['relayNodeId'] as String,
      encryptionPublicKey: inputs['relayX25519Public'] as String,
    );
    final rgb = RgbBuilder(
      HopSelector(repository),
    ).build(ohId: unhex(inputs['ohId'] as String))!;
    return {
      'sessionTag': hex(rgb.sessionTag),
      'hopNodeIds': [for (final h in rgb.hops) hex(h.nodeId)],
    };
  },
};

/// The steps before the last replayed one that belong to another replay
/// test. Their draws are consumed, their outputs are not checked here.
const Set<String> _skippedBeforeLastReplayed = {
  'OHKeypair.generate',
  'Channel.generate',
};

void main() {
  final document =
      jsonDecode(
            File('test/golden/fixtures/replay_vectors.json').readAsStringSync(),
          )
          as Map<String, dynamic>;
  final seed = document['seed'] as int;
  final steps = (document['steps'] as List).cast<Map<String, dynamic>>();
  List<int> drawsOf(Map<String, dynamic> step) =>
      (step['randomDraws'] as List).cast<int>();

  late RecordingRandomSource random;

  /// A fresh stream from the start, installed as the random source of every
  /// port.
  void seedCrypto() {
    random = RecordingRandomSource(SeededRandomSource(seed));
    overrideCryptoForTesting(CryptoRoot.standard(random: random));
  }

  /// Consumes the recorded draws of [step] without running it.
  void consume(Map<String, dynamic> step) {
    for (final size in drawsOf(step)) {
      random.bytes(size);
    }
    random.draws.clear();
  }

  /// Runs [step] at the current position of the stream and requires its
  /// recorded outputs and draw sizes.
  Future<void> replay(Map<String, dynamic> step) async {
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

  test('the vectors are the ones this test was written for', () {
    expect(seed, 18901);
    final names = [for (final step in steps) step['name'] as String];
    expect(names.toSet(), hasLength(names.length), reason: 'unique names');
    expect(
      _replayed.keys.toSet(),
      linkOnionReplaySteps,
      reason: 'a body for exactly the steps this file claims',
    );
    expect(names, containsAll(linkOnionReplaySteps));
    expect(names, containsAll(_skippedBeforeLastReplayed));
    // Every step up to the last replayed one is either replayed or skipped
    // on purpose; nothing in between is passed over silently.
    final last = names.lastIndexWhere(linkOnionReplaySteps.contains);
    expect(names.sublist(0, last + 1).toSet(), {
      ...linkOnionReplaySteps,
      ..._skippedBeforeLastReplayed,
    });
    expect(names.first, 'KeyPair.generate');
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
      final name = steps[i]['name'] as String;
      if (!linkOnionReplaySteps.contains(name)) continue;
      final offset = [
        for (final before in steps.sublist(0, i)) ...drawsOf(before),
      ].fold<int>(0, (a, b) => a + b);
      test('$name (offset $offset)', () async {
        seedCrypto();
        steps.sublist(0, i).forEach(consume);
        await replay(steps[i]);
      });
    }
  });

  test('all transport and garlic steps in scenario order on one stream; the '
      'draws of the steps in between are consumed', () async {
    seedCrypto();
    var replayedCount = 0;
    for (final step in steps) {
      final name = step['name'] as String;
      if (linkOnionReplaySteps.contains(name)) {
        await replay(step);
        replayedCount++;
        if (replayedCount == linkOnionReplaySteps.length) break;
      } else {
        expect(_skippedBeforeLastReplayed, contains(name));
        consume(step);
      }
    }
    expect(replayedCount, linkOnionReplaySteps.length);
  });
}
