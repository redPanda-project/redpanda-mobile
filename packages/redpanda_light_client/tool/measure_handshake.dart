/// Times the set-up of protocol-24 connections to a running node, from the
/// TCP dial to the first traffic frame, with its key bundle unknown (cold) and
/// known (warm), and the part of it the client computes.
///
/// ```
/// dart compile exe tool/measure_handshake.dart -o measure_handshake
/// ./measure_handshake 127.0.0.1 59558 policy-root.json [50]
/// ```
///
/// The root file is the one the node runs with, so the suite is the one its
/// baseline prefers.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/identity/identity.dart';
import 'package:redpanda_light_client/src/crypto/policy/policy.dart';
import 'package:redpanda_light_client/src/network/v24/handshake.dart';
import 'package:redpanda_light_client/src/network/v24/link24.dart';

/// Nothing has to outlive a run.
class _Store implements PolicyStore {
  Uint8List? _bytes;

  @override
  Future<Uint8List?> load() async => _bytes;

  @override
  Future<void> save(Uint8List signedPolicy) async => _bytes = signedPolicy;
}

typedef _Sample = ({double total, double computed, String suite});

Future<_Sample> _connect(
  String host,
  int port,
  PolicyService policy,
  BundleVerifier bundles,
) async {
  final total = Stopwatch()..start();
  final computed = Stopwatch();
  final socket = await Socket.connect(host, port);
  socket.setOption(SocketOption.tcpNoDelay, true);
  // a failed write shows as the end of the link
  socket.done.ignore();
  final connected = Completer<String>();
  computed.start();
  final link = Link24(
    environment: HandshakeEnvironment(
      registry: crypto.registry,
      currentPolicy: () => policy.current,
      acceptPolicy: policy.accept,
      bundles: bundles,
      random: crypto.random,
    ),
    write: (Uint8List frame) {
      // the hello is built
      computed.stop();
      socket.add(frame);
      return socket.flush();
    },
    onConnected: (channel) {
      total.stop();
      connected.complete(channel.suiteName);
    },
    onCommand: (_, _) {},
    onLatency: (_) {},
    onClosed: (reason) => connected.completeError(StateError(reason)),
    now: DateTime.now,
  )..start();
  late final StreamSubscription<Uint8List> reading;
  reading = socket.listen((data) {
    reading.pause();
    computed.start();
    link.receive(data).whenComplete(() {
      computed.stop();
      reading.resume();
    });
  });
  try {
    final suite = await connected.future.timeout(const Duration(seconds: 30));
    return (
      total: total.elapsedMicroseconds / 1000,
      computed: computed.elapsedMicroseconds / 1000,
      suite: suite,
    );
  } finally {
    link.dispose();
    await reading.cancel();
    socket.destroy();
  }
}

String _line(String name, List<double> values) {
  final sorted = [...values]..sort();
  String at(double part) =>
      sorted[(part * (sorted.length - 1)).round()].toStringAsFixed(1);
  return '$name median ${at(0.5)} ms, p95 ${at(0.95)} ms';
}

const pause = Duration(milliseconds: 600);

Future<void> main(List<String> args) async {
  if (args.length < 3) {
    stderr.writeln(
      'usage: measure_handshake host port policy-root.json [runs]',
    );
    exit(64);
  }
  final host = args[0];
  final port = int.parse(args[1]);
  final root = parsePolicyRoot(
    crypto.registry,
    File(args[2]).readAsStringSync(),
  );
  final runs = args.length > 3 ? int.parse(args[3]) : 50;
  final policy = await PolicyService.create(crypto.registry, root, _Store());
  BundleVerifier verifier() => BundleVerifier(
    registry: crypto.registry,
    unixSeconds: () => DateTime.now().millisecondsSinceEpoch ~/ 1000,
    acceptsSigSet: (ids) => policy.current.acceptsSigSet(ids),
  );

  final known = verifier();
  // once unmeasured, so that the bundle is known
  await _connect(host, port, policy, known);
  for (final cold in [true, false]) {
    final samples = <_Sample>[];
    for (var i = 0; i < runs; i++) {
      // a node takes two connections a second from one address
      await Future<void>.delayed(pause);
      samples.add(
        await _connect(host, port, policy, cold ? verifier() : known),
      );
    }
    final name = '${samples.first.suite} ${cold ? 'cold' : 'warm'} (n=$runs)';
    print(_line('$name set-up: ', [for (final s in samples) s.total]));
    print(_line('$name computed:', [for (final s in samples) s.computed]));
  }
  exit(0);
}
