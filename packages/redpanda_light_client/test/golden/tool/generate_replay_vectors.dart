// Generator of `test/golden/fixtures/replay_vectors.json` (T189 / MS-CA
// phase 1), and the scenario itself as a library function.
//
// NOT part of the test run: the file name does not end in `_test.dart`, and
// the body of `main` is skipped unless RP_REPLAY_GENERATE=1.
//
// [runReplayScenario] runs one fixed, strictly sequential scenario through
// every format with internal randomness and reports each step's outputs as
// hex. It knows nothing about where the randomness comes from:
//
// - The generator (`main`) only makes sense on a tree where the randomness is
//   seeded and traced, i.e. with
//   `test/golden/fixtures/replay_seeded_random.patch` applied (see
//   test/golden/README.md for the exact commands). Without the patch no draw
//   is traced and the generator refuses to write.
// - The replay test of a later step lives OUTSIDE `test/golden` (in
//   `test/crypto_core/`), imports this file
//   (`import '../golden/tool/generate_replay_vectors.dart' show
//   runReplayScenario;`), installs its seeded random source, runs the same
//   scenario and compares every step with the JSON. It must not re-type the
//   scenario.
//
// The scenario deliberately uses only the entry points the golden tests use
// and none of the key-pair types, so this file compiles unchanged against
// the API of the later steps.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/crypto/channel_message.dart';
import 'package:redpanda_light_client/src/crypto/channel_rendezvous.dart';
import 'package:redpanda_light_client/src/crypto/group_crypto.dart';
import 'package:redpanda_light_client/src/crypto/message_crypto_v3.dart';
import 'package:redpanda_light_client/src/crypto/message_crypto_v4.dart';
import 'package:redpanda_light_client/src/crypto/oh_keypair.dart';
import 'package:redpanda_light_client/src/crypto/ratchet.dart';
import 'package:redpanda_light_client/src/domain/channel.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';
import 'package:redpanda_light_client/src/domain/oh_descriptor.dart';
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

import '../support/golden_file.dart';
import '../support/reference_crypto.dart';
import '../support/reference_node.dart';

/// Seed of the patched `CryptoUtils._random` — must equal the patch file.
const int seed = 18901;

/// Zone key under which the patched `CryptoUtils.randomBytes` reports the
/// size of every draw — must equal the patch file.
const Symbol traceKey = #rpReplayRandomTrace;

void main() {
  final enabled = Platform.environment['RP_REPLAY_GENERATE'] == '1';

  test(
    'generate replay_vectors.json',
    skip: enabled ? false : 'generator — set RP_REPLAY_GENERATE=1',
    () async {
      final trace = <int>[];
      final steps = <Map<String, dynamic>>[];
      var traced = 0;
      await runZoned(
        () => runReplayScenario((name, inputs, outputs) {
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
          'test/golden/fixtures/replay_seeded_random.patch first',
        );
      }
      // Self-check that the tree really drew from Random(seed): the first
      // step is `KeyPair.generate`, whose two draws (Ed25519 seed, X25519
      // private key) are the first 64 bytes of the stream, and its public
      // export is what the reference derives from exactly those bytes.
      final random = Random(seed);
      final firstBytes = List<int>.generate(64, (_) => random.nextInt(256));
      expect(steps.first['name'], 'KeyPair.generate');
      expect(
        (steps.first['outputs'] as Map)['publicKeyBytes'],
        hex(
          cat([
            await refEd25519Public(firstBytes.sublist(0, 32)),
            await refX25519Public(firstBytes.sublist(32)),
          ]),
        ),
        reason: 'the tree does not draw from Random($seed)',
      );

      final document = <String, dynamic>{
        'description':
            'Replay vectors with seeded randomness (T189 / MS-CA phase 1). '
            'See test/golden/README.md.',
        'generatedOn':
            'redpanda-mobile main 4f7f329 + '
            'test/golden/fixtures/replay_seeded_random.patch',
        'seed': seed,
        'randomContract':
            'bytes(n) = List.generate(n, (_) => random.nextInt(256)) with '
            'one shared dart:math Random(seed), draws in exactly the order '
            'and sizes of randomDrawTrace',
        'randomStreamFirst64Bytes': hex(firstBytes),
        'totalRandomBytes': trace.fold<int>(0, (a, b) => a + b),
        'randomDrawTrace': trace,
        'steps': steps,
      };
      goldenFixture('replay_vectors.json').writeAsStringSync(
        '${const JsonEncoder.withIndent(' ').convert(document)}\n',
      );
    },
  );
}

/// Receives one finished step of [runReplayScenario]: its name in the
/// vectors, its fixed inputs and the outputs to compare (hex or JSON
/// strings). It is called right after the step completed and before the next
/// one starts, so a caller that counts random draws can cut its trace here.
typedef ReplayStepSink =
    void Function(
      String name,
      Map<String, dynamic> inputs,
      Map<String, dynamic> outputs,
    );

/// The replay scenario: every step of `fixtures/replay_vectors.json`, in
/// order, each awaited before the next, in the calling isolate.
///
/// All randomness comes from the code under test, so the caller decides
/// which stream it draws from — the generator through the patch, a replay
/// test through the `RandomSource` it installed before the call. With the
/// stream of the README's contract every reported `outputs` map equals the
/// recorded one, and the draws between two [onStep] calls are that step's
/// `randomDraws`.
Future<void> runReplayScenario(ReplayStepSink onStep) async {
  /// Runs one step, awaits it and reports it.
  Future<void> step(
    String name,
    Map<String, dynamic> inputs,
    Future<Map<String, dynamic>> Function() body,
  ) async {
    onStep(name, inputs, await body());
  }

  // ---- fixed inputs ------------------------------------------------------
  final relayPrivate = [
    for (var i = 0; i < 6; i++) pattern(32, 0x20 + 17 * i, 3 + 2 * i),
  ];
  final relayPublic = [for (final p in relayPrivate) await refX25519Public(p)];
  final relayNodeId = [
    for (var i = 0; i < 6; i++) pattern(20, 0xc0 + 5 * i, 7),
  ];
  List<GarlicHop> hops(int from, int to) => [
    for (var i = from; i < to; i++)
      GarlicHop(nodeId: relayNodeId[i], encryptionPublicKey: relayPublic[i]),
  ];
  final relayInputs = {
    'relayNodeIds': [for (final id in relayNodeId) hex(id)],
    'relayX25519Private': [for (final p in relayPrivate) hex(p)],
    'relayX25519Public': [for (final p in relayPublic) hex(p)],
  };
  final ohId = pattern(20, 0x70, 3);
  final sessionTag = pattern(16, 0xe0, 1);
  final ackOhId = pattern(20, 0x15, 9);
  final ackTag = pattern(16, 0x0f, 13);
  final payload = pattern(300, 0x41, 5);

  final channelKey = pattern(32, 0x42, 3);
  const channelId =
      '5d0c1f0e9a7b6c5d4e3f2a1b0c9d8e7f6a5b4c3d2e1f0a9b8c7d6e5f4a3b2c1d';
  ChannelMessage message(int index, String content) => ChannelMessage(
    messageId: pattern(16, 0x30 + index, 5),
    timestampMs: 1797000000000 + index,
    content: content,
  );
  Map<String, dynamic> messageInputs(ChannelMessage m) => {
    'messageId': hex(m.messageId),
    'timestampMs': m.timestampMs,
    'content': m.content,
    'encoded': hex(m.encode()),
  };

  // ---- key generation ----------------------------------------------------
  await step('KeyPair.generate', const {}, () async {
    final keys = await KeyPair.generate();
    return {
      'publicKeyBytes': hex(keys.publicKeyBytes),
      'verifyKeyBytes': hex(keys.verifyKeyBytes),
      'nodeId': NodeId.fromPublicKey(keys).toHex(),
    };
  });

  await step('OHKeypair.generate', const {}, () async {
    final keypair = await OHKeypair.generate();
    return {
      'privateKeyBytes': hex(keypair.privateKeyBytes),
      'publicKeyBytes': hex(keypair.publicKeyBytes),
    };
  });

  await step('NodeId.random', const {}, () async {
    return {'nodeId': NodeId.random().toHex()};
  });

  await step('Channel.generate', const {'label': 'Replay'}, () async {
    final channel = await Channel.generate('Replay');
    return {
      'channelSecret': hex(channel.channelSecret),
      'id': channel.id,
      'authPublicKey': hex(channel.authPublicKey),
      'encryptionKey': hex(channel.encryptionKey),
      'qr': channel.toJson(),
    };
  });

  // ---- transport: the client's ephemeral key -------------------------------
  await step(
    'ActivePeer.connect (handshake against the scripted reference node)',
    {
      'nodeIdentitySignSeed': hex(ReferenceNode.identitySignSeed),
      'nodeIdentityEncryptionPrivate': hex(
        ReferenceNode.identityEncryptionPrivate,
      ),
      'nodeEphemeralPrivate': hex(ReferenceNode.ephemeralPrivate),
      'note':
          'draws: KeyPair.generate (32, 32), then the ephemeral X25519 '
          'key of the key exchange (32)',
    },
    () async {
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
      peer.disconnect();
      return out;
    },
  );

  // ---- garlic ------------------------------------------------------------
  final garlicInputs = {
    ...relayInputs,
    'ohId': hex(ohId),
    'payload': hex(payload),
  };
  await step(
    'GarlicBuilder.build plain, hops 0..3',
    {
      ...garlicInputs,
      'note':
          'draws per layer, innermost first: 32 (ephemeral key), 12 '
          '(nonce); then buildPacket: 4 (packet id), padding',
    },
    () async {
      return {
        'packet': hex(
          await GarlicBuilder.build(
            hops: hops(0, 3),
            ohId: ohId,
            payload: payload,
          ),
        ),
      };
    },
  );

  await step(
    'GarlicBuilder.build tagged, hops 0..3',
    {...garlicInputs, 'sessionTag': hex(sessionTag)},
    () async {
      return {
        'packet': hex(
          await GarlicBuilder.build(
            hops: hops(0, 3),
            ohId: ohId,
            payload: payload,
            sessionTag: sessionTag,
          ),
        ),
      };
    },
  );

  await step(
    'GarlicBuilder.build acked + tagged, hops 0..3, return path hops 3..6',
    {
      ...garlicInputs,
      'sessionTag': hex(sessionTag),
      'ackOhId': hex(ackOhId),
      'ackSessionTag': hex(ackTag),
    },
    () async {
      return {
        'packet': hex(
          await GarlicBuilder.build(
            hops: hops(0, 3),
            ohId: ohId,
            payload: payload,
            sessionTag: sessionTag,
            returnPath: ReturnPathBlock(
              ackOhId: ackOhId,
              ackSessionTag: ackTag,
              hops: hops(3, 6),
            ),
          ),
        ),
      };
    },
  );

  final kademliaStore = pattern(1171, 0x33, 7);
  await step(
    'GarlicBuilder.buildRecordStore, hops 0..3',
    {...relayInputs, 'kademliaStore': hex(kademliaStore)},
    () async {
      return {
        'packet': hex(
          await GarlicBuilder.buildRecordStore(
            hops: hops(0, 3),
            kademliaStore: kademliaStore,
          ),
        ),
      };
    },
  );

  final recordKey = pattern(20, 0x99, 5);
  await step(
    'GarlicBuilder.buildRecordLookup, hops 0..3, return path hops 3..5',
    {
      ...relayInputs,
      'recordKey': hex(recordKey),
      'ackOhId': hex(ackOhId),
      'ackSessionTag': hex(ackTag),
    },
    () async {
      return {
        'packet': hex(
          await GarlicBuilder.buildRecordLookup(
            hops: hops(0, 3),
            recordKey: recordKey,
            returnPath: ReturnPathBlock(
              ackOhId: ackOhId,
              ackSessionTag: ackTag,
              hops: hops(3, 5),
            ),
          ),
        ),
      };
    },
  );

  final layerPlaintext = pattern(77, 0x5a, 3);
  await step(
    'GarlicBuilder.encryptLayer, hop 2',
    {
      'hopX25519Public': hex(relayPublic[2]),
      'hopX25519Private': hex(relayPrivate[2]),
      'hopNodeId': hex(relayNodeId[2]),
      'plaintext': hex(layerPlaintext),
    },
    () async {
      return {
        'body': hex(
          await GarlicBuilder.encryptLayer(
            relayPublic[2],
            relayNodeId[2],
            layerPlaintext,
          ),
        ),
      };
    },
  );

  final packetBody = pattern(500, 0x21, 3);
  await step(
    'GarlicBuilder.buildPacket (packet id and padding)',
    {'firstHopNodeId': hex(relayNodeId[1]), 'body': hex(packetBody)},
    () async {
      return {
        'packet': hex(GarlicBuilder.buildPacket(relayNodeId[1], packetBody)),
      };
    },
  );

  await step(
    'RgbBuilder.build (session tag)',
    {
      'ohId': hex(ohId),
      'relayNodeId': hex(relayNodeId[0]),
      'relayX25519Public': hex(relayPublic[0]),
      'note':
          'one known relay; only the 16-byte session tag is recorded '
          '(expiry is wall clock)',
    },
    () async {
      final repository = InMemoryPeerRepository();
      await repository.load();
      repository.addAll(['10.0.0.1:59558']);
      repository.updatePeer(
        '10.0.0.1:59558',
        nodeId: hex(relayNodeId[0]),
        encryptionPublicKey: hex(relayPublic[0]),
      );
      final rgb = RgbBuilder(HopSelector(repository)).build(ohId: ohId)!;
      return {
        'sessionTag': hex(rgb.sessionTag),
        'hopNodeIds': [for (final h in rgb.hops) hex(h.nodeId)],
      };
    },
  );

  // ---- 1:1 ratchet ---------------------------------------------------------
  final a = [for (var i = 0; i < 3; i++) message(i, 'alice message $i — ä€')];
  final b = [for (var i = 0; i < 2; i++) message(100 + i, 'bob message $i')];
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

  Future<void> exchange(
    String name,
    RatchetSession sender,
    RatchetSession receiver,
    ChannelMessage sent,
  ) {
    return step(
      name,
      {'channelId': channelId, 'message': messageInputs(sent)},
      () async {
        final envelope = await sender.encrypt(sent, channelId);
        final senderState = sender.toJson();
        final received = await receiver.decrypt(envelope, channelId);
        return {
          'envelope': hex(envelope),
          'senderStateAfterEncrypt': senderState,
          'decryptedEncoded': hex(received.encode()),
          'receiverStateAfterDecrypt': receiver.toJson(),
        };
      },
    );
  }

  await exchange('ratchet a0: alice.encrypt, bob.decrypt', alice, bob, a[0]);
  await exchange('ratchet a1: alice.encrypt, bob.decrypt', alice, bob, a[1]);
  await exchange(
    'ratchet b0: bob.encrypt, alice.decrypt (DH ratchet step at alice: '
    'nonce 12, then fresh key 32)',
    bob,
    alice,
    b[0],
  );
  await exchange(
    'ratchet a2: alice.encrypt, bob.decrypt (DH ratchet step at bob: '
    'nonce 12, then fresh key 32)',
    alice,
    bob,
    a[2],
  );
  await exchange(
    'ratchet b1: bob.encrypt, alice.decrypt (DH ratchet step at alice: '
    'nonce 12, then fresh key 32)',
    bob,
    alice,
    b[1],
  );

  await step(
    'MessageCryptoV3.encrypt',
    {
      'channelKey': hex(channelKey),
      'channelId': channelId,
      'message': messageInputs(a[1]),
    },
    () async {
      return {
        'payload': hex(
          await MessageCryptoV3.encrypt(a[1], channelKey, channelId),
        ),
      };
    },
  );

  final messageKey = pattern(32, 0x77, 5);
  final ratchetPublic = pattern(32, 0x09, 7);
  await step(
    'MessageCryptoV4.seal',
    {
      'messageKey': hex(messageKey),
      'ratchetPublicKey': hex(ratchetPublic),
      'previousChainLength': 7,
      'chainCounter': 9,
      'plaintext': hex(a[0].encode()),
      'channelId': channelId,
    },
    () async {
      return {
        'payload': hex(
          await MessageCryptoV4.seal(
            messageKey: messageKey,
            ratchetPublicKey: ratchetPublic,
            previousChainLength: 7,
            chainCounter: 9,
            plaintext: a[0].encode(),
            channelId: channelId,
          ),
        ),
      };
    },
  );

  // ---- groups --------------------------------------------------------------
  const groupId =
      '9f3c2b1a0d4e5f60718293a4b5c6d7e8f9a0b1c2d3e4f5061728394a5b6c7d8e';
  final groupSecret = pattern(32, 0x61, 7);
  final aliceSeed = pattern(32, 0x01, 3);
  final bobSeed = pattern(32, 0x02, 5);
  final aliceId = await refEd25519Public(aliceSeed);
  final bobId = await refEd25519Public(bobSeed);
  final aliceX25519Private = pattern(32, 0x57, 13);
  final bobX25519Private = pattern(32, 0x58, 13);
  final bobX25519Public = await refX25519Public(bobX25519Private);
  final groupPlaintext = [
    for (var i = 0; i < 2; i++)
      Uint8List.fromList(utf8.encode('group message $i — ä€')),
  ];
  await step(
    'GroupCryptoSession.encrypt x2',
    {
      'groupId': groupId,
      'epoch': 1,
      'groupSecret': hex(groupSecret),
      'members': [hex(aliceId), hex(bobId)],
      'senderSignSeed': hex(aliceSeed),
      'plaintexts': [for (final p in groupPlaintext) hex(p)],
      'note': 'per encrypt: inner nonce 12, then outer nonce 12',
    },
    () async {
      final session = GroupCryptoSession.empty(groupId);
      await session.installEpoch(1, groupSecret, [hex(aliceId), hex(bobId)]);
      final envelopes = <String>[];
      for (final plaintext in groupPlaintext) {
        envelopes.add(
          hex(
            await session.encrypt(
              plaintext,
              myMemberIdHex: hex(aliceId),
              mySignSeed: aliceSeed,
            ),
          ),
        );
      }
      return {'envelopes': envelopes, 'stateAfter': session.toJson()};
    },
  );

  final control = pattern(180, 0x2a, 7);
  await step(
    'GroupCryptoSession.seal',
    {
      'groupId': groupId,
      'memberX25519Private': hex(bobX25519Private),
      'memberX25519Public': hex(bobX25519Public),
      'plaintext': hex(control),
      'note': 'ephemeral key 32, then nonce 12',
    },
    () async {
      return {
        'box': hex(
          await GroupCryptoSession.seal(
            control,
            memberX25519Pub: bobX25519Public,
            groupId: groupId,
          ),
        ),
      };
    },
  );

  // ---- rendezvous record ----------------------------------------------------
  final channelSecret = pattern(32, 0x5e, 7);
  const nowMs = 1797000000000;
  final entry = RendezvousEntry(
    participantId: ChannelRendezvous.participantId(
      channelSecret,
      isCreator: true,
    ),
    name: 'Alice — ä',
    entryTs: nowMs - 5000,
    ohs: [
      OHDescriptor(
        serverEndpoint: '10.1.2.3:59558',
        handleId: pattern(20, 0x40, 3),
        authPublicKey: pattern(32, 0x80, 5),
      ),
    ],
  );
  final recordInputs = {
    'channelSecret': hex(channelSecret),
    'entries': [
      {
        'participantId': hex(entry.participantId),
        'name': entry.name,
        'entryTs': entry.entryTs,
        'ohs': [for (final oh in entry.ohs) oh.toJsonMap()],
      },
    ],
    'plaintext': hex(ChannelRendezvous.encodeEntries([entry])),
  };
  await step('ChannelRendezvous.encryptRecordContent', recordInputs, () async {
    return {
      'content': hex(
        await ChannelRendezvous.encryptRecordContent(channelSecret, [entry]),
      ),
    };
  });

  await step(
    'ChannelRendezvous.buildSignedRecord',
    {...recordInputs, 'timestampMs': nowMs},
    () async {
      final record = await ChannelRendezvous.buildSignedRecord(channelSecret, [
        entry,
      ], nowMs);
      return {
        'timestampMs': record.timestampMs,
        'publicKey': hex(record.publicKey),
        'content': hex(record.content),
        'signature': hex(record.signature),
      };
    },
  );

  // ---- client: group key rotation -------------------------------------------
  const rotationGroupId =
      '4b1d9f3c2b1a0d4e5f60718293a4b5c6d7e8f9a0b1c2d3e4f5061728394a5b6c';
  final members = [
    GroupMemberInfo(
      memberIdHex: hex(aliceId),
      displayName: 'Alice',
      x25519PubHex: hex(await refX25519Public(aliceX25519Private)),
      role: GroupMemberInfo.roleAdmin,
    ),
    GroupMemberInfo(
      memberIdHex: hex(bobId),
      displayName: 'Bob',
      ohId: pattern(20, 0x3c, 7),
      ohEndpoint: 'golden:23',
      x25519PubHex: hex(bobX25519Public),
      role: GroupMemberInfo.roleMember,
    ),
  ];
  await step(
    'RedPandaLightClient.rotateGroupKey (offline admin, one other member)',
    {
      'groupId': rotationGroupId,
      'label': 'Golden group',
      'adminSignSeed': hex(aliceSeed),
      'adminX25519Private': hex(aliceX25519Private),
      'members': [
        for (final m in members)
          {
            'memberIdHex': m.memberIdHex,
            'displayName': m.displayName,
            'ohId': m.ohId == null ? null : hex(m.ohId!),
            'ohEndpoint': m.ohEndpoint,
            'x25519PubHex': m.x25519PubHex,
            'role': m.role,
          },
      ],
      'memberX25519Private': hex(bobX25519Private),
      'note':
          'draws: KeyPair.generate for the client identity (32, 32), the '
          'new group secret (32), then seal for the member: ephemeral key '
          '32, nonce 12',
    },
    () async {
      final keys = await KeyPair.generate();
      final client = RedPandaLightClient(
        selfNodeId: NodeId.fromPublicKey(keys),
        selfKeys: keys,
        seeds: const [],
        socketFactory: (h, p) async => throw const SocketException('offline'),
        lookup: (host) async => const <InternetAddress>[],
      );
      client.registerGroup(
        GroupRegistration(
          groupId: rotationGroupId,
          label: 'Golden group',
          isAdmin: true,
          myMemberIdHex: hex(aliceId),
          mySignSeed: aliceSeed,
          myX25519Priv: aliceX25519Private,
          keyEpoch: 0,
          members: members,
        ),
      );
      final updates = <GroupStateUpdate>[];
      final subscription = client.stateUpdates.listen((update) {
        if (update is GroupStateUpdate) updates.add(update);
      });
      try {
        await client.rotateGroupKey(rotationGroupId, members: members);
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
        'sealedRotationForMember': hex(update.pendingRotations[hex(bobId)]!),
      };
    },
  );
}
