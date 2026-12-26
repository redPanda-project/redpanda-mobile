import 'dart:isolate';

import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/isolate_client.dart';
import 'package:redpanda_light_client/src/client/isolate_protocol.dart';
import 'package:redpanda_light_client/src/crypto/oh_keypair.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:redpanda_light_client/src/logging/logger.dart';

import '../helpers/wait_for.dart';

/// Answers a registration at once, or, for `late`, only after the group was
/// unregistered. Logs restored mailboxes and crashes on [CmdDisconnect].
void _worker(SendPort mainSendPort) {
  final receivePort = ReceivePort();
  mainSendPort.send(receivePort.sendPort);
  CmdRegisterOutboundHandle? late;
  void answer(CmdRegisterOutboundHandle cmd) => mainSendPort.send(
    EventOhRegistered(
      requestId: cmd.requestId,
      ohId: List.filled(20, cmd.requestId),
      privateKeyBytes: List.filled(32, 1),
      expiresAtMs: 1,
      channelId: cmd.channelId,
      serverEndpoint: 'node:1',
    ),
  );
  receivePort.listen((message) {
    mainSendPort.send(EventLog('cmd:${message.runtimeType}'));
    if (message is CmdRestoreOutboundHandle) {
      mainSendPort.send(EventLog('restored:${message.channelId}'));
    }
    if (message is CmdRegisterOutboundHandle) {
      if (message.channelId == 'late') {
        late = message;
      } else {
        answer(message);
      }
    }
    if (message is CmdUnregisterGroup && late != null) answer(late!);
    if (message is CmdDisconnect) throw StateError('simulated worker crash');
  });
}

/// T250: what the isolate client hands to a new worker after a group was left.
void main() {
  final logs = <String>[];
  late LogLevel previousLevel;
  late void Function(String, LogLevel) previousSink;
  late RedPandaIsolateClient client;

  setUp(() {
    logs.clear();
    previousLevel = RpLog.minLevel;
    previousSink = RpLog.sink;
    RpLog.minLevel = LogLevel.debug;
    RpLog.sink = (message, level) => logs.add(message);
    client = RedPandaIsolateClient(seeds: const [], workerEntryPoint: _worker);
  });

  tearDown(() async {
    client.dispose();
    RpLog.minLevel = previousLevel;
    RpLog.sink = previousSink;
  });

  Future<void> logged(String needle, [int count = 1]) => waitFor(
    () => logs.where((l) => l.contains(needle)).length >= count,
    timeout: const Duration(seconds: 20),
    message: () => 'no $count x "$needle" in $logs',
  );

  void register(String groupId) => client.registerGroup(
    GroupRegistration(
      groupId: groupId,
      label: 'T250',
      isAdmin: false,
      myMemberIdHex: 'aa',
      mySignSeed: const [],
      myX25519Priv: const [],
      keyEpoch: 1,
      members: const [],
    ),
  );

  /// Crashes the worker and returns the mailboxes the next one is given.
  Future<List<String>> replayed() async {
    logs.clear();
    await client.disconnect();
    await logged('cmd:CmdInit');
    // A command sent now arrives after the replay.
    await client.ensureOhRedundancy('done');
    await logged('cmd:CmdEnsureOhRedundancy');
    return [
      for (final line in logs)
        if (line.contains('restored:')) line.split('restored:').last,
    ];
  }

  test('a mailbox registered for a group is replayed, one answered after '
      'leaving is not', () async {
    await client.connect();
    register('kept');
    register('late');
    await client.registerOutboundHandle(channelId: 'kept');
    final late = client.registerOutboundHandle(channelId: 'late');

    // Both registrations have reached the worker.
    await logged('cmd:CmdRegisterOutboundHandle', 2);
    client.unregisterGroup('late');
    await late;

    expect(await replayed(), ['kept']);
  });

  test('a restore overtaken by leaving is not passed on', () async {
    register('g');
    final restore = client.restoreOutboundHandle(
      OHRegistration(
        ohId: List.filled(20, 1),
        keypair: await OHKeypair.generate(),
        expiresAtMs: 1,
        channelId: 'g',
        serverEndpoint: 'node:1',
      ),
    );
    client.unregisterGroup('g');
    await client.connect();
    await restore;
    await logged('cmd:CmdConnect');

    expect(logs.where((l) => l.contains('restored:')), isEmpty);
    expect(await replayed(), isEmpty);
  });
}
