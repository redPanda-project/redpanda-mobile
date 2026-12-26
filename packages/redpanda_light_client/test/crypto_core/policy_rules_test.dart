/// The receiver rules of MS-CA spec §6.2 and what the shared vectors leave
/// open.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/policy/equivocation.dart';
import 'package:redpanda_light_client/src/crypto/policy/policy.dart';
import 'package:redpanda_light_client/src/crypto/proto/proto.dart';
import 'package:test/test.dart';

import 'support/policy_fixtures.dart';

const _linkA = SuiteId(0x0111);
const _linkB = SuiteId(0x0112);

void main() {
  late TestPolicies policies;
  late MemoryPolicyStore store;

  setUp(() async {
    policies = await TestPolicies.create();
    store = MemoryPolicyStore();
  });

  Future<PolicyService> start({
    int baseline = 1,
    int floor = 1,
    int profile = testnetProfile,
  }) async => PolicyService.create(
    policies.registry,
    await policies.root(baseline: baseline, floor: floor, profile: profile),
    store,
  );

  Future<PolicyDecision> accept(PolicyService service, List<int> wire) async =>
      (await service.accept(wire)).decision;

  List<AlgId> verified() => policies.provider.verified;

  group('rule 1, cheap checks first', () {
    test('below the floor, same and lower verify nothing', () async {
      final service = await start(baseline: 5, floor: 3);
      final below = await policies.signed(2);
      final same = await policies.signed(5);
      final lower = await policies.signed(4);
      verified().clear();
      expect(await accept(service, below), PolicyDecision.belowFloor);
      expect(await accept(service, same), PolicyDecision.same);
      expect(await accept(service, lower), PolicyDecision.lowerEpoch);
      expect(verified(), isEmpty);
      expect(store.saves, isEmpty);
    });

    test('a refusal by the header does not wait for the store', () async {
      final service = await start(floor: 1, baseline: 2);
      store.hold = Completer();
      final running = service.accept(await policies.signed(3));
      await store.held.future;
      expect(
        await accept(service, await policies.signed(9, profile: mainProfile)),
        PolicyDecision.wrongRoot,
      );
      store.hold!.complete();
      expect((await running).decision, PolicyDecision.applied);
    });

    test('another policy of the effective epoch is reported, checked in full '
        'once, and the effective one stays', () async {
      final service = await start(baseline: 5);
      final held = service.current.signedPolicy;
      final other = await policies.signed(5, issuedAt: 1);
      verified().clear();
      expect(
        await accept(service, TestPolicies.withBadSignature(other, ed25519Id)),
        PolicyDecision.badSignature,
      );
      expect(verified(), [ed25519Id]);
      expect(service.equivocation, isNull);

      verified().clear();
      expect(await accept(service, other), PolicyDecision.equivocation);
      expect(verified(), [ed25519Id, ed25519Id, slhDsaId]);
      expect(service.equivocation, const Equivocation(5, proven: true));

      verified().clear();
      expect(await accept(service, other), PolicyDecision.equivocation);
      expect(verified(), [ed25519Id]);
      expect(service.current.signedPolicy, held);
      expect(store.saves, isEmpty);
    });

    test('the full checks of an epoch are limited, per epoch', () async {
      final service = await start(baseline: 5);
      final half = TestPolicies.withBadSignature(
        await policies.signed(5, issuedAt: 1),
        slhDsaId,
      );
      verified().clear();
      for (var i = 0; i < EquivocationWatch.maxFullChecksPerEpoch; i++) {
        expect(await accept(service, half), PolicyDecision.badSignature);
      }
      expect(
        verified().where((id) => id == slhDsaId),
        hasLength(EquivocationWatch.maxFullChecksPerEpoch),
      );
      expect(service.equivocation, const Equivocation(5, proven: false));

      verified().clear();
      expect(await accept(service, half), PolicyDecision.equivocation);
      expect(verified(), [ed25519Id]);
      expect(service.equivocation, const Equivocation(5, proven: false));

      // the next epoch has a budget of its own
      await accept(service, await policies.signed(6));
      verified().clear();
      await accept(
        service,
        TestPolicies.withBadSignature(
          await policies.signed(6, issuedAt: 1),
          slhDsaId,
        ),
      );
      expect(verified(), [ed25519Id, ed25519Id, slhDsaId]);
    });

    test('a later suspicion keeps the proof of an earlier epoch', () async {
      final service = await start(baseline: 5);
      await accept(service, await policies.signed(5, issuedAt: 1));
      await accept(service, await policies.signed(6));
      await accept(
        service,
        TestPolicies.withBadSignature(
          await policies.signed(6, issuedAt: 1),
          slhDsaId,
        ),
      );
      expect(service.equivocation, const Equivocation(6, proven: false));
      expect(service.provenEquivocation, const Equivocation(5, proven: true));
    });
  });

  group('rule 2, all root signatures, the cheap one first', () {
    test('one bad signature is enough', () async {
      final service = await start();
      final two = await policies.signed(2);
      verified().clear();
      expect(
        await accept(service, TestPolicies.withBadSignature(two, ed25519Id)),
        PolicyDecision.badSignature,
      );
      expect(verified(), [ed25519Id]);
      expect(
        await accept(service, TestPolicies.withBadSignature(two, slhDsaId)),
        PolicyDecision.badSignature,
      );
      expect(service.current.epoch, 1);
      expect(store.saves, isEmpty);
    });

    test('the signatures of another root do not count', () async {
      final service = await start();
      final other = await TestPolicies.create(seed: 9);
      expect(
        await accept(service, await other.signed(2)),
        PolicyDecision.badSignature,
      );
    });
  });

  group('rule 3, stored before applied', () {
    test('nothing takes effect before the save is confirmed', () async {
      final service = await start();
      final applied = <int>[];
      service.changes.listen((policy) => applied.add(policy.epoch));
      store.hold = Completer();
      final running = service.accept(await policies.signed(2));
      await store.held.future;
      expect(service.current.epoch, 1);
      expect(applied, isEmpty);
      store.hold!.complete();
      expect((await running).decision, PolicyDecision.applied);
      expect(service.current.epoch, 2);
      expect(service.storedPolicy, StoredPolicy.inUse);
      await pumpEventQueue();
      expect(applied, [2]);
    });

    test('the same policy twice at once is verified and stored once', () async {
      final service = await start();
      final two = await policies.signed(2);
      verified().clear();
      final results = await Future.wait([
        service.accept(two),
        service.accept(two),
      ]);
      expect(results.map((r) => r.decision), [
        PolicyDecision.applied,
        PolicyDecision.same,
      ]);
      expect(verified(), [ed25519Id, slhDsaId]);
      expect(store.saves, hasLength(1));
    });

    test('policies handed in at once are stored in ascending order', () async {
      final service = await start();
      final three = await policies.signed(3);
      final two = await policies.signed(2);
      final results = await Future.wait([
        service.accept(three),
        service.accept(two),
      ]);
      expect(results.map((r) => r.decision), [
        PolicyDecision.applied,
        PolicyDecision.lowerEpoch,
      ]);
      expect(store.content, three);
      expect(store.saves, hasLength(1));
    });

    test('the caller cannot change what is being accepted', () async {
      final service = await start();
      final two = await policies.signed(2);
      final handed = Uint8List.fromList(two);
      final running = service.accept(handed);
      handed.fillRange(0, handed.length, 0);
      expect((await running).decision, PolicyDecision.applied);
      expect(service.current.signedPolicy, two);
    });

    test('a failed save applies nothing and is retried before anything '
        'else', () async {
      final service = await start();
      final two = await policies.signed(2);
      store.failSave = true;
      expect(await accept(service, two), PolicyDecision.notStored);
      expect(service.current.epoch, 1);
      // while it fails, nothing further is verified
      verified().clear();
      expect(
        await accept(service, await policies.signed(3)),
        PolicyDecision.notStored,
      );
      expect(verified(), isEmpty);

      store.failSave = false;
      expect(await accept(service, two), PolicyDecision.same);
      expect(service.current.epoch, 2);
      expect(store.content, two);
    });

    test('what was written but not confirmed takes effect once it is read '
        'back, and is not written again', () async {
      final service = await start();
      final eight = await policies.signed(8);
      store
        ..failSave = true
        ..writeBeforeFailing = true;
      expect(await accept(service, eight), PolicyDecision.notStored);
      expect(service.current.epoch, 1);
      store.failSave = false;
      expect(
        await accept(service, await policies.signed(5)),
        PolicyDecision.lowerEpoch,
      );
      expect(service.current.epoch, 8);
      expect(store.content, eight);
      expect(store.saves, isEmpty);
    });

    test('a late confirmation reported by storeChanged', () async {
      final service = await start();
      final eight = await policies.signed(8);
      store.failSave = true;
      expect(await accept(service, eight), PolicyDecision.notStored);
      store.content = eight;
      verified().clear();
      await service.storeChanged();
      expect(service.current.epoch, 8);
      expect(verified(), isEmpty);
      expect(service.storedPolicy, StoredPolicy.inUse);
      expect(store.saves, isEmpty);
    });

    test('a newer policy written by another holder takes effect on '
        'storeChanged and replaces a pending one', () async {
      final service = await start();
      store.failSave = true;
      await accept(service, await policies.signed(3));
      store
        ..failSave = false
        ..content = await policies.signed(4);
      await service.storeChanged();
      expect(service.current.epoch, 4);
      expect(
        await accept(service, await policies.signed(4)),
        PolicyDecision.same,
      );
      expect(store.saves, isEmpty);
    });

    test('an older policy found by storeChanged changes nothing', () async {
      final service = await start();
      final two = await policies.signed(2);
      await accept(service, await policies.signed(3));
      store.content = two;
      await service.storeChanged();
      expect(service.current.epoch, 3);
      expect(service.storedPolicy, StoredPolicy.outdated);
    });

    test('a pending policy stays pending while the store holds an older '
        'one', () async {
      final service = await start();
      await accept(service, await policies.signed(2));
      store.failSave = true;
      await accept(service, await policies.signed(3));
      store.failSave = false;
      await service.storeChanged();
      expect(service.current.epoch, 2);
      expect(
        await accept(service, await policies.signed(2)),
        PolicyDecision.lowerEpoch,
      );
      expect(service.current.epoch, 3);
    });

    group('a restart', () {
      Future<void> restartDuringSave({required bool written}) async {
        final service = await start();
        store
          ..hold = Completer()
          ..writeBeforeHolding = written;
        unawaited(service.accept(await policies.signed(2)));
        await store.held.future;
        // the old process is gone: its save never completes
        store = MemoryPolicyStore(store.content);
        final restarted = await start();
        expect(restarted.current.epoch, written ? 2 : 1);
        expect(
          await accept(restarted, await policies.signed(2)),
          written ? PolicyDecision.same : PolicyDecision.applied,
        );
      }

      test('before the save', () async {
        final service = await start();
        expect(service.current.epoch, 1);
        final restarted = await start();
        expect(restarted.current.epoch, 1);
        expect(restarted.storedPolicy, StoredPolicy.none);
      });
      test(
        'during the save, nothing written',
        () => restartDuringSave(written: false),
      );
      test(
        'after the write, before the confirmation',
        () => restartDuringSave(written: true),
      );
      test('after the confirmation', () async {
        await accept(await start(), await policies.signed(2));
        final restarted = await start();
        expect(restarted.current.epoch, 2);
        expect(restarted.storedPolicy, StoredPolicy.inUse);
      });
    });

    test('an unreadable store is read again before anything is '
        'verified', () async {
      store
        ..content = await policies.signed(4)
        ..failLoad = true;
      final service = await start();
      expect(service.current.epoch, 1);
      expect(service.storedPolicy, StoredPolicy.unreadable);
      expect(service.storedRejection, isNull);
      verified().clear();
      expect(
        await accept(service, await policies.signed(2)),
        PolicyDecision.notStored,
      );
      expect(verified(), isEmpty);
      expect(store.saves, isEmpty);

      store.failLoad = false;
      expect(
        await accept(service, await policies.signed(2)),
        PolicyDecision.lowerEpoch,
      );
      expect(service.current.epoch, 4);
    });

    test('a failed load in storeChanged blocks writing until the store is '
        'read', () async {
      final service = await start();
      store.failLoad = true;
      await service.storeChanged();
      expect(service.storedPolicy, StoredPolicy.unreadable);
      expect(
        await accept(service, await policies.signed(2)),
        PolicyDecision.notStored,
      );
      expect(store.saves, isEmpty);
    });

    test('a store that throws something else does not stop later '
        'calls', () async {
      final broken = _BrokenStore();
      final service = await PolicyService.create(
        policies.registry,
        await policies.root(),
        broken,
      );
      broken.broken = true;
      await expectLater(
        service.accept(await policies.signed(2)),
        throwsStateError,
      );
      expect(service.current.epoch, 1);
      broken.broken = false;
      // the pending policy is written first
      expect(
        await accept(service, await policies.signed(2)),
        PolicyDecision.same,
      );
      expect(service.current.epoch, 2);
    });
  });

  group('rule 4, update required', () {
    for (final (layer, suites) in [
      (Layer.link, [0x0111, 0x0112]),
      (Layer.onion, [0x0201, 0x0202]),
      (Layer.e2e, [0x0301]),
    ]) {
      test('${layer.name} without a preferred or active suite', () async {
        for (final state in [null, 3, 4]) {
          final service = await start();
          await accept(
            service,
            await policies.signed(
              2,
              rules: {
                ...baselineRules,
                for (final suite in suites) suite: state,
              },
            ),
          );
          expect(service.current.epoch, 2);
          expect(service.current.unusableLayers, [layer], reason: '$state');
          store = MemoryPolicyStore();
        }
      });
    }

    test('a policy that names only unknown suites leaves every layer '
        'unusable', () async {
      final service = await start();
      await accept(service, await policies.signed(2, rules: {0x7f02: 2}));
      expect(service.current.unusableLayers, Layer.values);
    });
  });

  group('rule 5, only a new epoch changes anything', () {
    test('sunset_hint and issued_at are information only', () async {
      final bytes = WireCryptoPolicy(
        rootProfile: testnetProfile,
        epoch: 2,
        issuedAt: 0,
        rules: [WireSuiteRule(suiteId: 0x0111, state: 2, sunsetHint: 1)],
        nodeSigSets: [
          [0x0201, 0x0203],
        ],
      ).encode();
      final service = await start();
      expect(
        await accept(service, await policies.wrap(bytes)),
        PolicyDecision.applied,
      );
      expect(service.current.stateOf(_linkA), SuiteState.preferred);
      expect(service.current.content.rules.single.sunsetHint, 1);
    });
  });

  group('rule 6, the baseline', () {
    test('applies without a stored policy and is not stored', () async {
      final service = await start(baseline: 3);
      expect(service.current.epoch, 3);
      expect(service.storedPolicy, StoredPolicy.none);
      expect(store.saves, isEmpty);
    });

    test('an unacceptable one stops the start', () async {
      await expectLater(start(baseline: 1, floor: 2), throwsStateError);
    });

    test('a stored policy below the floor is discarded and '
        'overwritten', () async {
      store.content = await policies.signed(4);
      final service = await start(baseline: 6, floor: 5);
      expect(service.current.epoch, 6);
      expect(service.storedPolicy, StoredPolicy.rejected);
      expect(service.storedRejection, PolicyDecision.belowFloor);
      expect(
        await accept(service, await policies.signed(7)),
        PolicyDecision.applied,
      );
      expect((await start(baseline: 6, floor: 5)).current.epoch, 7);
    });

    test('a stored policy of another root is discarded and '
        'overwritten', () async {
      store.content = await policies.signed(9, profile: mainProfile);
      final service = await start();
      expect(service.current.epoch, 1);
      expect(service.storedRejection, PolicyDecision.wrongRoot);
      expect(
        await accept(service, await policies.signed(2)),
        PolicyDecision.applied,
      );
      expect(service.storedPolicy, StoredPolicy.inUse);
      expect(service.storedRejection, isNull);
    });

    test('a stored policy of another key of the same profile is '
        'discarded', () async {
      store.content = await (await TestPolicies.create(seed: 9)).signed(9);
      final service = await start();
      expect(service.current.epoch, 1);
      expect(service.storedRejection, PolicyDecision.badSignature);
      expect(
        await accept(service, await policies.signed(2)),
        PolicyDecision.applied,
      );
    });

    for (final (name, bytes) in [
      ('empty', <int>[]),
      ('garbage', [1, 2, 3]),
      ('too long', List.filled(PolicyStore.maxStoredBytes + 1, 0)),
    ]) {
      test('$name stored bytes hold nothing back', () async {
        store.content = Uint8List.fromList(bytes);
        final service = await start();
        expect(service.current.epoch, 1);
        expect(service.storedPolicy, StoredPolicy.rejected);
        expect(
          await accept(service, await policies.signed(2)),
          PolicyDecision.applied,
        );
      });
    }

    test('of two policies of one epoch the stored one is kept', () async {
      store.content = await policies.signed(1, issuedAt: 1);
      final service = await start();
      expect(service.current.signedPolicy, store.content);
      expect(service.provenEquivocation, const Equivocation(1, proven: true));
    });

    test('a stored baseline is no equivocation', () async {
      store.content = await policies.signed(1);
      final service = await start();
      expect(service.equivocation, isNull);
      expect(service.storedPolicy, StoredPolicy.inUse);
    });
  });

  group('a stored policy this build cannot use', () {
    Future<Uint8List> beyondTheForm(int epoch) =>
        policies.wrap(policyBytes(epoch, sigSets: const []));

    test('is only replaced by a higher epoch', () async {
      final limits = policies.registry.policyLimits;
      for (final nine in [
        await beyondTheForm(9),
        await policies.signed(
          9,
          rules: {for (var i = 0; i <= limits.maxRules; i++) 0x7000 + i: 1},
        ),
        // an unknown field 15 takes the envelope over the size limit
        Uint8List.fromList([
          ...await policies.signed(9),
          0x7a, 0x80, 0xc0, 0x02, // tag, length 40960
          ...List.filled(40960, 0),
        ]),
      ]) {
        store = MemoryPolicyStore(nine);
        final service = await start(baseline: 2);
        expect(service.storedPolicy, StoredPolicy.unsupported);
        expect(
          service.storedRejection,
          anyOf(PolicyDecision.tooLarge, PolicyDecision.malformed),
        );
        expect(service.current.epoch, 2);
        for (final epoch in [4, 9]) {
          final older = await policies.signed(epoch);
          verified().clear();
          expect(await accept(service, older), PolicyDecision.superseded);
          expect(verified(), isEmpty);
        }
        expect(store.content, nine);
        expect(
          await accept(service, await policies.signed(10)),
          PolicyDecision.applied,
        );
        expect(service.storedPolicy, StoredPolicy.inUse);
        expect(service.storedRejection, isNull);
      }
    });

    test('replaces a pending one it is not below', () async {
      final service = await start();
      store.failSave = true;
      await accept(service, await policies.signed(3));
      store
        ..failSave = false
        ..content = await beyondTheForm(3);
      await service.storeChanged();
      expect(
        await accept(service, await policies.signed(3)),
        PolicyDecision.superseded,
      );
      expect(store.saves, isEmpty);
    });

    test('of an older epoch than the effective one blocks nothing', () async {
      store.content = await beyondTheForm(3);
      final service = await start(baseline: 5);
      expect(service.storedPolicy, StoredPolicy.outdated);
      expect(service.storedRejection, isNull);
    });

    test('another policy of the effective epoch beside it is still '
        'reported', () async {
      store.content = await beyondTheForm(9);
      final service = await start(baseline: 5);
      expect(
        await accept(service, await policies.signed(5, issuedAt: 1)),
        PolicyDecision.equivocation,
      );
      expect(store.saves, isEmpty);
    });

    test('of the effective epoch proves two policies of it', () async {
      store.content = await beyondTheForm(5);
      final service = await start(baseline: 5);
      expect(service.provenEquivocation, const Equivocation(5, proven: true));
    });

    test('with a bad signature holds nothing back', () async {
      store.content = TestPolicies.withBadSignature(
        await beyondTheForm(9),
        slhDsaId,
      );
      final service = await start();
      expect(service.storedPolicy, StoredPolicy.rejected);
      expect(
        await accept(service, await policies.signed(2)),
        PolicyDecision.applied,
      );
    });
  });

  group('rule 7 and the root profile', () {
    for (final (profile, testnet) in [
      (testnetProfile, true),
      (mainProfile, false),
    ]) {
      test('sunset and experimental under a '
          '${testnet ? 'testnet' : 'main'} root', () async {
        final service = await start(profile: profile);
        await accept(
          service,
          await policies.signed(
            2,
            profile: profile,
            rules: {0x0111: null, 0x0112: 3, 0x0100: 2, 0x7f02: 2},
          ),
        );
        final view = service.current;
        expect(view.preferenceOrder(Layer.link), testnet ? [_linkA] : isEmpty);
        expect(
          view.acceptanceOrder(Layer.link),
          testnet ? [_linkB, _linkA] : [_linkB],
        );
        expect(view.accepts(_linkA), testnet);
        expect(view.accepts(_linkB), isTrue);
        expect(view.accepts(const SuiteId(0x0100)), isFalse);
        expect(view.accepts(const SuiteId(0x7f02)), isFalse);
        expect(
          SuiteSelector.stillAcceptable(_linkA, view, Layer.link),
          testnet,
        );
        expect(
          SuiteSelector.stillAcceptable(_linkB, view, Layer.onion),
          isFalse,
        );
      });
    }
  });

  group('content, what the vectors leave open', () {
    Future<PolicyDecision> judge(List<int> bytes) async =>
        accept(await start(), await policies.wrap(Uint8List.fromList(bytes)));

    final tooManyRules = {for (var i = 0; i < 65; i++) 0x7000 + i: 1};
    const tooLargeSet = [1, 2, 3, 4, 5, 6, 7, 8, 9];

    test('issued_at and a missing signature set come before the '
        'counts', () async {
      expect(
        await judge(policyBytes(2, issuedAt: -1, rules: tooManyRules)),
        PolicyDecision.malformed,
      );
      expect(
        await judge(policyBytes(2, rules: tooManyRules, sigSets: const [])),
        PolicyDecision.malformed,
      );
    });

    test('the rules come before the signature sets', () async {
      // the suite 0111 twice, then a set that is too large
      final twice = [
        ...policyBytes(2, sigSets: const [tooLargeSet]),
        0x22,
        0x05,
        0x08,
        0x91,
        0x02,
        0x10,
        0x01,
      ];
      expect(await judge(twice), PolicyDecision.malformed);
    });

    test('the signature sets are judged one by one', () async {
      expect(
        await judge(
          policyBytes(
            2,
            sigSets: const [
              [2, 1],
              tooLargeSet,
            ],
          ),
        ),
        PolicyDecision.malformed,
      );
      expect(
        await judge(policyBytes(2, sigSets: const [tooLargeSet, []])),
        PolicyDecision.tooLarge,
      );
    });

    // wire types 1 (8 bytes) and 5 (4 bytes) are unknown fields, skipped
    for (final (name, type, length) in [('64-bit', 1, 8), ('32-bit', 5, 4)]) {
      List<int> fixed(int field) => [
        field << 3 | type,
        ...List.filled(length, 0x7f),
      ];

      test('a $name epoch is no epoch', () async {
        expect(
          await judge([...policyBytes(0), ...fixed(2)]),
          PolicyDecision.malformed,
        );
        final service = await start();
        expect(
          await accept(
            service,
            await policies.wrap(
              Uint8List.fromList([...policyBytes(2), ...fixed(2)]),
            ),
          ),
          PolicyDecision.applied,
        );
        expect(service.current.epoch, 2);
      });

      test('a $name state is no state', () async {
        final rule = [0x08, 0x91, 0x02, ...fixed(2)];
        final service = await start();
        await accept(
          service,
          await policies.wrap(
            Uint8List.fromList([
              ...policyBytes(2, rules: {}),
              0x22,
              rule.length,
              ...rule,
            ]),
          ),
        );
        expect(service.current.stateOf(_linkA), SuiteState.experimental);
      });

      test('a $name alg_id is none', () async {
        final set = fixed(1);
        expect(
          await judge([
            ...policyBytes(2, sigSets: const []),
            0x2a,
            set.length,
            ...set,
          ]),
          PolicyDecision.malformed,
        );
        // in the envelope the id is then 0, and no signature of the root's
        final service = await start();
        final envelope = WireSignedPolicy.parse(await policies.signed(2));
        final entry = [...fixed(1), 0x12, 0x01, 0x00];
        expect(
          await accept(service, [
            ...WireSignedPolicy(
              policy: envelope.policy,
              rootSigs: const [],
            ).encode(),
            0x12,
            entry.length,
            ...entry,
          ]),
          PolicyDecision.signatureShape,
        );
      });
    }
  });

  test('a sender is blamed for an old policy only if it had announced a '
      'higher epoch', () {
    for (final decision in [
      PolicyDecision.lowerEpoch,
      PolicyDecision.belowFloor,
    ]) {
      final result = PolicyResult(decision, 4);
      expect(result.countsAgainstSender(0), isFalse);
      expect(result.countsAgainstSender(4), isFalse);
      expect(result.countsAgainstSender(5), isTrue);
    }
  });

  group('the root', () {
    test('the switch is off and nothing is embedded', () {
      expect(EmbeddedRoot.active, isFalse);
      expect(EmbeddedRoot.content, isNull);
      expect(EmbeddedRoot.embedded(policies.registry), isNull);
    });

    test('the switch decides which root counts', () async {
      final embedded = await policies.root();
      final injected = await policies.root(profile: mainProfile);
      TrustedRoot? never() => throw StateError('asked');
      expect(
        EmbeddedRoot.chooseWith(true, () => embedded, never),
        same(embedded),
      );
      expect(
        EmbeddedRoot.chooseWith(false, never, () => injected),
        same(injected),
      );
      expect(EmbeddedRoot.choose(never, () => null), isNull);
      expect(
        () => EmbeddedRoot.chooseWith(true, () => null, never),
        throwsStateError,
      );
    });

    test('floor and baseline are required', () async {
      final profile = policies.profile(testnetProfile);
      expect(() => TrustedRoot(profile, 0, [1]), throwsArgumentError);
      expect(() => TrustedRoot(profile, 1, []), throwsArgumentError);
    });

    test('a root file that describes none is a FormatException', () async {
      final ed = base64.encode(List.filled(32, 1));
      final slh = base64.encode(List.filled(64, 1));
      final good = <String, Object?>{
        'format': 'redpanda-policy-root',
        'version': 1,
        'rootProfile': testnetProfile,
        'minPolicyEpoch': 1,
        'publicKeys': [ed, slh],
        'signedBaseline': 'AAAA',
      };
      TrustedRoot parse(Object? json) =>
          parsePolicyRoot(policies.registry, jsonEncode(json));
      expect(parse(good).minPolicyEpoch, 1);
      expect(parse({...good, 'minPolicyEpoch': 2.0}).minPolicyEpoch, 2);

      final bad = <Object?>[
        null,
        [good],
        {...good, 'format': 'redpanda-crypto-policy'},
        {...good, 'version': 2},
        {...good, 'version': '1'},
        for (final member in good.keys) {...good}..remove(member),
        {...good, 'rootProfile': 2},
        {...good, 'rootProfile': 32769.5},
        {...good, 'rootProfile': '32769'},
        {...good, 'minPolicyEpoch': 0},
        {...good, 'minPolicyEpoch': 1.5},
        {...good, 'minPolicyEpoch': 1e19},
        {
          ...good,
          'publicKeys': [ed],
        },
        {
          ...good,
          'publicKeys': [ed, ed],
        },
        {
          ...good,
          'publicKeys': [ed, null],
        },
        {
          ...good,
          'publicKeys': [ed, '!'],
        },
        {...good, 'signedBaseline': ''},
        {...good, 'signedBaseline': 1},
      ];
      for (final json in bad) {
        expect(() => parse(json), throwsFormatException, reason: '$json');
      }
      for (final text in [
        '',
        '{',
        '[' * 100000,
        ' ' * (maxPolicyRootLength + 1),
      ]) {
        expect(
          () => parsePolicyRoot(policies.registry, text),
          throwsFormatException,
        );
      }
    });
  });
}

/// A store whose adapter has a bug.
final class _BrokenStore implements PolicyStore {
  bool broken = false;

  @override
  Future<Uint8List?> load() async => null;

  @override
  Future<void> save(Uint8List signedPolicy) async {
    if (broken) throw StateError('bug');
  }
}
