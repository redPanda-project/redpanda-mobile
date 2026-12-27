/// The crypto state across the death of the network worker: the real worker
/// loop and the real client in it, the test in the place of the app's
/// database.
library;

import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:redpanda_light_client/src/client/isolate_client.dart';
import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/domain/crypto_state_update.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';
import 'package:test/test.dart';

import '../helpers/policy_vectors.dart';
import '../helpers/wait_for.dart';

/// Takes policies through a queued command, as there is none for them yet.
class _Client extends RedPandaLightClient {
  _Client({
    required super.selfNodeId,
    required super.selfKeys,
    super.seeds,
    super.protocol24,
    super.testRootJson,
  });

  @override
  Future<void> sendGroupHandshake(String channelId, List<int> handshake) async {
    unawaited(acceptPolicy(handshake));
    // gone before anything about the policy reaches the app
    if (channelId == 'die') Isolate.exit();
  }

  @override
  Future<void> disconnect() async => Isolate.exit();
}

void _worker(SendPort mainSendPort) {
  runWorker(
    mainSendPort,
    createClient:
        ({
          required selfNodeId,
          required selfKeys,
          List<String> seeds = const [],
          bool protocol24 = false,
          String? testRootJson,
          String seedPins = '',
        }) => _Client(
          selfNodeId: selfNodeId,
          selfKeys: selfKeys,
          seeds: seeds,
          protocol24: protocol24,
          testRootJson: testRootJson,
        ),
  );
}

class _App {
  final RedPandaIsolateClient client = RedPandaIsolateClient(
    seeds: const [],
    protocol24: true,
    testRootJson: testnetRootJson,
    workerEntryPoint: _worker,
  );
  final List<StateUpdate> updates = [];

  _App() {
    client.stateUpdates.listen(updates.add);
    addTearDown(client.dispose);
  }

  List<PolicyStoreRequest> get requests =>
      updates.whereType<PolicyStoreRequest>().toList();

  /// The epoch each status so far named, one per worker and change.
  List<int> get epochs => [
    for (final status in updates.whereType<CryptoPolicyStatus>()) status.epoch,
  ];

  Future<void> start() async {
    await client.restoreCryptoState(const StoredCryptoState());
    await waitFor(() => epochs.length == 1);
  }

  Future<void> offer(Uint8List policy, {bool die = false}) => client
      .sendGroupHandshake(die ? 'die' : 'live', policy)
      .then((_) {}, onError: (Object _) {});

  /// Ends the worker and waits until the next one reports its policy.
  Future<void> respawn() async {
    final seen = epochs.length;
    await client.disconnect();
    await waitFor(() => epochs.length > seen);
  }
}

void main() {
  final switched = vectorPolicy('switch');

  test('keeps a crypto state with the switch on and a root only', () {
    for (final (protocol24, root, keeps) in [
      (false, null, false),
      (false, testnetRootJson, false),
      (true, null, false),
      (true, testnetRootJson, true),
    ]) {
      final client = RedPandaIsolateClient(
        seeds: const [],
        protocol24: protocol24,
        testRootJson: root,
        workerEntryPoint: _worker,
      );
      addTearDown(client.dispose);
      expect(client.keepsCryptoState, keeps, reason: '$protocol24 $root');
    }
  });

  test('a policy read late is in effect, also in the next worker', () async {
    final app = _App();
    await app.client.restoreCryptoState(
      const StoredCryptoState(policyUnreadable: true),
    );
    await waitFor(() => app.epochs.length == 1);
    await app.client.restoreCryptoState(
      StoredCryptoState(signedPolicy: switched),
    );
    await waitFor(() => app.epochs.length == 2);
    await app.respawn();
    expect(app.epochs, [1, 2, 2]);
    expect(app.requests, isEmpty);
  });

  test('the worker dies before it asks for the write', () async {
    final app = _App();
    await app.start();
    unawaited(app.offer(switched, die: true));
    await waitFor(() => app.epochs.length == 2);
    expect(app.requests, isEmpty);
    expect(app.epochs, [1, 1]);
  });

  test('the worker dies after asking and nothing is written', () async {
    final app = _App();
    await app.start();
    await app.offer(switched);
    await waitFor(() => app.requests.length == 1);
    await app.respawn();
    expect(app.epochs, [1, 1]);
    expect(app.requests, hasLength(1));
  });

  test('the worker dies during the write, confirmed to the next one', () async {
    final app = _App();
    await app.start();
    await app.offer(switched);
    await waitFor(() => app.requests.length == 1);
    await app.respawn();
    expect(app.epochs, [1, 1]);

    app.client.confirmPolicyPersisted(switched, stored: true);
    await waitFor(() => app.epochs.length == 3);
    expect(app.epochs.last, 2);
    expect(app.requests, hasLength(1));
  });

  test('the confirmation is lost with the worker', () async {
    final app = _App();
    await app.start();
    await app.offer(switched);
    await waitFor(() => app.requests.length == 1);
    final respawned = app.respawn();
    // sent to the worker that is ending
    app.client.confirmPolicyPersisted(switched, stored: true);
    await respawned;
    await waitFor(() => app.epochs.last == 2);
    expect(app.requests, hasLength(1));
  });

  test('the confirmation of an earlier worker answers no other save', () async {
    final app = _App();
    await app.start();
    await app.offer(switched);
    await waitFor(() => app.requests.length == 1);
    await app.respawn();
    final other = vectorPolicy('other-switch');
    await app.offer(other);
    await waitFor(() => app.requests.length == 2);

    // the first write is done, so the second one must not replace it
    app.client.confirmPolicyPersisted(switched, stored: true);
    app.client.confirmPolicyPersisted(other, stored: false);
    await waitFor(() => app.epochs.last == 2);
    await app.respawn();
    expect(app.epochs.last, 2);
    // the stored policy is `switched`: the same bytes ask for no write
    await app.offer(switched);
    await app.offer(vectorPolicy('everything'));
    await waitFor(() => app.requests.length == 3);
    expect(app.requests.last.replaces, switched);
  });
}
