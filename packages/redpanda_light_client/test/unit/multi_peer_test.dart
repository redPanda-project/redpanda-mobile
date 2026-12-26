import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:test/test.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/wait_for.dart';

// Mock Socket
class MockSocket implements Socket {
  final StreamController<Uint8List> _controller = StreamController<Uint8List>();
  final List<int> sentData = [];
  bool isClosed = false;

  @override
  Future<void> get done => Completer<void>().future;

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return _controller.stream.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  void add(List<int> data) {
    sentData.addAll(data);
  }

  @override
  void destroy() {
    isClosed = true;
    _controller.close();
  }

  @override
  Future<void> close() async {
    isClosed = true;
    _controller.close();
  }

  @override
  bool setOption(SocketOption option, bool enabled) {
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const tick = Duration(milliseconds: 300);

  group('Multi-Peer Connection Routine', () {
    late RedPandaLightClient client;
    final List<String> connectionAttempts = [];

    Future<Socket> mockSocketFactory(String host, int port) async {
      connectionAttempts.add('$host:$port');
      return MockSocket();
    }

    setUp(() async {
      connectionAttempts.clear();
      final keys = await KeyPair.generate();
      client = RedPandaLightClient(
        selfNodeId: NodeId.fromPublicKey(keys),
        selfKeys: keys,
        seeds: ['localhost:1001', 'localhost:1002'],
        socketFactory:
            mockSocketFactory, // Does not exist yet, will fail compilation
        connectionCheckInterval: tick,
      );
    });

    // Test 1: Connects to all seeds on startup
    test('Connects to all seeds initially', () async {
      // Its own list: the client of setUp dials the same seeds. No tick comes
      // within the test, so only an immediate connection check can dial them.
      final dialled = <String>[];
      client = RedPandaLightClient(
        selfNodeId: NodeId.fromPublicKey(await KeyPair.generate()),
        selfKeys: await KeyPair.generate(),
        seeds: ['localhost:1001', 'localhost:1002'],
        socketFactory: (h, p) async {
          dialled.add('$h:$p');
          return MockSocket();
        },
        connectionCheckInterval: const Duration(minutes: 1),
      );
      addTearDown(client.disconnect);

      await client.connect();
      // Allow async loop to trigger
      await waitFor(
        () =>
            dialled.contains('localhost:1001') &&
            dialled.contains('localhost:1002'),
        description: 'the dials of both seeds',
      );

      expect(dialled, contains('localhost:1001'));
      expect(dialled, contains('localhost:1002'));
      expect(dialled.length, greaterThanOrEqualTo(2));
    });

    // Test 2: Periodically retries FAILED connections
    test('Periodically retries FAILED connections', () async {
      // Create client that fails connections initially
      int callCount = 0;
      // Its own list: the client of setUp dials the same address.
      final retried = <String>[];
      client = RedPandaLightClient(
        selfNodeId: NodeId.fromPublicKey(await KeyPair.generate()),
        selfKeys: await KeyPair.generate(),
        seeds: ['localhost:1001'],
        socketFactory: (h, p) async {
          callCount++;
          if (callCount == 1) {
            throw "Connection Refused";
          }
          retried.add('$h:$p');
          return MockSocket();
        },
        connectionCheckInterval: tick,
      );
      addTearDown(client.disconnect);

      await client.connect();
      expect(retried, isEmpty);

      // Wait for the routine: the first tick after the retry backoff (2 s).
      await waitFor(() => retried.isNotEmpty, description: 'the retry');

      expect(retried, contains('localhost:1001'));
    });

    // Test 3: Connects to new peers added to list
    test('Connects to new peers added to list', () async {
      // Re-init client to avoid leaks from previous tests if setup not perfect
      // But we use setUp, so 'client' is fresh, BUT we need custom factory for above test.
      // Setup provides default client. We can just use it.
      await client.connect();
      await Future.delayed(Duration(milliseconds: 100)); // First run

      connectionAttempts.clear();

      // Add new peer
      await client.addPeer('localhost:1003');

      // Wait for the next tick
      await waitFor(
        () => connectionAttempts.contains('localhost:1003'),
        description: 'the dial of the new peer',
      );

      expect(connectionAttempts, contains('localhost:1003'));
    });
  });
}
