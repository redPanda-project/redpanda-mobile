import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:redpanda_light_client/src/client/isolate_client.dart';
import 'package:redpanda_light_client/src/client/isolate_protocol.dart';
import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/logging/logger.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import 'package:test/test.dart';

import '../helpers/memory_crypto_store.dart';
import '../helpers/policy_vectors.dart';
import '../helpers/protocol24_env.dart';
import '../helpers/wait_for.dart';

/// A real client that ends its worker on [disconnect].
class _ExitingClient extends RedPandaLightClient {
  _ExitingClient({
    required super.selfNodeId,
    required super.selfKeys,
    super.seeds,
    super.protocol24,
    super.testRootJson,
  });

  @override
  Future<void> disconnect() async => Isolate.exit();
}

/// The real worker command loop; reports the switch of every client it builds.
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
        }) {
          final client = _ExitingClient(
            selfNodeId: selfNodeId,
            selfKeys: selfKeys,
            seeds: seeds,
            protocol24: protocol24,
            testRootJson: testRootJson,
          );
          mainSendPort.send(
            EventLog('built ${client.protocol24} ${client.testRootJson}'),
          );
          return client;
        },
  );
}

/// Runs a worker for [client], ends it once and returns what both built.
Future<List<String>> _built(
  RedPandaIsolateClient Function(void Function(SendPort)) client,
) async {
  final built = <String>[];
  final previousSink = RpLog.sink;
  RpLog.sink = (message, level) {
    final at = message.indexOf('built ');
    if (at >= 0) built.add(message.substring(at));
  };
  final isolateClient = client(_worker);
  try {
    await waitFor(() => built.length == 1);
    await isolateClient.disconnect();
    await waitFor(() => built.length == 2);
  } finally {
    isolateClient.dispose();
    RpLog.sink = previousSink;
  }
  return built;
}

void main() {
  test('the switch is off by default, also in a respawned worker', () async {
    final built = await _built(
      (worker) =>
          RedPandaIsolateClient(seeds: const [], workerEntryPoint: worker),
    );
    expect(built, ['built false null', 'built false null']);
  });

  test('the switch and the test root reach every worker', () async {
    final built = await _built(
      (worker) => RedPandaIsolateClient(
        seeds: const [],
        protocol24: true,
        testRootJson: testnetRootJson,
        workerEntryPoint: worker,
      ),
    );
    final line = 'built true $testnetRootJson';
    expect(built, [line, line]);
  });

  test('a client is built with the switch off', () async {
    final keys = await KeyPair.generate();
    final client = RedPandaLightClient(
      selfNodeId: NodeId.fromPublicKey(keys),
      selfKeys: keys,
      seeds: const [],
    );
    expect(client.protocol24, isFalse);
    expect(client.testRootJson, isNull);
  });

  test('the switch reaches the peers a client builds', () async {
    final keys = await KeyPair.generate();
    for (final on in [false, true]) {
      final client = RedPandaLightClient(
        selfNodeId: NodeId.fromPublicKey(keys),
        selfKeys: keys,
        seeds: const [],
        protocol24: on,
        testRootJson: testnetRootJson,
        socketFactory: (host, port) => Completer<Socket>().future,
      );
      await useMemoryCryptoStore(client);
      await client.addPeer('127.0.0.1:1');
      await waitFor(() => client.peerForTesting('127.0.0.1:1') != null);
      expect(client.peerForTesting('127.0.0.1:1')!.protocol24, on);
      await client.disconnect();
    }
  });

  group('Protocol24Env', () {
    test('is off and adds nothing without the variables', () {
      final env = Protocol24Env(const {'PATH': '/bin'});
      expect(env.protocol24, isFalse);
      expect(env.testRootJson, isNull);
      expect(env.nodeEnvironment(const {'PATH': '/bin'}), isEmpty);
    });

    test('RP_PROTOCOL24 switches the nodes on in their spelling', () {
      for (final value in ['1', 'true', ' TRUE ']) {
        final env = Protocol24Env({'RP_PROTOCOL24': value});
        expect(env.protocol24, isTrue, reason: value);
        expect(env.nodeEnvironment(const {}), {'REDPANDA_PROTOCOL24': 'true'});
      }
      for (final value in ['', '0', 'false']) {
        expect(
          Protocol24Env({'RP_PROTOCOL24': value}).protocol24,
          isFalse,
          reason: value,
        );
      }
    });

    test('an unknown RP_PROTOCOL24 is refused, not read as off', () {
      for (final value in ['on', 'yes', 'ture', '2']) {
        expect(
          () => Protocol24Env({'RP_PROTOCOL24': value}),
          throwsArgumentError,
          reason: value,
        );
      }
    });

    test('RP_TEST_ROOT: absolute path to the nodes, content to clients', () {
      final dir = Directory.systemTemp.createTempSync('rp_test_root');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/root.json')..writeAsStringSync('{"a":1}');
      final env = Protocol24Env({'RP_TEST_ROOT': file.path});
      expect(env.testRootJson, '{"a":1}');
      expect(env.nodeEnvironment(const {}), {'REDPANDA_TEST_ROOT': file.path});
      expect(
        Protocol24Env(const {'RP_TEST_ROOT': 'root.json'}).testRootPath,
        File('root.json').absolute.path,
      );
    });

    test('the switch of a run without a root is refused', () {
      final on = Protocol24Env(const {'RP_PROTOCOL24': 'true'});
      expect(
        on.checkRoot,
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('RP_TEST_ROOT'),
          ),
        ),
      );
      // a launch that says itself what it wants
      on.checkRoot(protocol24: true);
      on.checkRoot(protocol24: false);
      on.checkRoot(testRootJson: '{}');
      Protocol24Env(const {
        'RP_PROTOCOL24': 'true',
        'RP_TEST_ROOT': 'root.json',
      }).checkRoot();
      Protocol24Env(const {}).checkRoot();
    });

    test('node variables set from outside do not switch the nodes alone', () {
      expect(
        Protocol24Env(const {}).nodeEnvironment(const {
          'REDPANDA_PROTOCOL24': 'true',
          'REDPANDA_TEST_ROOT': '/x',
        }),
        {'REDPANDA_PROTOCOL24': 'false', 'REDPANDA_TEST_ROOT': ''},
      );
    });
  });
}
