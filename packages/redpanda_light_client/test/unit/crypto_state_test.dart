import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:hex/hex.dart';
import 'package:redpanda_light_client/src/client/crypto_state.dart';
import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/crypto/identity/identity.dart';
import 'package:redpanda_light_client/src/crypto/policy/policy.dart';
import 'package:redpanda_light_client/src/domain/crypto_state_update.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import 'package:redpanda_light_client/src/crypto/provider/standard_crypto_provider.dart';
import 'package:redpanda_light_client/src/crypto/suite/suite.dart';
import 'package:test/test.dart';

import '../crypto_core/support/counting_provider.dart';
import '../helpers/policy_vectors.dart';
import '../helpers/wait_for.dart';

class _Client {
  final RedPandaLightClient client;
  final List<StateUpdate> updates = [];

  _Client(this.client) {
    client.stateUpdates.listen(updates.add);
  }

  List<PolicyStoreRequest> get requests =>
      updates.whereType<PolicyStoreRequest>().toList();

  int? get epoch => updates.whereType<CryptoPolicyStatus>().lastOrNull?.epoch;

  Future<void> requested([int count = 1]) =>
      waitFor(() => requests.length == count);
}

Future<_Client> _client({
  bool protocol24 = true,
  String? testRootJson,
  Duration? persistTimeout,
  DateTime Function()? now,
}) async {
  final keys = await KeyPair.generate();
  final client = RedPandaLightClient(
    selfNodeId: NodeId.fromPublicKey(keys),
    selfKeys: keys,
    seeds: const [],
    protocol24: protocol24,
    testRootJson: testRootJson ?? testnetRootJson,
    policyPersistTimeout: persistTimeout ?? const Duration(seconds: 10),
    now: now,
  );
  addTearDown(client.disconnect);
  return _Client(client);
}

/// A client that was handed [stored].
Future<_Client> _restored({Uint8List? stored, Duration? persistTimeout}) async {
  final c = await _client(persistTimeout: persistTimeout);
  await c.client.restoreCryptoState(StoredCryptoState(signedPolicy: stored));
  await c.client.cryptoReady;
  return c;
}

void main() {
  final switched = vectorPolicy('switch');

  group('without protocol 24 or a root', () {
    test('there is no crypto state and the test root is not read', () async {
      final c = await _client(protocol24: false, testRootJson: 'no root');
      expect(c.client.keepsCryptoState, isFalse);
      await c.client.restoreCryptoState(
        StoredCryptoState(signedPolicy: switched),
      );
      await c.client.cryptoReady;
      c.client.confirmPolicyPersisted(switched, stored: true);
      final result = await c.client.acceptPolicy(switched);
      expect(result.decision, PolicyDecision.notStored);
      expect(c.updates, isEmpty);
    });

    test('protocol 24 without a root keeps nothing', () async {
      final keys = await KeyPair.generate();
      final client = RedPandaLightClient(
        selfNodeId: NodeId.fromPublicKey(keys),
        selfKeys: keys,
        seeds: const [],
        protocol24: true,
      );
      addTearDown(client.disconnect);
      expect(client.keepsCryptoState, isFalse);
    });

    test('a test root that cannot be read fails the start', () {
      expect(_client(testRootJson: '{}'), throwsFormatException);
    });
  });

  group('the policy', () {
    test('none is in effect before the stored one is known', () async {
      final c = await _client();
      expect(c.client.keepsCryptoState, isTrue);
      var ready = false;
      unawaited(c.client.cryptoReady.then((_) => ready = true));
      final result = await c.client.acceptPolicy(switched);
      expect(result.decision, PolicyDecision.notStored);
      expect(ready, isFalse);
      expect(c.updates, isEmpty);
    });

    test('takes effect only once the app has confirmed the write', () async {
      final c = await _restored();
      await waitFor(() => c.epoch == 1);
      final result = c.client.acceptPolicy(switched);
      await c.requested();
      expect(c.requests.single.signedPolicy, switched);
      expect(c.requests.single.replaces, isNull);
      await pumpEventQueue();
      expect(c.epoch, 1);

      c.client.confirmPolicyPersisted(switched, stored: true);
      expect((await result).decision, PolicyDecision.applied);
      await waitFor(() => c.epoch == 2);
    });

    test(
      'a failed write leaves the old one; the next try asks again',
      () async {
        final c = await _restored();
        final first = c.client.acceptPolicy(switched);
        await c.requested();
        c.client.confirmPolicyPersisted(switched, stored: false);
        expect((await first).decision, PolicyDecision.notStored);
        expect(c.epoch, 1);

        final second = c.client.acceptPolicy(switched);
        await c.requested(2);
        c.client.confirmPolicyPersisted(switched, stored: true);
        await second;
        await waitFor(() => c.epoch == 2);
      },
    );

    test('a confirmation after the time limit still counts', () async {
      final c = await _restored(
        persistTimeout: const Duration(milliseconds: 20),
      );
      final result = await c.client.acceptPolicy(switched);
      expect(result.decision, PolicyDecision.notStored);
      expect(c.epoch, 1);

      c.client.confirmPolicyPersisted(switched, stored: true);
      await waitFor(() => c.epoch == 2);
    });

    test('a confirmation of other bytes answers no save', () async {
      final requests = <PolicyStoreRequest>[];
      final store = AppPolicyStore(
        (update) => requests.add(update as PolicyStoreRequest),
        timeout: const Duration(seconds: 10),
      )..restore(null, unreadable: false);
      var done = false;
      final save = store.save(switched).then((_) => done = true);
      final other = vectorPolicy('other-switch');

      expect(store.confirm(other, stored: false), isFalse);
      // what another holder of the database wrote is taken as stored
      expect(store.confirm(other, stored: true), isTrue);
      await pumpEventQueue();
      expect(done, isFalse);
      expect(await store.load(), other);

      expect(store.confirm(switched, stored: true), isFalse);
      await save;
      expect(await store.load(), switched);
      expect(requests, hasLength(1));
    });

    test('a stored policy that cannot be read is never overwritten', () async {
      final c = await _client();
      await c.client.restoreCryptoState(
        const StoredCryptoState(policyUnreadable: true),
      );
      final result = await c.client.acceptPolicy(switched);
      expect(result.decision, PolicyDecision.notStored);
      await waitFor(() => c.epoch == 1);
      expect(c.requests, isEmpty);
    });

    test(
      'one that could not be read is taken over once it is handed in',
      () async {
        final c = await _client();
        await c.client.restoreCryptoState(
          const StoredCryptoState(policyUnreadable: true),
        );
        await waitFor(() => c.epoch == 1);
        await c.client.restoreCryptoState(
          StoredCryptoState(signedPolicy: switched),
        );
        await waitFor(() => c.epoch == 2);
        expect(c.requests, isEmpty);
      },
    );

    test('a newer one that waits is asked for again once what is stored is '
        'known', () async {
      final c = await _restored();
      final newer = vectorPolicy('everything');
      final result = c.client.acceptPolicy(newer);
      await c.requested();
      // an earlier worker has written in between
      c.client.confirmPolicyPersisted(switched, stored: true);
      c.client.confirmPolicyPersisted(newer, stored: false);
      expect((await result).decision, PolicyDecision.notStored);
      await c.requested(2);
      expect(c.requests.last.signedPolicy, newer);
      expect(c.requests.last.replaces, switched);
      // once only: a second failure is not retried by itself
      c.client.confirmPolicyPersisted(newer, stored: false);
      await pumpEventQueue();
      expect(c.requests, hasLength(2));
      expect(c.epoch, 2);
    });

    test('a confirmation while the client is being set up counts', () async {
      final provider = CountingProvider(StandardCryptoProvider());
      final registry = SuiteRegistry.standard(provider);
      final updates = <StateUpdate>[];
      final state = ClientCryptoState(
        registry,
        parsePolicyRoot(registry, testnetRootJson),
        updates.add,
        unixSeconds: () => 1800000000,
      );
      addTearDown(state.close);
      // two root signatures of the baseline; the third verification is of the
      // stored policy, which has been read by then
      provider.onVerify = () {
        if (provider.verified.length == 3) {
          unawaited(
            state.confirmPersisted(vectorPolicy('everything'), stored: true),
          );
        }
      };
      await state.restore(StoredCryptoState(signedPolicy: switched));
      expect(state.policy!.current.epoch, 3);
    });

    test('closing fails a save that waits for the app', () async {
      final c = await _restored(persistTimeout: const Duration(hours: 1));
      final result = c.client.acceptPolicy(switched);
      await c.requested();
      await c.client.disconnect();
      expect((await result).decision, PolicyDecision.notStored);
    });

    test('the stored one is in effect from the start', () async {
      final c = await _restored(stored: switched);
      await waitFor(() => c.epoch == 2);
      final result = await c.client.acceptPolicy(switched);
      expect(result.decision, PolicyDecision.same);
      expect(c.requests, isEmpty);
    });

    test('a stored one of another root is not used', () async {
      final foreign = vectorPolicy('production');
      final c = await _restored(stored: foreign);
      await waitFor(() => c.epoch == 1);
      unawaited(c.client.acceptPolicy(switched));
      await c.requested();
      // the app may replace exactly what it handed over
      expect(c.requests.single.replaces, foreign);
      c.client.confirmPolicyPersisted(switched, stored: true);
      await waitFor(() => c.epoch == 2);
    });

    test('a layer without a usable suite is reported', () async {
      final c = await _restored(stored: vectorPolicy('update-required'));
      await waitFor(() => c.updates.whereType<CryptoPolicyStatus>().isNotEmpty);
      final status = c.updates.whereType<CryptoPolicyStatus>().last;
      expect(status.updateRequired, isTrue);
      expect(status.epoch, 9007199254740993);
    });
  });

  group('identity bundles', () {
    final vectors =
        jsonDecode(
              File(
                'test/crypto_core/vectors/redpandaj/key-bundle.json',
              ).readAsStringSync(),
            )
            as Map<String, dynamic>;
    final valid = (vectors['cases'] as List).first as Map<String, dynamic>;
    final signed = Uint8List.fromList(
      HEX.decode(
        ((vectors['bundles'] as List)[valid['bundle'] as int]
                as Map<String, dynamic>)['signedBundle']
            as String,
      ),
    );
    final now = DateTime.fromMillisecondsSinceEpoch(
      (valid['now'] as int) * 1000,
    );

    Future<StoredBundle> verified() async {
      final c = await _client(now: () => now);
      await c.client.restoreCryptoState(const StoredCryptoState());
      await c.client.bundleVerifier!.verify(signed);
      await waitFor(() => c.updates.whereType<BundleCacheUpdate>().isNotEmpty);
      return c.updates.whereType<BundleCacheUpdate>().single.upserts.single;
    }

    test('a later handover adds bundles and keeps the known ones', () async {
      final stored = await verified();
      final other = StoredBundle(
        fingerprint: Uint8List(32)..[0] = 1,
        seq: 7,
        bundleHash: Uint8List(32),
        keepUntil: 1 << 40,
      );

      final c = await _client(now: () => now);
      await c.client.restoreCryptoState(const StoredCryptoState());
      await c.client.restoreCryptoState(StoredCryptoState(bundles: [stored]));
      await c.client.restoreCryptoState(StoredCryptoState(bundles: [other]));
      await c.client.restoreCryptoState(const StoredCryptoState());
      final fingerprint = Fingerprint(stored.fingerprint);
      expect(
        (await c.client.bundleVerifier!.find(fingerprint))?.signedBundle,
        stored.signedBundle,
      );
      expect(c.client.bundleVerifier!.sizes.known, 2);
    });

    test('a key set the policy in effect does not accept is refused', () async {
      final refused = (vectors['cases'] as List)
          .cast<Map<String, dynamic>>()
          .firstWhere((c) => c['name'] == 'sig-set-refused');
      final bytes = signed.toList();
      for (final edit in (refused['edits'] as List).reversed) {
        final offset = (edit as Map<String, dynamic>)['offset'] as int;
        bytes.replaceRange(
          offset,
          offset + (edit['delete'] as int),
          HEX.decode(edit['insert'] as String),
        );
      }
      final c = await _client(now: () => now);
      await c.client.restoreCryptoState(const StoredCryptoState());
      await expectLater(
        c.client.bundleVerifier!.verify(bytes),
        throwsA(
          isA<BundleException>().having(
            (e) => e.reason,
            'reason',
            BundleReason.sigSet,
          ),
        ),
      );
    });

    test('a handover to the app that fails does not fail the call', () async {
      final registry = SuiteRegistry.standard(StandardCryptoProvider());
      var reports = 0;
      final state = ClientCryptoState(
        registry,
        parsePolicyRoot(registry, testnetRootJson),
        (update) {
          if (update is! BundleCacheUpdate) return;
          reports++;
          throw StateError('closed');
        },
        unixSeconds: () => valid['now'] as int,
      );
      addTearDown(state.close);
      await state.restore(const StoredCryptoState());
      final bundle = await state.bundles!.verify(signed);
      await state.bundles!.find(bundle.fingerprint);
      // swallowed here, so the verifier does not report it again and again
      expect(reports, 1);
    });

    test('changes are handed to the app and come back at the start', () async {
      final first = await _client(now: () => now);
      await first.client.restoreCryptoState(const StoredCryptoState());
      final bundle = await first.client.bundleVerifier!.verify(signed);
      await waitFor(
        () => first.updates.whereType<BundleCacheUpdate>().isNotEmpty,
      );
      final stored = first.updates
          .whereType<BundleCacheUpdate>()
          .single
          .upserts
          .single;
      expect(stored.fingerprint, bundle.fingerprint.bytes);
      expect(stored.signedBundle, bundle.signedBundle);
      expect(stored.hasUsableLengths, isTrue);

      final second = await _client(now: () => now);
      final broken = StoredBundle(
        fingerprint: Uint8List(32),
        seq: 1,
        bundleHash: Uint8List(3),
        keepUntil: 1 << 40,
      );
      await second.client.restoreCryptoState(
        StoredCryptoState(bundles: [broken, stored]),
      );
      expect(
        (await second.client.bundleVerifier!.find(
          bundle.fingerprint,
        ))?.signedBundle,
        bundle.signedBundle,
      );
      await pumpEventQueue();
      // only what the client dropped is reported
      final update = second.updates.whereType<BundleCacheUpdate>().single;
      expect(update.upserts, isEmpty);
      expect(update.removed.single, broken.fingerprint);
    });
  });
}
