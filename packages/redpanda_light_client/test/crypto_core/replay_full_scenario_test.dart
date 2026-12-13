// The complete seeded replay of `test/golden/fixtures/replay_vectors.json`
// (T189 / MS-CA phase 1).
//
// What it covers: the 26 recorded steps of the scenario, and nothing else.
// Every random draw those steps make goes through the `RandomSource` port,
// so the scenario runs as it was recorded: `runReplayScenario` (the function
// the generator ran on the patched `main`) from the first step to the last
// on ONE stream of `Random(18901)`, no draw consumed by the test itself.
// Every step must report the recorded inputs and outputs, and between two
// steps the source must have handed out exactly the recorded draws.
//
// What it does not cover: `redpanda_light_client.dart` still draws from
// `Random.secure()` directly in places no step of the scenario reaches —
// the nonces of mailbox requests, some message ids (among them pending
// mailbox updates and acks) and the id of a newly registered mailbox. Those
// draws are outside the port and outside this scenario; a seeded
// `CryptoRoot` does not make them reproducible, and this test cannot see
// them.
//
// The step-wise tests (`replay_link_onion_test.dart`, `replay_e2e_test.dart`,
// `replay_direct_identities_test.dart`) tell which step broke when the
// stream runs out of step; this one shows that nothing draws in between.
import 'dart:convert';
import 'dart:io';

import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:test/test.dart';

import '../golden/tool/generate_replay_vectors.dart'
    show runReplayScenario, ReplayStepSink;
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
            File('test/golden/fixtures/replay_vectors.json').readAsStringSync(),
          )
          as Map<String, dynamic>;
  final seed = document['seed'] as int;
  final steps = (document['steps'] as List).cast<Map<String, dynamic>>();

  tearDown(resetCryptoForTesting);

  test('the whole scenario on one seeded stream: every step reports the '
      'recorded outputs and draws', () async {
    // The recorded scenario itself, as literals: a shortened or emptied
    // JSON must not make this test pass.
    expect(seed, 18901);
    expect(steps, hasLength(26));
    for (final step in steps) {
      expect(step['outputs'], isNotEmpty, reason: 'outputs of ${step['name']}');
    }
    expect(document['randomDrawTrace'], hasLength(77));
    expect(document['randomDrawTrace'], [
      for (final step in steps) ...step['randomDraws'] as List,
    ]);
    expect(document['totalRandomBytes'], 9385);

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
    await runReplayScenario(sink);

    expect(random.draws, isEmpty, reason: 'no draw after the last step');
    expect(reported, hasLength(26));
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
    expect(trace, hasLength(77));
    expect(trace.fold<int>(0, (a, b) => a + b), document['totalRandomBytes']);
    expect(trace.fold<int>(0, (a, b) => a + b), 9385);
  });
}
