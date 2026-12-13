// The seeded replay of `test/golden/fixtures/replay_vectors_2.json`, the
// second replay scenario: out-of-order delivery (T189 / MS-CA phase 1).
//
// What it covers: the 25 recorded steps of scenario 2 — the 1:1 ratchet with
// skipped keys on the bootstrap chain, three DH ratchet steps with keys
// skipped on the old and on the new chain and served late, and a group
// session with a counter gap, a rotation that archives an open skipped key,
// and late messages to the archived epoch. Every random draw those steps
// make goes through the `RandomSource` port, so the scenario runs as it was
// recorded: `runReplayScenario2` (the function the generator ran on the
// patched `main`) from the first step to the last on ONE stream of
// `Random(29017)`, no draw consumed by the test itself. Every step must
// report the recorded inputs and outputs — including the persisted ratchet
// and group states with their `skipped` entries, as the scenario reports
// them (wall-clock `ts` fields already zeroed by `withoutWallClock`) — and
// between two steps the source must have handed out exactly the recorded
// draws.
//
// A red run never leads to regenerating the vectors (see
// `test/golden/README.md`): the vectors are the bytes `main` produced.
import 'dart:convert';
import 'dart:io';

import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:test/test.dart';

import '../golden/tool/generate_replay_vectors.dart' show ReplayStepSink;
import '../golden/tool/generate_replay_vectors_2.dart' show runReplayScenario2;
import 'support/hex.dart';
import 'support/test_random_sources.dart';

/// One step as the scenario reported it.
class _Reported {
  _Reported(this.name, this.inputs, this.outputs, this.draws);

  final String name;
  final Map<String, dynamic> inputs;
  final Map<String, dynamic> outputs;
  final List<int> draws;
}

/// [value] as it comes back from the JSON file (maps and lists of plain
/// JSON types), so that it compares equal to a recorded value.
dynamic _asJson(Object? value) => jsonDecode(jsonEncode(value));

void main() {
  final document =
      jsonDecode(
            File(
              'test/golden/fixtures/replay_vectors_2.json',
            ).readAsStringSync(),
          )
          as Map<String, dynamic>;
  final seed = document['seed'] as int;
  final steps = (document['steps'] as List).cast<Map<String, dynamic>>();

  tearDown(resetCryptoForTesting);

  test('scenario 2 (out-of-order delivery) on one seeded stream: every step '
      'reports the recorded inputs, outputs and draws', () async {
    // The recorded scenario itself, as literals: a shortened or emptied
    // JSON must not make this test pass.
    expect(seed, 29017);
    expect(steps, hasLength(25));
    for (final step in steps) {
      expect(step['outputs'], isNotEmpty, reason: 'outputs of ${step['name']}');
    }
    expect(document['randomDrawTrace'], hasLength(29));
    expect(document['randomDrawTrace'], [
      for (final step in steps) ...step['randomDraws'] as List,
    ]);
    expect(document['totalRandomBytes'], 428);

    final random = RecordingRandomSource(SeededRandomSource(seed));
    overrideCryptoForTesting(CryptoRoot.standard(random: random));
    expect(
      hex(SeededRandomSource(seed).bytes(64)),
      document['randomStreamFirst64Bytes'],
    );

    final reported = <_Reported>[];
    void onStep(
      String name,
      Map<String, dynamic> inputs,
      Map<String, dynamic> outputs,
    ) {
      reported.add(
        _Reported(name, inputs, outputs, [
          for (final draw in random.draws) draw.length,
        ]),
      );
      random.draws.clear();
    }

    final ReplayStepSink sink = onStep;
    await runReplayScenario2(sink);

    expect(random.draws, isEmpty, reason: 'no draw after the last step');
    expect(reported, hasLength(25));
    expect(
      [for (final step in reported) step.name],
      [for (final step in steps) step['name']],
      reason: 'the steps of the scenario, in order',
    );
    for (var i = 0; i < steps.length; i++) {
      final recorded = steps[i];
      final actual = reported[i];
      expect(
        _asJson(actual.inputs),
        recorded['inputs'],
        reason: 'inputs of step $i "${actual.name}"',
      );
      expect(
        _asJson(actual.outputs),
        recorded['outputs'],
        reason: 'outputs of step $i "${actual.name}"',
      );
      expect(
        actual.draws,
        recorded['randomDraws'],
        reason:
            'order and sizes of the random draws of step $i '
            '"${actual.name}"',
      );
    }
    final trace = [for (final step in reported) ...step.draws];
    expect(trace, document['randomDrawTrace']);
    expect(trace, hasLength(29));
    final total = trace.fold<int>(0, (a, b) => a + b);
    expect(total, document['totalRandomBytes']);
    expect(total, 428);
  });
}
