/// Random sequences of accept, restart, store faults and storeChanged over a
/// store that stops in the middle of its calls, then a healing.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:math';
import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/policy/policy.dart';
import 'package:redpanda_light_client/src/crypto/proto/proto.dart';
import 'package:test/test.dart';

import 'support/policy_fixtures.dart';

void main() {
  late TestPolicies policies;
  late TrustedRoot root;
  late List<Uint8List> offered;
  late List<Uint8List> unsupported;
  late List<Uint8List> hopeless;

  setUpAll(() async {
    policies = await TestPolicies.create();
    root = await policies.root();
    final other = await TestPolicies.create(seed: 9);
    offered = [
      for (var epoch = 2; epoch <= 12; epoch++) ...[
        await policies.signed(epoch),
        await policies.signed(epoch, issuedAt: 1),
      ],
    ];
    // signed by the root in a form this build does not allow
    unsupported = [
      for (final epoch in [3, 7, 11])
        await policies.wrap(policyBytes(epoch, sigSets: const [])),
    ];
    hopeless = [
      await other.signed(20),
      TestPolicies.withBadSignature(offered.last, slhDsaId),
      Uint8List.fromList([1, 2, 3]),
    ];
  });

  // With foreign writes the store also gets older policies, late writes and
  // unusable ones; without them its epoch never falls.
  for (final foreign in [false, true]) {
    test('the effective policy only moves forward and the store heals'
        '${foreign ? ', with foreign writes' : ''}', () async {
      final decisions = <PolicyDecision>{};
      for (var seed = 0; seed < 60; seed++) {
        final random = Random(seed);
        T pick<T>(List<T> list) => list[random.nextInt(list.length)];
        final store = _ModelStore(random);
        // everything that was ever written: nothing else may take effect
        final held = HashSet<Uint8List>(
          equals: sameBytes,
          hashCode: Object.hashAll,
        )..add(root.signedBaseline);
        late PolicyService service;
        late AppliedPolicy seen;
        var running = <Future<void>>[];

        /// What may follow [seen]: a higher epoch, or another policy of the
        /// baseline's epoch in place of the baseline.
        void follows(AppliedPolicy next, String why) {
          if (identical(next, seen)) return;
          final replacesBaseline =
              next.epoch == seen.epoch &&
              sameBytes(seen.signedPolicy, root.signedBaseline) &&
              !sameBytes(next.content.bytes, seen.content.bytes);
          expect(
            next.epoch > seen.epoch || replacesBaseline,
            isTrue,
            reason: '$why: ${seen.epoch} to ${next.epoch}',
          );
          seen = next;
        }

        Future<void> start(String why) async {
          store.pauses = false;
          service = await PolicyService.create(policies.registry, root, store);
          store.pauses = true;
          seen = service.current;
          final own = service;
          own.changes.listen((policy) {
            if (identical(own, service)) follows(policy, why);
          });
        }

        void accept(Uint8List wire) => running.add(
          service.accept(wire).then((result) {
            decisions.add(result.decision);
          }),
        );

        await start('seed $seed');
        for (var step = 0; step < 60; step++) {
          final why = 'seed $seed, step $step';
          switch (random.nextInt(12)) {
            case 0:
              // the process is gone: what it had open never completes, but a
              // write of it may still land
              store.waiting.clear();
              running = [];
              await start(why);
            case 1 when foreign:
              final late = random.nextBool() && store.lost.isNotEmpty
                  ? pick(store.lost)
                  : pick([...offered, ...unsupported, ...hopeless]);
              store.content = late;
              held.add(late);
              // not every change is announced
              if (random.nextBool()) running.add(service.storeChanged());
            case 2:
              running.add(service.storeChanged());
            case 3:
              accept(pick(hopeless));
            case 4 || 5 || 6:
              accept(pick(offered));
            default:
              if (store.waiting.isNotEmpty) {
                store.waiting
                    .removeAt(random.nextInt(store.waiting.length))
                    .complete();
              }
          }
          // the service waits for no timer, so two turns are as good as more
          await pumpEventQueue(times: 2);
          held.addAll(store.written);
          store.written.clear();
          // not expect(held, contains(..)), which compares one by one
          expect(
            held.contains(service.current.signedPolicy),
            isTrue,
            reason: why,
          );
          follows(service.current, why);
          if (!foreign) {
            expect(store.lowered, isFalse, reason: why);
          }
        }

        final why = 'seed $seed, healing';
        store
          ..faults = false
          ..pauses = false;
        while (store.waiting.isNotEmpty) {
          store.waiting.removeAt(0).complete();
          await pumpEventQueue();
        }
        await Future.wait(running);
        await service.storeChanged();
        _expectStored(store, service, root, why);
        accept(offered.last);
        await running.last;
        expect(service.current.epoch, 12, reason: why);
        expect(_epoch(store.content!), 12, reason: why);
        _expectStored(store, service, root, why);
        follows(service.current, why);
      }
      expect(
        decisions,
        containsAll(
          PolicyDecision.values.toSet()
            ..remove(PolicyDecision.tooLarge)
            ..remove(PolicyDecision.belowFloor)
            ..remove(PolicyDecision.wrongRoot)
            ..remove(PolicyDecision.signatureShape)
            ..remove(PolicyDecision.malformed)
            // only an unusable stored policy supersedes
            ..removeAll([if (!foreign) PolicyDecision.superseded]),
        ),
      );
    });
  }
}

/// A stored policy in effect is in the store, unless an unusable one of a
/// higher epoch is.
void _expectStored(
  _ModelStore store,
  PolicyService service,
  TrustedRoot root,
  String why,
) {
  if (sameBytes(service.current.signedPolicy, root.signedBaseline)) return;
  if (service.storedPolicy == StoredPolicy.unsupported &&
      _epoch(store.content!) > service.current.epoch) {
    return;
  }
  expect(store.content, isNotNull, reason: why);
  expect(
    WireSignedPolicy.parse(store.content!).policy,
    service.current.content.bytes,
    reason: why,
  );
}

/// The epoch of the stored bytes, 0 for none or unreadable ones.
int _epoch(Uint8List? wire) {
  if (wire == null || wire.length < 16) return 0;
  return WireCryptoPolicy.parse(WireSignedPolicy.parse(wire).policy).epoch;
}

/// A store whose calls fail and stop at random.
final class _ModelStore implements PolicyStore {
  _ModelStore(this._random);

  final Random _random;
  Uint8List? content;
  bool faults = true;
  bool pauses = true;

  /// The calls that have stopped.
  final List<Completer<void>> waiting = [];

  /// What has been written since the test last took note.
  final List<Uint8List> written = [];

  /// Writes that were given up on.
  final List<Uint8List> lost = [];

  /// Whether a save replaced a higher epoch.
  bool lowered = false;

  Future<void> _pause() async {
    if (!pauses || _random.nextInt(3) != 0) return;
    final resume = Completer<void>();
    waiting.add(resume);
    await resume.future;
  }

  bool _fails(int oneIn) => faults && _random.nextInt(oneIn) == 0;

  @override
  Future<Uint8List?> load() async {
    await _pause();
    if (_fails(6)) throw PolicyStoreException('load');
    final read = content;
    await _pause();
    return read;
  }

  @override
  Future<void> save(Uint8List signedPolicy) async {
    lost.add(signedPolicy);
    await _pause();
    final fails = _fails(4);
    if (!fails || _random.nextBool()) {
      if (_epoch(signedPolicy) < _epoch(content)) lowered = true;
      content = signedPolicy;
      written.add(signedPolicy);
      lost.remove(signedPolicy);
    }
    await _pause();
    if (fails) {
      throw _random.nextBool()
          ? PolicyStoreException('save')
          : TimeoutException('save');
    }
  }
}
