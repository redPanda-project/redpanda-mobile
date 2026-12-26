import 'dart:async';
import 'dart:io';

import 'package:redpanda_light_client/redpanda_light_client.dart';
import 'package:test/test.dart';

import '../helpers/wait_for.dart';

/// T89(b): a client that fails to connect used to say nothing at all.
///
/// Everything the connection routine logs about a dial goes through
/// [RpLog.debug], which is suppressed by default and which the isolate worker
/// never forwards to the app — so when the emulator gate died with `client
/// never connected to the node` there was no way to tell "never dialled" from
/// "dialled and got nowhere". The connection check now emits one aggregate,
/// address-free info line while the client is not connected, throttled to 15 s
/// so it cannot flood a long outage (the check itself runs every 3 s).
void main() {
  late List<String> lines;
  late void Function(String, LogLevel) originalSink;

  setUp(() {
    lines = [];
    originalSink = RpLog.sink;
    RpLog.sink = (message, level) {
      if (level == LogLevel.info) lines.add(message);
    };
  });

  tearDown(() => RpLog.sink = originalSink);

  const tick = Duration(milliseconds: 100);

  Future<RedPandaLightClient> deadClient({DateTime Function()? now}) async {
    final keys = await KeyPair.generate();
    return RedPandaLightClient(
      selfNodeId: NodeId.fromPublicKey(keys),
      selfKeys: keys,
      seeds: const [],
      // Every dial fails immediately: the client stays disconnected and keeps
      // re-running the check, which is the situation the line exists for.
      socketFactory: (host, port) async =>
          throw const SocketException('refused'),
      // Without a clock of its own no tick comes within the test: only an
      // immediate connection check can report.
      connectionCheckInterval: now == null ? const Duration(minutes: 1) : tick,
      now: now,
    );
  }

  test('an unconnected client reports its connectivity state', () async {
    final client = await deadClient();
    addTearDown(client.disconnect);
    await client.addPeer('127.0.0.1:5301');
    await client.connect();
    await waitFor(
      () => lines.any((l) => l.contains('still ')),
      description: 'a connectivity report',
    );

    final reports = lines.where((l) => l.contains('still ')).toList();
    expect(reports, isNotEmpty, reason: 'expected a connectivity report');
    // Counts only — an address in this line would put it on the wrong side of
    // the info/debug privacy boundary.
    expect(reports.first, matches(RegExp('still (disconnected|connecting)')));
    expect(reports.first, contains('known=1'));
    expect(reports.first, contains('verified=0'));
    expect(reports.first, isNot(contains('127.0.0.1')));
  });

  test('the report is throttled to one line per 15 s', () async {
    // The client's clock stands still unless the test moves it.
    var clock = DateTime.now();
    final client = await deadClient(now: () => clock);
    addTearDown(client.disconnect);
    await client.addPeer('127.0.0.1:5302');
    await client.connect();
    Iterable<String> reports() => lines.where((l) => l.contains('still '));
    await waitFor(() => reports().isNotEmpty, description: 'the first report');

    // 13 s later, over several connection checks: still inside one window.
    clock = clock.add(const Duration(seconds: 13));
    await Future<void>.delayed(tick * 5);
    expect(reports(), hasLength(1));

    // Past the window the checks do report again.
    clock = clock.add(const Duration(seconds: 3));
    await waitFor(() => reports().length == 2, description: 'the next report');
  });
}
