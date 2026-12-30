import 'dart:async';
import 'dart:isolate';

import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/isolate_client.dart';
import 'package:redpanda_light_client/src/client/isolate_protocol.dart';
import 'package:redpanda_light_client/src/logging/logger.dart';

import '../helpers/wait_for.dart';

/// Never confirms a removal; dies of one for the channel `crash`.
void _worker(SendPort mainSendPort) {
  final receivePort = ReceivePort();
  mainSendPort.send(receivePort.sendPort);
  receivePort.listen((message) {
    mainSendPort.send(EventLog('cmd:${message.runtimeType}'));
    if (message is CmdRemoveChannel && message.channelId == 'crash') {
      throw StateError('simulated worker crash');
    }
  });
}

void main() {
  final logs = <String>[];
  late void Function(String, LogLevel) previousSink;

  setUp(() {
    logs.clear();
    previousSink = RpLog.sink;
    RpLog.sink = (message, level) => logs.add(message);
  });
  tearDown(() => RpLog.sink = previousSink);

  RedPandaIsolateClient start({Duration? timeout}) {
    final client = RedPandaIsolateClient(
      seeds: const [],
      workerEntryPoint: _worker,
      removalTimeout: timeout ?? const Duration(minutes: 1),
    );
    addTearDown(client.dispose);
    return client;
  }

  Future<void> ready() => waitFor(
    () => logs.any((l) => l.contains('cmd:CmdInit')),
    timeout: const Duration(seconds: 20),
    message: () => 'no worker: $logs',
  );

  test('without a worker a removal is done at once', () async {
    await start().removeChannel('c').timeout(const Duration(seconds: 1));
  });

  test('a removal ends when its worker dies', () async {
    final client = start();
    await ready();
    await client.removeChannel('crash').timeout(const Duration(seconds: 20));
  });

  test('a worker which does not answer is a timeout', () async {
    final client = start(timeout: const Duration(milliseconds: 200));
    await ready();
    await expectLater(
      client.removeChannel('c'),
      throwsA(isA<TimeoutException>()),
    );
  });
}
