// Golden test of the second replay vector file — T189 / MS-CA phase 1. See
// test/golden/README.md. `fixtures/replay_vectors_2.json` holds the outputs
// of the out-of-order scenario (`tool/generate_replay_vectors_2.dart`) run
// with `Random(seed)` in place of `Random.secure()`. The byte-equality
// replay of that scenario lives outside this directory (it needs the
// `RandomSource` port). This test needs no code under test at all. It pins
// what the replay relies on — the draws are cut, in the recorded order and
// sizes, from one `dart:math` `Random(seed)` stream and sit where the
// formats put them — and it has the reference re-derive the recorded
// states: the skipped keys of every DH ratchet step and of the group
// session, before and after the rotation.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:test/test.dart';

import 'support/golden_file.dart';
import 'support/reference_crypto.dart';
import 'support/reference_group.dart';
import 'support/reference_ratchet.dart';

void main() {
  final document =
      jsonDecode(goldenFixture('replay_vectors_2.json').readAsStringSync())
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

  Map<String, dynamic> stepNamed(String prefix) =>
      steps.singleWhere((s) => (s['name'] as String).startsWith(prefix));

  /// Draw [index] of the step whose name starts with [prefix].
  Uint8List draw(String prefix, int index) =>
      draws[stepNamed(prefix)['name'] as String]![index];

  /// Output [key] of the step whose name starts with [prefix].
  dynamic output(String prefix, String key) =>
      (stepNamed(prefix)['outputs'] as Map<String, dynamic>)[key];

  dynamic input(String prefix, String key) =>
      (stepNamed(prefix)['inputs'] as Map<String, dynamic>)[key];

  /// A recorded state as a map, without its (zeroed) wall-clock fields.
  Map<String, dynamic> ratchetState(String json) => ratchetStateWithoutTs(json);

  const channelId =
      '5d0c1f0e9a7b6c5d4e3f2a1b0c9d8e7f6a5b4c3d2e1f0a9b8c7d6e5f4a3b2c1d';

  test('fixed: the trace is complete and Random(seed) is the pinned '
      'stream', () {
    expect(seed, 29017);
    expect([
      for (final step in steps) ...(step['randomDraws'] as List).cast<int>(),
    ], trace);
    expect(trace.fold<int>(0, (a, b) => a + b), document['totalRandomBytes']);
    expect(trace, hasLength(29));
    expect(document['totalRandomBytes'], 428);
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
      '9bfc863a7ac7b7a19a5c2cc6a7123cb1eeac03737bbea427561ca3fcfeb477e3'
      'c3357338b5cb1b9c548f8d39c146b8f89999c9f4876ec849a2bb0a9c61d41a10',
    );
  });

  test('fixed: the draw sizes per step', () {
    expect({
      for (final step in steps) step['name'] as String: step['randomDraws'],
    }, _expectedDraws);
  });

  test('fixed: every recorded state has its wall-clock fields zeroed', () {
    final text = goldenFixture('replay_vectors_2.json').readAsStringSync();
    // Inside the JSON document a state is a string, so its quotes are
    // escaped.
    final stamps = RegExp(r'\\"ts\\":(\d+)').allMatches(text).toList();
    expect(stamps, isNotEmpty);
    expect({for (final m in stamps) m.group(1)}, {'0'});
  });

  test('reference: 1:1 — the draws sit where the format puts them, the '
      'plaintexts are the inputs', () async {
    final bobState =
        jsonDecode(output('RatchetSession.create', 'bobState') as String)
            as Map<String, dynamic>;
    expect(bobState['ownPriv'], hex(draw('RatchetSession.create', 0)));

    // Every envelope's nonce is that send step's draw, in order.
    final sends = [
      for (final step in steps)
        if ((step['name'] as String).startsWith('ratchet:') &&
            (step['name'] as String).contains('.encrypt'))
          step['name'] as String,
    ];
    expect(sends, hasLength(5));
    for (final name in sends) {
      final envelopes = (output(name, 'envelopes') as List).cast<String>();
      for (var i = 0; i < envelopes.length; i++) {
        expect(
          hex(RefEnvelopeV4(unhex(envelopes[i])).nonce),
          hex(draw(name, i)),
          reason: '$name, envelope $i',
        );
      }
    }

    // Every receive step returns the encoded messages that were sent, in
    // delivery order. (a = alice's 7 messages, b = bob's 4, by send order.)
    final sentA = [
      for (final name in sends.where((n) => n.contains('alice.encrypt')))
        ...(input(name, 'messagesEncoded') as List).cast<String>(),
    ];
    final sentB = [
      for (final name in sends.where((n) => n.contains('bob.encrypt')))
        ...(input(name, 'messagesEncoded') as List).cast<String>(),
    ];
    expect(sentA, hasLength(7));
    expect(sentB, hasLength(4));
    final deliveries = <String, List<String>>{
      'ratchet: bob.decrypt a0': [sentA[0]],
      'ratchet: bob.decrypt a2': [sentA[2]],
      'ratchet: bob.decrypt a1': [sentA[1]],
      'ratchet: alice.decrypt b1': [sentB[1]],
      'ratchet: alice.decrypt b0': [sentB[0]],
      'ratchet: bob.decrypt a6': [sentA[6]],
      'ratchet: bob.decrypt a4, a5, a3': [sentA[4], sentA[5], sentA[3]],
      'ratchet: alice.decrypt b3': [sentB[3]],
      'ratchet: alice.decrypt b2': [sentB[2]],
    };
    deliveries.forEach((name, expected) {
      expect(output(name, 'decryptedEncoded'), expected, reason: name);
    });
    expect(
      steps.where((s) => (s['name'] as String).contains('.decrypt ')).length,
      deliveries.length + 6,
      reason: 'every receive step is covered (6 are group steps)',
    );
  });

  test('reference: 1:1 — the recorded states of the three DH ratchet steps '
      'hold exactly the skipped keys the reference derives', () async {
    final boot = await RefRatchetBootstrap.of(
      unhex(input('RatchetSession.create', 'channelKey') as String),
    );

    // Without a DH step: a2 before a1 on the bootstrap chain.
    final bobAfterA2 = ratchetState(
      (output('ratchet: bob.decrypt a2', 'receiverStatesAfter') as List).single
          as String,
    );
    expect(bobAfterA2['skipped'], [
      refSkippedKey(boot.bootPublic, 1, refRatchetChainAt(boot.bootChain, 1)),
    ]);
    expect(bobAfterA2['ckr'], hex(refRatchetChainAt(boot.bootChain, 3)));
    expect(
      ratchetState(
        (output('ratchet: bob.decrypt a1', 'receiverStatesAfter') as List)
                .single
            as String,
      ),
      {...bobAfterA2, 'skipped': <dynamic>[]},
    );

    /// The DH step of [receiveStep] on envelope [index] of [sendStep], from
    /// the receiver's state after [stateBeforeStep] (its last own send).
    Future<Map<String, dynamic>> expectDhStep({
      required String receiveStep,
      required String sendStep,
      required int index,
      required String stateBeforeStep,
    }) async {
      final before =
          jsonDecode(output(stateBeforeStep, 'senderStateAfter') as String)
              as Map<String, dynamic>;
      final envelope = RefEnvelopeV4(
        unhex((output(sendStep, 'envelopes') as List)[index] as String),
      );
      final recorded = ratchetState(
        (output(receiveStep, 'receiverStatesAfter') as List).first as String,
      );
      expect(
        recorded,
        await refStateAfterDhStep(
          before: before,
          envelope: envelope,
          freshPrivate: draw(receiveStep, 0),
        ),
        reason: receiveStep,
      );
      // Each of these steps stores at least one skipped key.
      expect(recorded['skipped'] as List, isNotEmpty, reason: receiveStep);
      return recorded;
    }

    // Alice (creator, no receiving chain yet) gets b1 first: b0 is skipped
    // on the NEW chain, under bob's key.
    final aliceAfterB1 = await expectDhStep(
      receiveStep: 'ratchet: alice.decrypt b1',
      sendStep: 'ratchet: bob.encrypt b0, b1, b2',
      index: 1,
      stateBeforeStep: 'ratchet: alice.encrypt a3, a4',
    );
    expect((aliceAfterB1['skipped'] as List).map((e) => (e as Map)['n']), [0]);

    // Bob gets a6 first: a3, a4 on the OLD (bootstrap) chain, a5 on the new.
    final bobAfterA6 = await expectDhStep(
      receiveStep: 'ratchet: bob.decrypt a6',
      sendStep: 'ratchet: alice.encrypt a5, a6',
      index: 1,
      stateBeforeStep: 'ratchet: bob.encrypt b0, b1, b2',
    );
    final a6 = RefEnvelopeV4(
      unhex(
        (output('ratchet: alice.encrypt a5, a6', 'envelopes') as List)[1]
            as String,
      ),
    );
    expect(a6.previousChainLength, 5);
    expect(a6.chainCounter, 1);
    expect(
      [
        for (final e in bobAfterA6['skipped'] as List)
          '${(e as Map)['pub']}:${e['n']}',
      ],
      [
        '${hex(boot.bootPublic)}:3',
        '${hex(boot.bootPublic)}:4',
        '${hex(a6.ratchetPublicKey)}:0',
      ],
    );
    // The late messages empty the store entry by entry and move nothing
    // else.
    final late =
        (output('ratchet: bob.decrypt a4, a5, a3', 'receiverStatesAfter')
                as List)
            .cast<String>()
            .map(ratchetState)
            .toList();
    final kept = bobAfterA6['skipped'] as List;
    expect(late[0], {
      ...bobAfterA6,
      'skipped': [kept[0], kept[2]],
    });
    expect(late[1], {
      ...bobAfterA6,
      'skipped': [kept[0]],
    });
    expect(late[2], {...bobAfterA6, 'skipped': <dynamic>[]});

    // Alice gets b3 (PN = 3) while b2 is missing: skipped on the OLD chain,
    // under bob's first key.
    final aliceAfterB3 = await expectDhStep(
      receiveStep: 'ratchet: alice.decrypt b3',
      sendStep: 'ratchet: bob.encrypt b3',
      index: 0,
      stateBeforeStep: 'ratchet: alice.encrypt a5, a6',
    );
    final b0 = RefEnvelopeV4(
      unhex(
        (output('ratchet: bob.encrypt b0, b1, b2', 'envelopes') as List)[0]
            as String,
      ),
    );
    expect(
      [
        for (final e in aliceAfterB3['skipped'] as List)
          '${(e as Map)['pub']}:${e['n']}',
      ],
      ['${hex(b0.ratchetPublicKey)}:2'],
    );
    // The reference opens b2 with the stored key.
    final b2 = RefEnvelopeV4(
      unhex(
        (output('ratchet: bob.encrypt b0, b1, b2', 'envelopes') as List)[2]
            as String,
      ),
    );
    expect(
      hex(
        await b2.open(
          unhex(
            ((aliceAfterB3['skipped'] as List).single as Map)['mk'] as String,
          ),
          channelId,
        ),
      ),
      (output('ratchet: alice.decrypt b2', 'decryptedEncoded') as List).single,
    );
    expect(
      ratchetState(
        (output('ratchet: alice.decrypt b2', 'receiverStatesAfter') as List)
                .single
            as String,
      ),
      {...aliceAfterB3, 'skipped': <dynamic>[]},
    );
  });

  test('reference: groups — nonces, plaintexts and the recorded states '
      'before and after the rotation', () async {
    const groupId =
        '9f3c2b1a0d4e5f60718293a4b5c6d7e8f9a0b1c2d3e4f5061728394a5b6c7d8e';
    expect(input('group: installEpoch 1', 'groupId'), groupId);
    final secret1 = unhex(
      input('group: installEpoch 1', 'groupSecret') as String,
    );
    final secret2 = unhex(
      input('group: installEpoch 2', 'groupSecret') as String,
    );
    final aliceSeed = unhex(
      input('group: alice.encrypt e0..e4', 'senderSignSeed') as String,
    );
    final members = (input('group: installEpoch 1', 'members') as List)
        .cast<String>();
    final alice = unhex(members[0]);
    final bob = unhex(members[1]);
    final carol = unhex(members[2]);
    expect(hex(alice), hex(await refEd25519Public(aliceSeed)));
    expect(input('group: installEpoch 2', 'members'), [members[0], members[1]]);

    // Per envelope: inner nonce drawn before the outer one; the reference
    // opens it to the input plaintext.
    for (final (name, secret) in [
      ('group: alice.encrypt e0..e4', secret1),
      ('group: alice.encrypt f0, f1', secret2),
    ]) {
      final envelopes = (output(name, 'envelopes') as Map)
          .cast<String, String>();
      final plaintexts = (input(name, 'plaintexts') as Map)
          .cast<String, String>();
      var i = 0;
      for (final entry in envelopes.entries) {
        final envelope = unhex(entry.value);
        final opened = await refOpenGroupEnvelope(
          envelope,
          groupId: groupId,
          secret: secret,
          memberSeed: aliceSeed,
        );
        expect(opened.counter, i, reason: entry.key);
        expect(hex(opened.plaintext), plaintexts[entry.key]);
        expect(hex(opened.innerNonce), hex(draw(name, 2 * i)));
        expect(hex(envelope.sublist(5, 17)), hex(draw(name, 2 * i + 1)));
        i++;
      }
    }

    /// Bob's state as the reference expects it.
    Map<String, dynamic> expected({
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

    List<Map<String, dynamic>> states(String prefix) => [
      for (final s in output(prefix, 'receiverStatesAfter') as List)
        groupStateWithoutTs(s as String),
    ];

    expect(states('group: bob.decrypt e0, e3'), [
      expected(epoch: 1, next: 1),
      expected(epoch: 1, next: 4, skipped: [1, 2]),
    ]);
    expect(states('group: bob.decrypt e2'), [
      expected(epoch: 1, next: 4, skipped: [1]),
    ]);
    expect(
      groupStateWithoutTs(
        output('group: installEpoch 2', 'bobState') as String,
      ),
      expected(epoch: 2, next: 0, archived: (next: 4, skipped: [1])),
    );
    expect(states('group: bob.decrypt f1'), [
      expected(
        epoch: 2,
        next: 2,
        skipped: [0],
        archived: (next: 4, skipped: [1]),
      ),
    ]);
    expect(states('group: bob.decrypt e1'), [
      expected(
        epoch: 2,
        next: 2,
        skipped: [0],
        archived: (next: 4, skipped: []),
      ),
    ]);
    expect(states('group: bob.decrypt e4'), [
      expected(
        epoch: 2,
        next: 2,
        skipped: [0],
        archived: (next: 5, skipped: []),
      ),
    ]);
    expect(states('group: bob.decrypt f0'), [
      expected(epoch: 2, next: 2, archived: (next: 5, skipped: [])),
    ]);

    // What bob decrypted is what alice sent, with sender and epoch.
    for (final (step, names) in [
      ('group: bob.decrypt e0, e3', ['e0', 'e3']),
      ('group: bob.decrypt e2', ['e2']),
      ('group: bob.decrypt f1', ['f1']),
      ('group: bob.decrypt e1', ['e1']),
      ('group: bob.decrypt e4', ['e4']),
      ('group: bob.decrypt f0', ['f0']),
    ]) {
      expect(output(step, 'decrypted'), [
        for (final name in names)
          {
            'plaintext': hex(utf8.encode('group message $name — ä€')),
            'senderMemberIdHex': hex(alice),
            'epoch': name.startsWith('e') ? 1 : 2,
          },
      ], reason: step);
    }
  });
}

/// The sizes of the random draws per scenario step, in order — what the
/// crypto refactoring must not change. A receive step draws nothing unless
/// it performs a DH ratchet step (32: the fresh ratchet private key).
const Map<String, List<int>> _expectedDraws = {
  'RatchetSession.create creator, then joiner': [32],
  'ratchet: alice.encrypt a0, a1, a2 (bootstrap chain)': [12, 12, 12],
  'ratchet: bob.decrypt a0': [],
  'ratchet: bob.decrypt a2 (the key of a1 goes to the skipped-key store)': [],
  'ratchet: bob.decrypt a1 (served from the skipped-key store)': [],
  'ratchet: alice.encrypt a3, a4 (bootstrap chain, delivered late)': [12, 12],
  'ratchet: bob.encrypt b0, b1, b2': [12, 12, 12],
  'ratchet: alice.decrypt b1 (DH ratchet step: fresh key 32; the key of b0 '
      'is skipped on the new chain)': [
    32,
  ],
  'ratchet: alice.decrypt b0 (served from the skipped-key store)': [],
  'ratchet: alice.encrypt a5, a6 (fresh key, PN = 5)': [12, 12],
  'ratchet: bob.decrypt a6 (DH ratchet step: the keys of a3, a4 are skipped '
      'on the old chain, the key of a5 on the new one; fresh key 32)': [
    32,
  ],
  'ratchet: bob.decrypt a4, a5, a3 (served from the skipped-key store, old '
          'and new chain)':
      [],
  'ratchet: bob.encrypt b3 (fresh key, PN = 3)': [12],
  'ratchet: alice.decrypt b3 (DH ratchet step: the key of b2 is skipped on '
      'the old chain; fresh key 32)': [
    32,
  ],
  'ratchet: alice.decrypt b2 (served from the skipped-key store)': [],
  'group: installEpoch 1 at alice and bob': [],
  'group: alice.encrypt e0..e4 (epoch 1)': [
    12, 12, 12, 12, 12, 12, 12, 12, 12, 12, //
  ],
  'group: bob.decrypt e0, e3 (the keys of e1, e2 go to the skipped-key '
          'store)':
      [],
  'group: bob.decrypt e2 (served from the skipped-key store)': [],
  'group: installEpoch 2 at alice and bob (epoch 1 is archived with the '
          'open key of e1)':
      [],
  'group: alice.encrypt f0, f1 (epoch 2)': [12, 12, 12, 12],
  'group: bob.decrypt f1 (the key of f0 goes to the skipped-key store)': [],
  'group: bob.decrypt e1 (late, archived epoch, served from the archived '
          'skipped-key store)':
      [],
  'group: bob.decrypt e4 (late, archived epoch, advances the archived '
          'chain)':
      [],
  'group: bob.decrypt f0 (served from the skipped-key store)': [],
};
