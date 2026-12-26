import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:test/test.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/wait_for.dart';

// Mock Socket
class MockSocket implements Socket {
  final StreamController<Uint8List> _controller = StreamController<Uint8List>();

  @override
  Future<void> get done => Completer<void>().future;
  bool isClosed = false;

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
  void add(List<int> data) {}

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

  group('Peer Deduplication', () {
    late RedPandaLightClient client;
    final List<String> connectionAttempts = [];

    // Configurable factory behavior
    Future<Socket> Function(String, int)? customFactory;

    Future<Socket> mockSocketFactory(String host, int port) async {
      if (customFactory != null) {
        return customFactory!(host, port);
      }
      connectionAttempts.add('$host:$port');
      return MockSocket();
    }

    setUp(() {
      connectionAttempts.clear();
      customFactory = null;
    });

    // Test: Adding duplicate IP (localhost vs 127.0.0.1) should not trigger new connection
    test(
      'Does not connect to same peer twice via alias (localhost/127.0.0.1)',
      () async {
        final keys = await KeyPair.generate();
        client = RedPandaLightClient(
          selfNodeId: NodeId.fromPublicKey(keys),
          selfKeys: keys,
          seeds: ['localhost:5000'], // Start with localhost
          socketFactory: mockSocketFactory,
          connectionCheckInterval: tick,
        );
        addTearDown(client.disconnect);

        await client.connect();

        // Allow initial connection (async seed loading needs time + timer tick)
        await waitFor(
          () => connectionAttempts.contains('localhost:5000'),
          description: 'the first dial',
        );
        expect(connectionAttempts, contains('localhost:5000'));
        connectionAttempts.length;

        // Add alias
        await client.addPeer('127.0.0.1:5000');

        // Several ticks of the connection routine: without alias detection the
        // client would dial 127.0.0.1 although localhost is already connected.
        await Future.delayed(tick * 3.5);

        expect(
          connectionAttempts,
          isNot(contains('127.0.0.1:5000')),
          reason:
              "Should not connect to 127.0.0.1 if localhost is already connected",
        );
      },
    );
  });
}
