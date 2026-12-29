import 'dart:io';
import 'dart:async';
import 'dart:convert';
import 'package:path/path.dart' as p;

import '../helpers/protocol24_env.dart';
import '../helpers/wait_for.dart';

/// Environment variable that lets a CI run continue without the backend JAR.
/// Deliberate exceptions only — see [e2eJarAvailable].
const String kAllowMissingJarEnv = 'E2E_ALLOW_MISSING_JAR';

/// Whether the backend JAR the e2e suites need is present.
///
/// Every e2e suite asks this exactly once and passes the result to the
/// `skip:` argument of its tests — a missing JAR skips the suite instead of
/// failing it, which is what a developer without a built backend wants.
///
/// In CI that same skip is a trap (TD033): the workflow downloads the JAR
/// from redpandaj's `latest` release. When that step was `continue-on-error`,
/// a gap in the release — or any download hiccup — left no JAR behind, every
/// e2e test skipped, and the run went green with ZERO e2e coverage. That
/// happened for real on 2026-08-09 (PR #90: ~3 min instead of ~17). A green
/// run that tested nothing is worse than a red one, so in CI this fails
/// closed and throws instead of returning `false`.
///
/// CI is detected via `CI` / `GITHUB_ACTIONS`, both of which GitHub Actions
/// always sets. Set [kAllowMissingJarEnv] to `1`/`true` to opt out and get
/// the local skip behaviour back.
bool e2eJarAvailable() {
  if (RedPandaNodeLauncher.locateJar() != null) return true;

  final ciSignal = _ciSignal();
  if (ciSignal == null || _missingJarAllowed) return false;

  throw StateError(
    'E2E backend JAR is missing in CI — refusing to skip the e2e suites.\n'
    'Expected: <repo>/references/redPandaj/target/redpanda.jar '
    '(or <repo>/redpandaj/target/redpanda.jar), non-empty.\n'
    'In CI the JAR comes from the "Download RedPanda JAR (Backend)" step '
    '(gh release download latest --repo redPanda-project/redpandaj), which '
    'fails the job when it gets no JAR. Skipping here would produce a green '
    'run with zero e2e coverage (TD033), so the suite fails instead.\n'
    'Fix the release/download; set $kAllowMissingJarEnv=1 only to allow the '
    'skip on purpose.\n'
    'CI was detected via $ciSignal — if that is wrong, this is a local shell '
    'exporting a CI variable, and the same opt-out applies.',
  );
}

/// The environment variable that identifies this run as CI, or `null` when it
/// is not one.
///
/// GitHub Actions sets CI=true and GITHUB_ACTIONS=true on every runner;
/// GITHUB_RUN_ID is a presence-only backstop in case a runner image or an
/// `env:` override drops the boolean ones. The name is reported in the failure
/// message so a false positive (a dev shell that exports `CI`) is obvious
/// rather than mysterious.
String? _ciSignal() {
  for (final name in const ['CI', 'GITHUB_ACTIONS']) {
    if (_envFlag(name)) return '$name=${Platform.environment[name]}';
  }
  if (Platform.environment.containsKey('GITHUB_RUN_ID')) return 'GITHUB_RUN_ID';
  return null;
}

bool get _missingJarAllowed => _envFlag(kAllowMissingJarEnv);

bool _envFlag(String name) {
  final value = Platform.environment[name]?.trim().toLowerCase();
  return value == 'true' || value == '1';
}

/// Waits until every pair of [nodes] has completed a handshake (either side
/// may have dialed, see [RedPandaNodeLauncher.connectedPorts]), so garlic
/// hops between them are direct links (T214).
///
/// Most suites seed each relay with the entry and the relays started before it,
/// so one side of every pair dials, at boot (see [startNodes]). Only the MS06
/// E2E seeds the relays with the entry alone: there they learn each other from
/// the entry's peer list (redpandaj `RequestPeerListJob`: once at boot, then
/// every 30 s). Either way a client can know the relays as hop candidates
/// before they are connected to each other. Until then a relay without a direct
/// link to the next relay depends on redpandaj `OhForwarder.selectNextPeer`:
/// weighted graph routing over its node graph, else a greedy XOR step that must
/// make strict progress, else the packet is dropped. That such drops on unmeshed
/// relay pairs caused the MS06/T45 failures is inferred from the failure rates
/// before and after this wait, not shown by a node log.
///
/// The default [timeout] of 60 s is two peer-list cycles; the mesh normally
/// completes within one cycle after the last node booted. A mesh timeout is a
/// real defect (node peering broken), not load.
///
/// Limitation: [RedPandaNodeLauncher.connectedPorts] only records handshakes,
/// so a link that dropped again after its log line still counts as linked.
Future<void> waitForNodeMesh(
  List<RedPandaNodeLauncher> nodes, {
  Duration timeout = const Duration(seconds: 60),
}) async {
  final pairs = [
    for (var i = 0; i < nodes.length; i++)
      for (var j = i + 1; j < nodes.length; j++) (nodes[i], nodes[j]),
  ];
  bool linked((RedPandaNodeLauncher, RedPandaNodeLauncher) pair) =>
      pair.$1.connectedPorts.contains(pair.$2.port) ||
      pair.$2.connectedPorts.contains(pair.$1.port);
  final elapsed = Stopwatch()..start();
  await waitFor(
    () => pairs.every(linked),
    timeout: timeout,
    interval: const Duration(milliseconds: 500),
    message: () =>
        'nodes not meshed after $timeout, missing links: '
        '${pairs.where((p) => !linked(p)).map((p) => '${p.$1.port}-${p.$2.port}').join(', ')}',
  );
  print('waitForNodeMesh: meshed after ${elapsed.elapsed.inMilliseconds} ms');
}

final RegExp _connectedLine = RegExp(
  r'Connected successfully to \S*:(\d+) \(KadId',
);

/// The same on protocol 24 (`LinkV24`). A light client has no fingerprint.
final RegExp _linked24Line = RegExp(
  r'protocol 24 link established with \S*:(\d+), fingerprint (?!none\b)',
);

/// Parses node stdout for redpandaj's lines of a new link, `ConnectionHandler`'s
/// `Connected successfully to <ip>:<port> (KadId: <id>)` and on protocol 24
/// `protocol 24 link established with <ip>:<port>, fingerprint <hex>, ...`.
/// [carry] is the unterminated tail of the previous chunk; returns the ports of
/// the complete lines (greedy host, so IPv6 literals work) and the new tail
/// (dropped beyond 4096 chars). Light clients are skipped (port 0, or no
/// fingerprint), and so is a port no test node can have: the side that accepted
/// may name the ephemeral port of the other one.
({List<int> ports, String carry}) scanConnectedPorts(
  String carry,
  String chunk,
) {
  final text = carry + chunk;
  final lastNewline = text.lastIndexOf('\n');
  var rest = lastNewline < 0 ? text : text.substring(lastNewline + 1);
  if (rest.length > 4096) rest = '';
  if (lastNewline < 0) return (ports: const [], carry: rest);
  final complete = text.substring(0, lastNewline);
  final ports = [
    for (final line in [_connectedLine, _linked24Line])
      for (final m in line.allMatches(complete)) int.parse(m.group(1)!),
  ];
  return (
    ports: ports
        .where((p) => p != 0 && p <= RedPandaNodeLauncher.maxNodePort)
        .toList(),
    carry: rest,
  );
}

/// Follows the output of a protocol-24 node up to its first key bundle. A node
/// that creates its identity is ready before the bundle exists, and closes
/// every link until it does. A node that starts with a stored identity loads
/// its bundle and logs nothing about it, so nothing is waited for then.
class KeyBundleWatch {
  static const String _newIdentityLine = 'a new identity will be created';
  static const String _bundleLine = 'new key bundle:';

  static final RegExp _fingerprintOf = RegExp(
    r'new key bundle: fingerprint ([0-9a-f]+)',
  );

  /// The start of the node's fingerprint, in hex, as the bundle line names it.
  String? fingerprint;

  bool _newIdentity = false;
  final Completer<void> _bundle = Completer<void>();

  void line(String line) {
    if (line.contains(_newIdentityLine)) _newIdentity = true;
    fingerprint = _fingerprintOf.firstMatch(line)?.group(1) ?? fingerprint;
    if (line.contains(_bundleLine) && !_bundle.isCompleted) _bundle.complete();
  }

  /// Whether the node is still to log the bundle of its new identity.
  bool get outstanding => _newIdentity && !_bundle.isCompleted;

  /// Completes with the first bundle the node logs.
  Future<void> get logged => _bundle.future;
}

/// Starts [nodes] one after the other, in list order. If a start fails, every
/// node is stopped and the failure is thrown.
///
/// One at a time although it costs about a second per node: a suite seeds each
/// node only with the nodes before it, so of every pair exactly one side dials
/// and [waitForNodeMesh] sees each link once.
Future<void> startNodes(List<RedPandaNodeLauncher> nodes) async {
  try {
    for (final node in nodes) {
      await node.start();
    }
  } catch (_) {
    try {
      await stopNodes(nodes);
    } catch (e) {
      print('Stopping the nodes after a failed start failed too: $e');
    }
    rethrow;
  }
}

/// Stops [nodes] at once. Every node is stopped even if stopping one of them
/// throws; the first error is thrown afterwards.
Future<void> stopNodes(Iterable<RedPandaNodeLauncher> nodes) async {
  await Future.wait([for (final node in nodes) node.stop()]);
}

/// The line redpandaj's `ListenConsole` prints once it finds its stdin closed.
/// The node starts that thread after everything else: port bound, identity and
/// stores loaded, listeners set and permanent jobs started.
const String _readyLine = 'stdin closed, disabling interactive console';

/// The line redpandaj's `OwnIdentityStartup` logs before the ready line when
/// the node runs with protocol 24 on. A JAR without the switch ignores the
/// variable without a word.
const String _switchOnLine = 'protocol 24 switch on:';

/// [RedPandaNodeLauncher.start] was to start a node with protocol 24 on a JAR
/// that does not know the switch.
class Protocol24Unsupported implements Exception {
  final String jar;

  Protocol24Unsupported(this.jar);

  @override
  String toString() =>
      'Protocol24Unsupported: $jar did not log "$_switchOnLine" although '
      'protocol 24 is on';
}

/// Environment variable that lets a CI run skip the protocol-24 suites for a
/// JAR that is known to be older than the switch.
const String kAllowOldJarEnv = 'E2E_ALLOW_OLD_JAR';

/// Whether a suite may skip for an older JAR: not in CI unless
/// [kAllowOldJarEnv] says it is meant to be one.
bool get oldJarMayBeSkipped => _ciSignal() == null || _envFlag(kAllowOldJarEnv);

/// Why the protocol-24 suites are skipped, or null if the JAR speaks it: a
/// node is started once to find out. In CI an older JAR is an error, unless
/// [kAllowOldJarEnv] says it is meant to be one.
Future<String?> protocol24Skip({
  required int port,
  required String testRootJson,
}) async {
  final probe = RedPandaNodeLauncher(
    port: port,
    protocol24: true,
    testRootJson: testRootJson,
  );
  try {
    await probe.start();
    return null;
  } on Protocol24Unsupported catch (e) {
    if (!oldJarMayBeSkipped) rethrow;
    return '$e';
  } finally {
    await probe.stop();
  }
}

/// How long [RedPandaNodeLauncher.start] waits for a node to be ready.
const Duration _startTimeout = Duration(seconds: 60);

/// Lines of node output quoted when a start fails.
const int _quotedLines = 30;

class _LineSink implements Sink<String> {
  _LineSink(this.onLine);

  final void Function(String line) onLine;

  @override
  void add(String line) => onLine(line);

  @override
  void close() {}
}

/// Turns the bytes of one output stream into calls of [onLine].
Sink<List<int>> _lines(void Function(String line) onLine) =>
    const Utf8Decoder(allowMalformed: true).startChunkedConversion(
      const LineSplitter().startChunkedConversion(_LineSink(onLine)),
    );

class RedPandaNodeLauncher {
  Process? _process;
  final int port;
  final List<String> seeds;
  final String _workingDir;

  // Node stdout/stderr are piped to the test console. The subscriptions are
  // cancelled on stop(): a leaked subscription keeps the child's stdio pipes
  // attached, which prevents the dart test runner process from exiting even
  // after all tests finished — the classic "flutter test hangs forever after
  // the last test" failure that let a run sit for hours in CI.
  StreamSubscription<List<int>>? _stdoutSub;
  StreamSubscription<List<int>>? _stderrSub;

  /// Listening ports of the nodes this node has completed a handshake with,
  /// read from its own log line `Connected successfully to <ip>:<port>`
  /// (ConnectionHandler, logged for e2e). Lets a suite wait until its relays
  /// have meshed (T214) instead of guessing the peer-list cycle with a sleep.
  /// Cleared by [start]; otherwise only grows: a later disconnect is not
  /// tracked.
  final Set<int> connectedPorts = {};
  String _stdoutCarry = '';

  KeyBundleWatch _keyBundle = KeyBundleWatch();

  /// The start of the node's fingerprint in hex; null unless the node has
  /// logged a key bundle since [start].
  String? get fingerprintPrefix => _keyBundle.fingerprint;

  // T78: forward through the NON-BLOCKING sinks, never through `stdout` /
  // `stderr` directly. Those are documented blocking IOSinks ("Provides a
  // *blocking* IOSink", dart:io/stdio.dart) whose consumer writes with
  // `writeFromSync`. Under `flutter test` the test process' stdout is a pipe
  // (flutter_tester -> flutter_tools -> CI runner, hence the "Shell: " prefix
  // on every node line). If that pipe's 64 KiB kernel buffer fills because the
  // reader stalls, a blocking write freezes the whole isolate *synchronously*:
  // no timer runs, so the suite's @Timeout can never fire, and since this very
  // subscription is what drains the node's stdout pipe, the java node blocks on
  // its next write too. Both sides go dead silent until the CI step's 30 min
  // ceiling kills the job — which is exactly the signature of the T78 hangs
  // (15-24 min without a single log line, node and dart stopping in the same
  // instant, no test failure reported). It never reproduced locally because a
  // terminal or a redirect to a file applies no backpressure; only a pipe does.
  // The non-blocking sinks buffer in memory instead, so a stalled reader can
  // slow the output down but can no longer deadlock the test isolate.
  static final IOSink _consoleOut = stdout.nonBlocking;
  static final IOSink _consoleErr = stderr.nonBlocking;

  /// JAR to run instead of the default one; may be changed between a
  /// [stop] that keeps the data and the next [start].
  String? jar;

  /// The protocol 24 switch and the test root of this node; null takes what
  /// the run's environment says for both.
  final bool? protocol24;
  final String? testRootJson;

  /// Throws [ArgumentError] when [port] is not in [minNodePort]–
  /// [maxNodePort] — checked before anything is created on disk.
  RedPandaNodeLauncher({
    required int port,
    this.seeds = const [],
    this.jar,
    this.protocol24,
    this.testRootJson,
  }) : port = checkNodePort(port),
       _workingDir = Directory.systemTemp
           .createTempSync('redpanda_node_$port')
           .path;

  /// Lowest port a test node may bind: below it the ports are privileged.
  static const int minNodePort = 1025;

  /// Highest port a test node may bind: one below the start of the Linux
  /// ephemeral range (`net.ipv4.ip_local_port_range`, 32768–60999).
  static const int maxNodePort = 32767;

  /// Returns [port] if a test node may bind it, otherwise throws.
  ///
  /// This is the authoritative guard against fixed node ports inside the
  /// ephemeral range: the kernel hands those ports to outbound client sockets
  /// (the test process, other nodes, flutter_tester, the CI runner), and a
  /// node whose port is taken that way cannot bind it and the suite flakes
  /// with "Node failed to start". Every test node is started through this
  /// launcher, so the check sees every port however it was computed; the
  /// static check in `test/unit/e2e_port_isolation_test.dart` only reads
  /// literals.
  static int checkNodePort(int port) {
    if (port < minNodePort || port > maxNodePort) {
      throw ArgumentError.value(
        port,
        'port',
        'test node ports must be in $minNodePort–$maxNodePort, below the '
            'Linux ephemeral port range (32768–60999): an outbound socket can '
            'occupy a port in that range and the node then cannot bind it',
      );
    }
    return port;
  }

  /// Absolute path of the backend JAR, or `null` when it cannot be located.
  ///
  /// Callers in tests should go through [e2eJarAvailable], which additionally
  /// enforces the fail-closed rule for CI (TD033).
  static String? locateJar() {
    try {
      final path = _findJarPath();
      final jar = File(path);
      // Zero bytes means a failed or half-written download, not a usable JAR.
      // Treating it as missing keeps the diagnosis at the guard instead of
      // surfacing 60 s later as "Node failed to start on port ...".
      if (!jar.existsSync() || jar.lengthSync() == 0) return null;
      return path;
    } catch (e, stack) {
      // Never swallow silently: a permissions error or a broken checkout would
      // otherwise be reported as "the release download failed". Goes to stderr
      // (through the non-blocking sink, see the T78 note on the field) so it
      // stays separate from the node log stream on stdout, with the stack
      // trace attached — a CI-only path is expensive to reproduce locally.
      _consoleErr.writeln('Could not locate redpanda.jar: $e\n$stack');
      return null;
    }
  }

  Future<void> start() async {
    testProtocol24Env.checkRoot(
      protocol24: protocol24,
      testRootJson: testRootJson,
    );
    connectedPorts.clear();
    _stdoutCarry = '';
    final jarPath = jar ?? _findJarPath();

    print('Looking for JAR at: $jarPath');

    if (!File(jarPath).existsSync()) {
      throw Exception(
        'redpanda.jar not found at $jarPath. Have you built the project with Maven?',
      );
    }

    // Create necessary config files in temp dir if needed, or pass args
    // For now, we assume we can pass port via args or minimal config
    // NOTE: Based on README, port is in Settings. This might need a custom config mechanism
    // if the jar doesn't accept CLI args for port.
    // Checking README again: "./data/localSettings<port>.dat".
    // We might need to adjust how the node picks up the port.
    // Let's assume for this first pass we rely on default or mechanism we can inject.
    // If redPandaj doesn't support CLI port override, we might need to write a properties file.

    // Based on ConnectionHandler.java, the app reads System.getenv("PORT").
    // REDPANDA_KNOWN_NODES is ALWAYS set (T30): without it the jar falls
    // back to its built-in defaults — which include 127.0.0.1:59558 — and a
    // long-running foreign node on this host contaminates deterministic
    // tests. Explicit seeds when given, otherwise "none" (T29,
    // redpandaj#262): start with no bootstrap peers at all.
    // stop() and kill() remove it; a node started again gets a fresh one.
    final workingDir = Directory(_workingDir);
    if (!workingDir.existsSync()) {
      print('Node $port starts with a new identity and empty stores.');
      workingDir.createSync(recursive: true);
    }

    final on = protocol24 ?? testProtocol24;
    final Map<String, String> switchEnv;
    if (protocol24 == null && testRootJson == null) {
      switchEnv = testProtocol24Env.nodeEnvironment(Platform.environment);
      for (final MapEntry(:key, :value) in switchEnv.entries) {
        final inherited = Platform.environment[key];
        if (inherited != null && inherited != value) {
          print(
            'Node $port: overriding the inherited $key="$inherited" with '
            '"$value"; set ${key.replaceFirst('REDPANDA_', 'RP_')} instead.',
          );
        }
      }
    } else {
      // the launch says it all: nothing of the run's environment
      var root = testProtocol24Env.testRootPath ?? '';
      if (testRootJson case final json?) {
        root = '$_workingDir/test-root.json';
        File(root).writeAsStringSync(json);
      }
      switchEnv = {
        'REDPANDA_PROTOCOL24': '$on',
        'REDPANDA_TEST_ROOT': root,
        'REDPANDA_SEED_PINS': '',
      };
    }
    final env = {
      'PORT': port.toString(),
      'REDPANDA_KNOWN_NODES': seeds.isNotEmpty ? seeds.join(',') : 'none',
      ...switchEnv,
    };
    if (on) print('Node $port: protocol 24 on.');

    final args = [
      // C1 only: this changes when and how far the JIT compiles, not what the
      // node does. A test node lives for seconds and never repays C2.
      '-XX:TieredStopAtLevel=1',
      '-jar',
      jarPath,
      // '--headless', // Not supported yet based on App.java source, but "headless" is default behavior essentially (console only)
    ];

    print('Starting Node on port $port...');
    final elapsed = Stopwatch()..start();
    final process = await Process.start(
      'java',
      args,
      workingDirectory: _workingDir,
      environment: env,
    );
    _process = process;

    final ready = Completer<void>();
    var switchReported = false;
    final keyBundle = _keyBundle = KeyBundleWatch();
    final lastLines = <String>[];
    void onLine(String line) {
      lastLines.add(line);
      if (lastLines.length > _quotedLines) lastLines.removeAt(0);
      if (line.contains(_switchOnLine)) switchReported = true;
      keyBundle.line(line);
      if (line.contains(_readyLine) && !ready.isCompleted) ready.complete();
    }

    final outLines = _lines(onLine);
    final errLines = _lines(onLine);
    final outDone = Completer<void>();
    final errDone = Completer<void>();

    // Stream output to console for debugging. Keep the subscriptions so
    // stop() can cancel them (see the field doc) and drain the pipes so a
    // chatty node can never block on a full stdout buffer. The sinks must stay
    // the non-blocking ones (T78) — draining the node only helps as long as
    // forwarding cannot block this isolate in turn.
    _stdoutSub = process.stdout.listen((event) {
      _consoleOut.add(event);
      _scanForConnections(event);
      outLines.add(event);
    }, onDone: outDone.complete);
    _stderrSub = process.stderr.listen((event) {
      _consoleErr.add(event);
      errLines.add(event);
    }, onDone: errDone.complete);

    // The node prints the ready line only with a closed stdin (it offers an
    // interactive console otherwise) and keeps running after it. Closing the
    // pipe of an already dead process may fail; the exit code reports that.
    process.stdin.close().ignore();

    int? exitCode;
    final exited = process.exitCode.then((code) => exitCode = code);

    Future<Never> fail(String phase) async {
      final code = exitCode;
      if (code != null) {
        // Let the output of the dead process arrive before quoting it.
        await Future.wait([
          outDone.future,
          errDone.future,
        ]).timeout(const Duration(seconds: 2), onTimeout: () => const []);
      }
      // Show who holds the port, then stop the JVM so it does not keep
      // retrying the bind (and holding resources) after this test failed.
      // stop() also releases the stdio pipes and the temp dir: a suite whose
      // tearDown never reaches it would keep the test runner alive.
      final holders = await _portHolders();
      await stop();
      final reason = code == null
          ? 'not ready after ${_startTimeout.inSeconds} seconds'
          : 'the process exited with code $code';
      throw Exception(
        'Node failed to start on port $port: $reason while $phase.\n'
        'Last node output:\n${lastLines.join('\n')}'
        '${holders.isEmpty ? '' : '\nss -tanp for port $port:\n$holders'}',
      );
    }

    await Future.any([
      ready.future,
      exited,
    ]).timeout(_startTimeout, onTimeout: () {});
    if (!ready.isCompleted || exitCode != null) {
      await fail('waiting for the line "$_readyLine"');
    }

    if (on && !switchReported) {
      await stop();
      throw Protocol24Unsupported(jarPath);
    }
    if (on && keyBundle.outstanding) {
      final left = _startTimeout - elapsed.elapsed;
      await Future.any([
        keyBundle.logged,
        exited,
      ]).timeout(left.isNegative ? Duration.zero : left, onTimeout: () {});
      if (keyBundle.outstanding || exitCode != null) {
        await fail('waiting for its first key bundle');
      }
    }

    var connected = false;
    while (!connected && exitCode == null && elapsed.elapsed < _startTimeout) {
      try {
        final socket = await Socket.connect(
          '127.0.0.1',
          port,
          timeout: const Duration(milliseconds: 500),
        );
        await socket.close();
        connected = true;
      } catch (_) {
        await Future.delayed(const Duration(milliseconds: 50));
      }
    }
    if (!connected || exitCode != null) await fail('connecting to the port');

    print(
      'Node $port successfully started and listening '
      'after ${elapsed.elapsedMilliseconds} ms.',
    );
  }

  /// Exit code of the running node process, `null` when none runs. Take it
  /// before [stop] or [kill] to see how the process ended.
  Future<int>? get exitCode => _process?.exitCode;

  /// With [keepData] the working directory (node identity, mailboxes) stays,
  /// so [start] brings the same node up again.
  Future<void> stop({bool keepData = false}) =>
      _end(ProcessSignal.sigterm, keepData: keepData);

  /// Ends the node hard (SIGKILL) and cleans up like [stop]. For tests in which
  /// a host dies: an orderly stop keeps the connections open for up to a second
  /// without answering on them.
  Future<void> kill() => _end(ProcessSignal.sigkill);

  Future<void> _end(ProcessSignal signal, {bool keepData = false}) async {
    final process = _process;
    _process = null;
    if (process != null) {
      // stop() is graceful first (lets the JVM shutdown hook free the ports),
      // then a hard kill if the node lingers — a SIGTERM the JVM ignores must
      // never leave a node running that holds a port or keeps the runner alive.
      process.kill(signal);
      try {
        await process.exitCode.timeout(const Duration(seconds: 5));
      } on TimeoutException {
        process.kill(ProcessSignal.sigkill);
        // Reap the exit so the OS pipes are fully released before we return.
        await process.exitCode
            .timeout(const Duration(seconds: 5))
            .catchError((_) => -1);
      }
    }
    // Cancel AFTER the process exited so the final output is drained and the
    // inherited stdio pipes are closed — otherwise the dart test runner can
    // hang waiting for them at the end of the suite.
    await _stdoutSub?.cancel();
    await _stderrSub?.cancel();
    _stdoutSub = null;
    _stderrSub = null;
    if (keepData) return;
    try {
      // stop() may run twice (start() timeout, then tearDown).
      final dir = Directory(_workingDir);
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    } catch (e) {
      print('Failed to cleanup temp dir: $e');
    }
  }

  /// Feeds [connectedPorts] from the node's stdout (see [scanConnectedPorts]).
  void _scanForConnections(List<int> chunk) {
    final scan = scanConnectedPorts(
      _stdoutCarry,
      utf8.decode(chunk, allowMalformed: true),
    );
    _stdoutCarry = scan.carry;
    connectedPorts.addAll(scan.ports);
  }

  /// Best-effort `ss` output for sockets on [port]; empty if unavailable.
  Future<String> _portHolders() async {
    final Process process;
    try {
      process = await Process.start('ss', ['-tanp', '( sport = :$port )']);
    } catch (_) {
      return ''; // ss not installed
    }
    final output = process.stdout.transform(systemEncoding.decoder).join();
    process.stderr.drain<void>().ignore();
    try {
      await process.exitCode.timeout(const Duration(seconds: 5));
      return (await output).trim();
    } on TimeoutException {
      // Kill and reap so no ss child (and its pipes) outlives the test.
      process.kill(ProcessSignal.sigkill);
      await process.exitCode
          .timeout(const Duration(seconds: 5))
          .catchError((_) => -1);
      return '';
    } catch (_) {
      return '';
    }
  }

  static String _findJarPath() {
    final projectRoot = _findProjectRoot();

    // Try references/redpandaj first (case-insensitive)
    final referencesDir = Directory(p.join(projectRoot, 'references'));
    if (referencesDir.existsSync()) {
      for (final dir in referencesDir.listSync().whereType<Directory>()) {
        if (p.basename(dir.path).toLowerCase() == 'redpandaj') {
          final candidate = p.join(dir.path, 'target', 'redpanda.jar');
          if (File(candidate).existsSync()) return candidate;
        }
      }
    }

    // Fallback: direct redpandaj in root
    final directJar = p.join(
      projectRoot,
      'redpandaj',
      'target',
      'redpanda.jar',
    );
    return directJar;
  }

  static String _findProjectRoot() {
    var dir = Directory.current;
    print('Searching for project root starting from: ${dir.path}');

    while (true) {
      // Check for references/redpandaj (case-insensitive)
      final refDir = Directory(p.join(dir.path, 'references'));
      if (refDir.existsSync()) {
        final children = refDir.listSync().whereType<Directory>();
        for (final child in children) {
          if (p.basename(child.path).toLowerCase() == 'redpandaj') {
            print('Found project root at: ${dir.path}');
            return dir.path;
          }
        }
      }

      // Also support direct redpandaj in root (sometimes CI flat structures)
      final redDir = Directory(p.join(dir.path, 'redpandaj'));
      if (redDir.existsSync()) {
        print('Found project root (direct redpandaj) at: ${dir.path}');
        return dir.path;
      }

      // Root of filesystem reached
      final parent = dir.parent;
      if (parent.path == dir.path) {
        throw Exception(
          'Could not find project root containing "references/redpandaj" or "redpandaj" directory. '
          'Started search from: ${Directory.current.path}',
        );
      }
      dir = parent;
    }
  }
}
