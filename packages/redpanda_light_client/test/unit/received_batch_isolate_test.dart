import 'dart:async';
import 'dart:isolate';

import 'package:redpanda_light_client/src/client/isolate_client.dart';
import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/domain/received_batch.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';
import 'package:redpanda_light_client/src/models/peer_stats.dart';
import 'package:test/test.dart';

/// Reports one batch, and answers an answer with an update naming it.
class _BatchingClient implements RedPandaLightClient {
  late final StreamController<StateUpdate> _updates = StreamController(
    onListen: () => _updates.add(
      const ReceivedBatch(id: 'batch', channelId: 'chat', updates: []),
    ),
  );

  @override
  Stream<StateUpdate> get stateUpdates => _updates.stream;
  @override
  Stream<Never> get connectionStatus => const Stream.empty();
  @override
  Stream<Never> get peerCountStream => const Stream.empty();
  @override
  List<PeerStats> getDebugPeerStats() => const [];
  @override
  Set<String> get activePeerAddresses => const {};
  @override
  Set<String> get connectingPeerAddresses => const {};

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #confirmReceived) {
      _updates.add(
        OwnOhRemovedUpdate(
          ohId: const [],
          channelId: invocation.positionalArguments.first as String,
        ),
      );
    }
    return null;
  }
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
        }) => _BatchingClient(),
  );
}

void main() {
  test('an unanswered batch is handed to a new listener again', () async {
    final client = RedPandaIsolateClient(workerEntryPoint: _worker);
    addTearDown(client.dispose);

    final first = await client.stateUpdates.first.timeout(
      const Duration(seconds: 5),
    );
    expect((first as ReceivedBatch).id, 'batch');
    final again = await client.stateUpdates.first.timeout(
      const Duration(seconds: 5),
    );
    expect((again as ReceivedBatch).id, 'batch');

    final later = <StateUpdate>[];
    final answered = client.stateUpdates.listen(later.add);
    addTearDown(answered.cancel);
    client.confirmReceived('batch');
    final after = await client.stateUpdates
        .where((u) => u is OwnOhRemovedUpdate)
        .first
        .timeout(const Duration(seconds: 5));
    expect((after as OwnOhRemovedUpdate).channelId, 'batch');

    final last = <StateUpdate>[];
    final sub = client.stateUpdates.listen(last.add);
    addTearDown(sub.cancel);
    await pumpEventQueue();
    expect(last, isEmpty);
  });
}
