import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:hex/hex.dart';
import 'package:redpanda_light_client/src/client/crypto_state.dart';
import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/crypto/policy/policy.dart';
import 'package:redpanda_light_client/src/domain/crypto_state_update.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import 'package:test/test.dart';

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
