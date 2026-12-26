import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:redpanda_light_client/redpanda_light_client.dart';
import 'package:test/test.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/wait_for.dart';

class FakeSocket extends Fake implements Socket {
  @override
  bool setOption(SocketOption option, bool enabled) => true;

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return StreamController<Uint8List>().stream.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  void add(List<int> data) {}

  @override
  void destroy() {}

  @override
  Future<void> close() async {}
}

void main() {
  group('RedPandaLightClient Backoff', () {
    late RedPandaLightClient client;
    late NodeId nodeId;
    late KeyPair keyPair;
    int connectionAttempts = 0;

    setUp(() async {
      nodeId = NodeId(Uint8List.fromList(List.filled(20, 1)));
      keyPair = await KeyPair.generate();
      connectionAttempts = 0;
    });

    Future<Socket> failingSocketFactory(String host, int port) async {
      connectionAttempts++;
      throw SocketException('Connection rejected');
    }

    test('should apply exponential backoff on repeated failures', () async {
      // The client's clock stands still unless the test moves it, and the
      // connection routine ticks often: only the backoff decides about a dial.
      var clock = DateTime.now();
      const tick = Duration(milliseconds: 50);
      client = RedPandaLightClient(
        selfNodeId: nodeId,
        selfKeys: keyPair,
        seeds: ['127.0.0.1:9000'],
        socketFactory: failingSocketFactory,
        connectionCheckInterval: tick,
        now: () => clock,
      );
      addTearDown(client.disconnect);

      /// Moves the clock and lets several ticks pass.
      Future<void> advance(Duration by) async {
        clock = clock.add(by);
        await Future<void>.delayed(tick * 10);
      }

      Future<void> attempt(int number, String reason) async {
        await waitFor(() => connectionAttempts >= number, description: reason);
        expect(connectionAttempts, number, reason: reason);
      }

      // Start connection routine
      client.connect();

      // Initial check runs immediately
      await attempt(1, 'Should attempt connection immediately');

      // First backoff should be around 2 seconds
      await advance(const Duration(seconds: 1));
      expect(
        connectionAttempts,
        1,
        reason: 'Should wait for backoff before retrying',
      );

      // T=3: past T+2s. Next retry @ T+3 + 4s = T+7s.
      await advance(const Duration(seconds: 2));
      await attempt(2, 'Should retry at T=3s (Attempt 2)');

      // T=6 < T+7. Should skip.
      await advance(const Duration(seconds: 3));
      expect(
        connectionAttempts,
        2,
        reason: 'Should skip retry at T=6s due to backoff to T=7s',
      );

      // T=9 > T+7. Attempt 3.
      await advance(const Duration(seconds: 3));
      await attempt(3, 'Should retry at T=9s (Attempt 3)');
    });
  });
}
