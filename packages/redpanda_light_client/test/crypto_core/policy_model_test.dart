/// Random sequences of accept, restart, store faults and storeChanged.
library;

import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/policy/policy.dart';
import 'package:redpanda_light_client/src/crypto/proto/proto.dart';
import 'package:test/test.dart';

import 'support/policy_fixtures.dart';

void main() {
  test('the epochs never fall and only stored policies take effect', () async {
    final policies = await TestPolicies.create();
    final root = await policies.root();
    final other = await TestPolicies.create(seed: 9);
    const epochs = 12;
    final offered = <Uint8List>[
      for (var epoch = 2; epoch <= epochs; epoch++) ...[
        await policies.signed(epoch),
        await policies.signed(epoch, issuedAt: 1),
      ],
    ];
    // signed by the root in a form this build does not allow
    final unsupported = [
      for (final epoch in [3, 7, 11])
        await policies.wrap(policyBytes(epoch, sigSets: const [])),
    ];
    final hopeless = [
      await other.signed(20),
      TestPolicies.withBadSignature(offered.last, slhDsaId),
      Uint8List.fromList([1, 2, 3]),
    ];

    final decisions = <PolicyDecision>{};
    for (var seed = 0; seed < 60; seed++) {
      final random = Random(seed);
      T pick<T>(List<T> list) => list[random.nextInt(list.length)];
      final store = MemoryPolicyStore();
      // everything the store has ever held: nothing else may take effect
      final held = <String>{'${root.signedBaseline}'};
      var service = await PolicyService.create(policies.registry, root, store);
      var effective = service.current.epoch;
      var stored = 0;
      for (var step = 0; step < 40; step++) {
        final why = 'seed $seed, step $step';
        store
          ..failLoad = random.nextInt(6) == 0
          ..failSave = random.nextInt(4) == 0
          ..writeBeforeFailing = random.nextBool();
        switch (random.nextInt(10)) {
          case 0:
            service = await PolicyService.create(
              policies.registry,
              root,
              store,
            );
            effective = service.current.epoch;
          case 1:
            // another holder of the store writes late, never a lower epoch
            final late = random.nextInt(4) == 0
                ? pick(unsupported)
                : pick(offered);
            if (_epoch(late) > stored) store.content = late;
            held.add('${store.content}');
            await service.storeChanged();
          case 2:
            decisions.add((await service.accept(pick(hopeless))).decision);
          case 3:
            await Future.wait([
              service.accept(pick(offered)),
              service.storeChanged(),
              service.accept(pick(offered)),
            ]);
          default:
            decisions.add((await service.accept(pick(offered))).decision);
        }
        held.add('${store.content}');
        for (final save in store.written) {
          held.add('$save');
        }
        expect(
          service.current.epoch,
          greaterThanOrEqualTo(effective),
          reason: why,
        );
        effective = service.current.epoch;
        final content = store.content;
        final now = content == null ? 0 : _epoch(content);
        expect(now, greaterThanOrEqualTo(stored), reason: why);
        stored = now;
        expect(held, contains('${service.current.signedPolicy}'), reason: why);
      }
    }
    expect(
      decisions,
      containsAll(
        PolicyDecision.values.toSet()
          ..remove(PolicyDecision.tooLarge)
          ..remove(PolicyDecision.belowFloor)
          ..remove(PolicyDecision.wrongRoot)
          ..remove(PolicyDecision.signatureShape)
          ..remove(PolicyDecision.malformed),
      ),
    );
  });
}

/// The epoch of the stored bytes; the model stores policies of the root only.
int _epoch(Uint8List wire) =>
    WireCryptoPolicy.parse(WireSignedPolicy.parse(wire).policy).epoch;
