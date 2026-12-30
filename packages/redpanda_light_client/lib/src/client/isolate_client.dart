import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;

import 'dart:typed_data';

import 'package:meta/meta.dart';
import 'package:redpanda_light_client/src/network/seed_pins.dart';
import 'package:redpanda_light_client/src/client/isolate_protocol.dart';
import 'package:redpanda_light_client/src/client/pending_command_queue.dart';
import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/domain/sign.dart';
import 'package:redpanda_light_client/src/domain/picture_reference.dart';
import 'package:redpanda_light_client/src/client/worker_replay_state.dart';
import 'package:redpanda_light_client/src/client_facade.dart';
import 'package:redpanda_light_client/src/crypto/policy/root.dart';
import 'package:redpanda_light_client/src/crypto/oh_keypair.dart';
import 'package:redpanda_light_client/src/diagnostics/rp_diag.dart';
import 'package:redpanda_light_client/src/domain/message_body.dart';
import 'package:redpanda_light_client/src/domain/channel_doctor_report.dart';
import 'package:redpanda_light_client/src/domain/crypto_state_update.dart';
import 'package:redpanda_light_client/src/domain/decrypted_message.dart';
import 'package:redpanda_light_client/src/crypto/group_intents.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';
import 'package:redpanda_light_client/src/domain/loopback_result.dart';
import 'package:redpanda_light_client/src/domain/oh_descriptor.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:redpanda_light_client/src/domain/received_batch.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';
import 'package:redpanda_light_client/src/garlic/node_scorer.dart';
import 'package:redpanda_light_client/src/models/connection_status.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import 'package:redpanda_light_client/src/models/peer_stats_snapshot.dart';
import 'package:redpanda_light_client/src/logging/logger.dart';
import 'package:redpanda_light_client/src/streams/seeded_stream.dart';

/// A request lost with the network worker: it is unknown whether the worker
/// carried it out.
class WorkerRestartedError extends StateError {
  WorkerRestartedError() : super('network worker restarted; request lost');
}

/// A facade that implements [RedPandaClient] but proxies all operations
/// to a background [Isolate] to prevent UI jank.
class RedPandaIsolateClient implements RedPandaClient {
  final NodeId? _explicitNodeId;
  final KeyPair? _explicitKeys;
  final List<String> seeds;

  // Isolate? _isolate; // Kept only if we need to kill it explicitly
  SendPort? _sendPort;
  final ReceivePort _receivePort = ReceivePort();
  final Completer<void> _isolateReady = Completer<void>();

  // Supervision: an unhandled error in the worker isolate is fatal for the
  // isolate (errorsAreFatal default) and would otherwise silently kill all
  // networking — timers, reconnects, polling — until the app restarts.
  // We watch onExit/onError and respawn the worker with backoff.
  ReceivePort? _exitPort;
  ReceivePort? _errorPort;
  Isolate? _isolate;
  bool _disposed = false;
  int _spawnGeneration = 0;
  int _respawnAttempts = 0;
  bool _respawnScheduled = false;

  /// Bumped every time a worker death is observed. [_onWorkerReady] awaits
  /// the identity generation on the FIRST start, and a worker can die inside
  /// that await — attaching its dead port afterwards would send CmdInit, the
  /// replay and the queue flush into a closed port AND cancel the pending
  /// respawn (`_sendPort != null`), leaving networking dead until the app
  /// restarts. The epoch makes that attach detectable.
  int _workerEpoch = 0;
  bool _connectRequested = false;
  bool _lifecyclePaused = false;

  /// The app is between [beginStateRestore] and [completeStateRestore].
  bool _restorePending = false;

  // Identity for CmdInit; resolved once on the main isolate so a respawned
  // worker keeps the same node identity instead of generating a fresh one.
  NodeId? _initNodeId;
  KeyPair? _initKeys;

  // Replay projection: the last state-establishing command per key, kept
  // current from the state channel, so a respawned worker is transparently
  // re-initialized without stale crypto state.
  final WorkerReplayState _replay = WorkerReplayState();

  /// Commands handed to [_send] while no worker was attached and which
  /// nothing else re-sends (TD115). Flushed after the state replay as soon as
  /// a worker is ready.
  final PendingCommandQueue _pending = PendingCommandQueue();

  /// The command types whose post-respawn state is carried by a client FLAG
  /// or by the init path instead of by [WorkerReplayState]: [CmdInit] from
  /// [_initNodeId]/[_initKeys], connect/disconnect from [_connectRequested],
  /// pause/resume from [_lifecyclePaused], diagnostics from [RpDiag.enabled]
  /// — see [_onWorkerReady] and
  /// [_replayState]. Together with `WorkerReplayState.replayCommands()` this
  /// is the complete set of commands the worker-ready path re-establishes;
  /// `isolate_command_recovery_test.dart` holds every
  /// [CommandRecovery.reestablishedOnWorkerReady] command against exactly
  /// that union, so a command cannot merely CLAIM to be replayed. Public for
  /// that test only.
  static const Set<Type> flagOrInitReestablishedCommands = {
    CmdInit,
    CmdConnect,
    CmdDisconnect,
    CmdLifecyclePause,
    CmdLifecycleResume,
    CmdSetDiagnostics,
    CmdBeginStateRestore,
    CmdCompleteStateRestore,
    // carried by the replayed CmdRestoreCryptoState
    CmdPolicyPersisted,
    // a new worker knows nothing of the batch: it fetches the items again
    CmdReceivedStored,
  };

  /// Worker entry point override — exists only so tests can inject a fake
  /// worker; must be a top-level or static function.
  final void Function(SendPort)? _workerEntryPointOverride;

  final _connectionStatusController =
      StreamController<ConnectionStatus>.broadcast();
  final _peerCountController = StreamController<int>.broadcast();

  final _peerStatsController = StreamController<PeerStatsSnapshot>.broadcast();
  PeerStatsSnapshot? _lastSnapshot;

  /// The single state channel: everything the worker publishes about changed
  /// state arrives as one [EventStateUpdate] and is forwarded here unchanged.
  final _stateController = StreamController<StateUpdate>.broadcast();

  // Pending OH registrations awaiting their isolate response, by requestId.
  final Map<int, Completer<OHRegistration>> _pendingOhRegistrations = {};

  /// Channel id per registration asked for and not yet answered.
  final Map<int, String> _registrationChannels = {};

  // Pending sends awaiting their isolate response, by requestId.
  final Map<int, Completer<String>> _pendingSends = {};

  // Pending group operations (rotate/retry/handshake/rename), by requestId.
  final Map<int, Completer<GroupChangeResult?>> _pendingGroupOps = {};

  // Pending loopback self-tests (T20), by requestId.
  final Map<int, Completer<LoopbackResult>> _pendingLoopbackTests = {};

  // Pending connection-doctor runs (T25), by requestId.
  final Map<int, Completer<ChannelDoctorReport>> _pendingChannelDoctors = {};
  // Channel removals the worker has not confirmed yet, by id.
  final Map<int, Completer<void>> _pendingRemovals = {};
  int _nextRequestId = 0;

  // Cache last known status
  ConnectionStatus _currentStatus = ConnectionStatus.disconnected;
  int _currentPeerCount = 0;

  /// See [RedPandaLightClient.protocol24]; handed to every worker.
  final bool protocol24;

  /// See [RedPandaLightClient.testRootJson]; handed to every worker.
  final String? testRootJson;

  /// The seed pins of protocol 24; handed to every worker.
  final String seedPins;

  final Duration removalTimeout;

  RedPandaIsolateClient({
    NodeId? selfNodeId,
    KeyPair? selfKeys,
    this.seeds = const [],
    this.protocol24 = false,
    this.testRootJson,
    // As in [RedPandaLightClient]; judged here as well, before there is a
    // worker that would die of it again and again.
    this.seedPins = '',
    void Function(SendPort)? workerEntryPoint,
    // How long a channel removal waits for the worker (tests).
    this.removalTimeout = const Duration(seconds: 15),
  }) : _explicitNodeId = selfNodeId,
       _explicitKeys = selfKeys,
       _workerEntryPointOverride = workerEntryPoint {
    if (protocol24) SeedPins.parse(seedPins).requirePinned(seeds);
    RpDiag.addListener(_onDiagnosticsChanged);
    _startIsolate();
  }

  /// T180: mirrors the main isolate's diagnostics switch into the worker. A
  /// change while no worker is attached is dropped by [_send] on purpose —
  /// [_onWorkerReady] sends the current state.
  void _onDiagnosticsChanged(bool enabled) {
    _send(CmdSetDiagnostics(enabled));
  }

  Future<void> _startIsolate() async {
    _receivePort.listen((message) {
      if (message is SendPort) {
        _onWorkerReady(message);
      } else if (message is IsolateEvent) {
        _handleEvent(message);
      }
    });
    await _spawnWorker();
  }

  Future<void> _spawnWorker() async {
    if (_disposed) return;
    _exitPort?.close();
    _errorPort?.close();
    final exitPort = ReceivePort();
    final errorPort = ReceivePort();
    _exitPort = exitPort;
    _errorPort = errorPort;
    final generation = ++_spawnGeneration;

    errorPort.listen((message) {
      // [errorDescription, stackTrace] from the dying worker.
      RpLog.info('RedPandaIsolateClient: worker error: $message');
    });
    exitPort.listen((_) {
      if (generation != _spawnGeneration) return; // event from an old worker
      RpLog.info('RedPandaIsolateClient: worker isolate died.');
      _onWorkerDied();
    });

    try {
      _isolate = await Isolate.spawn(
        _workerEntryPointOverride ?? _isolateEntryPoint,
        _receivePort.sendPort,
        debugName: 'RedPandaNetworkWorker',
        onExit: exitPort.sendPort,
        onError: errorPort.sendPort,
      );
      if (_disposed) {
        _isolate?.kill(priority: Isolate.immediate);
      }
    } catch (e) {
      RpLog.info('RedPandaIsolateClient: Failed to spawn isolate: $e');
      _onWorkerDied();
    }
  }

  /// Permanently shuts down the worker isolate and the supervision (no
  /// further respawns). Used by tests; the app keeps the client alive for
  /// its whole lifetime.
  void dispose() {
    _disposed = true;
    RpDiag.removeListener(_onDiagnosticsChanged);
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _exitPort?.close();
    _errorPort?.close();
    _receivePort.close();
    _sendPort = null;
    _pending.clear();
    _failPendingRequests();
  }

  Future<void> _onWorkerReady(SendPort port) async {
    final epoch = _workerEpoch;
    _respawnAttempts = 0;
    _initKeys ??= _explicitKeys ?? await KeyPair.generate();
    _initNodeId ??= _explicitNodeId ?? NodeId.fromPublicKey(_initKeys!);
    if (_disposed || epoch != _workerEpoch) {
      // The worker died while we were generating the identity (or the client
      // was disposed). Attaching now would publish a closed port as the live
      // one and swallow everything sent through it; the respawn already
      // scheduled in [_onWorkerDied] takes over instead.
      RpLog.info(
        'RedPandaIsolateClient: worker died before it was initialized; '
        'not attaching its port',
      );
      return;
    }
    _sendPort = port;
    // T180: ahead of CmdInit, so the new client's first connection events
    // are already captured.
    if (RpDiag.enabled) port.send(CmdSetDiagnostics(true));
    port.send(
      CmdInit(
        nodeId: _initNodeId,
        keyPair: _initKeys,
        seeds: seeds,
        protocol24: protocol24,
        testRootJson: testRootJson,
        seedPins: seedPins,
      ),
    );
    _replayState(port);
    if (!_isolateReady.isCompleted) {
      _isolateReady.complete();
    }
    // The queue is flushed LAST, in a microtask, so a buffered command cannot
    // overtake either the state replay above or a caller that was waiting on
    // `_isolateReady` (the app restores its persisted handles that way, and a
    // queued top-up must not run before them). This orders DELIVERY only —
    // the worker's command handlers are async and may still interleave their
    // awaits, which is pre-existing worker behaviour, not something the flush
    // point can fix.
    scheduleMicrotask(() => _flushPending(port));
  }

  /// Sends everything buffered while no worker was attached (TD115).
  void _flushPending(SendPort port) {
    if (_disposed || _sendPort != port) return; // worker changed again
    for (final cmd in _pending.drain()) {
      port.send(cmd);
    }
  }

  void _onWorkerDied() {
    if (_disposed) return;
    _workerEpoch++;
    _sendPort = null;
    _failPendingRequests();
    // Buffered REQUESTS go with their completers, which `_failPendingRequests`
    // just failed; fire-and-forget commands stay queued for the next worker.
    final discarded = _pending.discardRequestBound();
    if (discarded.isNotEmpty) {
      RpLog.debug(
        'RedPandaIsolateClient: dropped ${discarded.length} queued request(s) '
        'whose callers were just failed',
      );
    }
    if (_respawnScheduled) return;
    _respawnScheduled = true;
    final delayMs = math.min(
      30000,
      500 * math.pow(2, _respawnAttempts).toInt(),
    );
    _respawnAttempts++;
    RpLog.info('RedPandaIsolateClient: respawning worker in ${delayMs}ms');
    Timer(Duration(milliseconds: delayMs), () {
      _respawnScheduled = false;
      if (_sendPort != null) return; // already alive again
      _spawnWorker();
    });
  }

  /// Fails every request still waiting on the dead worker so callers (UI,
  /// retry queue) get an error now instead of hanging into their timeout.
  void _failPendingRequests() {
    StateError error() => WorkerRestartedError();
    // A removal is done with its worker: the next one never hears of the
    // channel.
    for (final completer in _pendingRemovals.values) {
      if (!completer.isCompleted) completer.complete();
    }
    _pendingRemovals.clear();
    for (final completer in _pendingSends.values) {
      if (!completer.isCompleted) completer.completeError(error());
    }
    _pendingSends.clear();
    for (final completer in _pendingGroupOps.values) {
      if (!completer.isCompleted) completer.completeError(error());
    }
    _pendingGroupOps.clear();
    for (final completer in _pendingOhRegistrations.values) {
      if (!completer.isCompleted) completer.completeError(error());
    }
    _pendingOhRegistrations.clear();
    for (final completer in _pendingLoopbackTests.values) {
      if (!completer.isCompleted) {
        completer.complete(
          const LoopbackResult.failed('network worker restarted'),
        );
      }
    }
    _pendingLoopbackTests.clear();
    for (final completer in _pendingChannelDoctors.values) {
      if (!completer.isCompleted) {
        completer.complete(_doctorErrorReport('network worker restarted'));
      }
    }
    _pendingChannelDoctors.clear();
  }

  /// Single-stage failure report used when the worker never answers a doctor
  /// run (respawn, lost response).
  static ChannelDoctorReport _doctorErrorReport(String detail) =>
      ChannelDoctorReport([
        DoctorStage(
          name: 'Connection doctor',
          status: DoctorStatus.fail,
          durationMs: 0,
          detail: detail,
        ),
      ]);

  /// Re-establishes the worker state after a respawn: known peers, channel
  /// keys (with the latest ratchet/garlic state), OH registrations, groups,
  /// node scores and the connect/lifecycle flags.
  void _replayState(SendPort port) {
    // T234: the worker maintains no mailbox before everything has arrived.
    port.send(CmdBeginStateRestore());
    for (final cmd in _replay.replayCommands()) {
      port.send(cmd);
    }
    if (!_restorePending) port.send(CmdCompleteStateRestore());
    if (_connectRequested) {
      port.send(CmdConnect());
    }
    if (_lifecyclePaused) {
      port.send(CmdLifecyclePause());
    }
  }

  void _handleEvent(IsolateEvent event) {
    if (event is EventConnectionStatus) {
      _currentStatus = event.status;
      _connectionStatusController.add(event.status);
    } else if (event is EventPeerCount) {
      _currentPeerCount = event.count;
      _peerCountController.add(event.count);
    } else if (event is EventPeerStatsSnapshot) {
      final snapshot = PeerStatsSnapshot(
        allPeers: event.allPeers,
        activePeerAddresses: event.activePeerAddresses.toSet(),
        connectingPeerAddresses: event.connectingPeerAddresses.toSet(),
      );
      _lastSnapshot = snapshot;
      _peerStatsController.add(snapshot);
    } else if (event is EventOhRegistered) {
      // Keep the registration replayable for a respawned worker.
      if (event.channelId == null ||
          _registrationChannels.remove(event.requestId) != null) {
        _replay.recordOutboundHandle(
          CmdRestoreOutboundHandle(
            ohId: event.ohId,
            privateKeyBytes: event.privateKeyBytes,
            expiresAtMs: event.expiresAtMs,
            channelId: event.channelId,
            serverEndpoint: event.serverEndpoint,
          ),
        );
      }
      final completer = _pendingOhRegistrations.remove(event.requestId);
      if (completer != null && !completer.isCompleted) {
        try {
          // Completing with a future is fine: errors from the async keypair
          // restore propagate into the completer's future.
          completer.complete(
            OHKeypair.fromPrivateKeyBytes(
              Uint8List.fromList(event.privateKeyBytes),
            ).then(
              (keypair) => OHRegistration(
                ohId: event.ohId,
                keypair: keypair,
                expiresAtMs: event.expiresAtMs,
                channelId: event.channelId,
                serverEndpoint: event.serverEndpoint,
              ),
            ),
          );
        } catch (e) {
          completer.completeError(e);
        }
      }
    } else if (event is EventOhRegisterFailed) {
      final completer = _pendingOhRegistrations.remove(event.requestId);
      if (completer != null && !completer.isCompleted) {
        completer.completeError(event.error);
      }
    } else if (event is EventMessageSent) {
      final completer = _pendingSends.remove(event.requestId);
      if (completer != null && !completer.isCompleted) {
        completer.complete(event.messageId);
      }
    } else if (event is EventLoopbackResult) {
      final completer = _pendingLoopbackTests.remove(event.requestId);
      if (completer != null && !completer.isCompleted) {
        completer.complete(
          event.success
              ? LoopbackResult.ok(
                  roundtripMs: event.roundtripMs!,
                  hopCount: event.hopCount,
                )
              : LoopbackResult.failed(
                  event.error ?? 'unknown error',
                  hopCount: event.hopCount,
                ),
        );
      }
    } else if (event is EventChannelDoctorResult) {
      final completer = _pendingChannelDoctors.remove(event.requestId);
      if (completer != null && !completer.isCompleted) {
        completer.complete(event.report);
      }
    } else if (event is EventMessageSendFailed) {
      final completer = _pendingSends.remove(event.requestId);
      if (completer != null && !completer.isCompleted) {
        completer.completeError(event.error);
      }
    } else if (event is EventChannelRemoved) {
      _pendingRemovals.remove(event.removalId)?.complete();
    } else if (event is EventGroupOpDone) {
      final completer = _pendingGroupOps.remove(event.requestId);
      if (completer != null && !completer.isCompleted) {
        final error = event.error;
        if (error == null) {
          completer.complete(event.change);
        } else {
          completer.completeError(error);
        }
      }
    } else if (event is EventStateUpdate) {
      // ONE branch for every state change: keep the worker-restore projection
      // current, then republish unchanged. Adding a state event costs nothing
      // here.
      final update = event.update;
      // A batch enters the projection when the app has stored it, so that a
      // respawned worker never starts beyond the database.
      if (update is ReceivedBatch) {
        _unanswered[update.id] = update;
      } else {
        _replay.apply(update);
      }
      if (!_stateController.isClosed) {
        _stateController.add(event.update);
      }
    } else if (event is EventDiag) {
      RpDiag.deliver(event.event);
    } else if (event is EventLog) {
      // The worker forwards only LogLevel.info lines (privacy-sensitive
      // debug details never leave the worker), so re-emit at info here —
      // the app's sink decides whether they become visible (T17).
      RpLog.info('[worker] ${event.message}');
    }
  }

  /// Hands [cmd] to the worker, or — while no worker is attached (startup
  /// window, respawn gap) — does whatever the command's
  /// [IsolateCommand.recovery] demands. There is no silent-drop branch left
  /// (TD115): a command is either re-established by [_onWorkerReady] or
  /// buffered here until it can be delivered.
  void _send(IsolateCommand cmd) {
    if (_disposed) {
      // Nothing will ever flush the queue again — buffering here would just
      // pin the command until the caller's own timeout.
      RpLog.debug(
        'RedPandaIsolateClient: disposed; discarding ${cmd.runtimeType}',
      );
      return;
    }
    final port = _sendPort;
    if (port != null) {
      port.send(cmd);
      return;
    }
    switch (cmd.recovery) {
      case CommandRecovery.reestablishedOnWorkerReady:
        // Not a loss: the ready path re-sends the CURRENT state, which is
        // strictly better than this copy of an old one.
        RpLog.debug(
          'RedPandaIsolateClient: no worker attached; ${cmd.runtimeType} is '
          're-established on worker ready',
        );
      case CommandRecovery.queuedUntilWorkerReady:
        final evicted = _pending.add(cmd);
        if (evicted != null) {
          RpLog.info(
            'RedPandaIsolateClient: command queue full '
            '(${PendingCommandQueue.capacity}); dropped '
            '${evicted.runtimeType} to queue ${cmd.runtimeType}',
          );
        }
    }
  }

  @override
  Stream<ConnectionStatus> get connectionStatus =>
      seededStream(() => [_currentStatus], _connectionStatusController.stream);

  @override
  Stream<int> get peerCountStream =>
      seededStream(() => [_currentPeerCount], _peerCountController.stream);

  @override
  Stream<PeerStatsSnapshot> get peerStatsStream => seededStream(
    () => _lastSnapshot == null ? const [] : [_lastSnapshot!],
    _peerStatsController.stream,
  );

  @override
  Future<void> connect() async {
    _connectRequested = true;
    await _isolateReady.future;
    _send(CmdConnect());
  }

  @override
  Future<void> disconnect() async {
    _connectRequested = false;
    _unanswered.clear();
    _send(CmdDisconnect());
  }

  @override
  Future<void> addPeer(String address) async {
    _replay.recordPeer(address);
    _send(CmdAddPeer(address));
  }

  @override
  Future<String> sendMessage(
    String conversationId,
    MessageBody body, {
    String? messageId,
    int? sentAtMs,
    Set<String>? onlyMemberIds,
  }) async {
    await _isolateReady.future;
    final requestId = _nextRequestId++;
    final completer = Completer<String>();
    _pendingSends[requestId] = completer;
    final cmd = CmdSendMessage(
      requestId,
      conversationId,
      body,
      messageId: messageId,
      sentAtMs: sentAtMs,
      onlyMemberIds: onlyMemberIds,
    );
    // A group send goes to one member after the other.
    final limit = Duration(seconds: _replay.hasGroup(conversationId) ? 60 : 15);
    _send(cmd);
    return completer.future.timeout(
      limit,
      onTimeout: () {
        _pendingSends.remove(requestId);
        _pending.remove(cmd);
        throw TimeoutException('sendMessage timed out', limit);
      },
    );
  }

  @override
  Future<LoopbackResult> runLoopbackTest(String channelId) async {
    await _isolateReady.future;
    final requestId = _nextRequestId++;
    final completer = Completer<LoopbackResult>();
    _pendingLoopbackTests[requestId] = completer;
    final cmd = CmdRunLoopbackTest(requestId, channelId);
    _send(cmd);
    // The worker-side test times out after RedPandaLightClient.loopbackTimeout
    // (60 s); this outer guard only covers a lost worker response.
    return completer.future.timeout(
      const Duration(seconds: 75),
      onTimeout: () {
        _pendingLoopbackTests.remove(requestId);
        _pending.remove(cmd);
        return const LoopbackResult.failed('no response from network worker');
      },
    );
  }

  @override
  Future<ChannelDoctorReport> runChannelDoctor(String channelId) async {
    await _isolateReady.future;
    final requestId = _nextRequestId++;
    final completer = Completer<ChannelDoctorReport>();
    _pendingChannelDoctors[requestId] = completer;
    final cmd = CmdRunChannelDoctor(requestId, channelId);
    _send(cmd);
    // The doctor's loopback stage is bounded by loopbackTimeout (60 s); this
    // outer guard only covers a lost worker response.
    return completer.future.timeout(
      const Duration(seconds: 90),
      onTimeout: () {
        _pendingChannelDoctors.remove(requestId);
        _pending.remove(cmd);
        return _doctorErrorReport('no response from network worker');
      },
    );
  }

  @override
  Future<OHRegistration> registerOutboundHandle({String? channelId}) async {
    await _isolateReady.future;
    final requestId = _nextRequestId++;
    final completer = Completer<OHRegistration>();
    _pendingOhRegistrations[requestId] = completer;
    if (channelId != null) _registrationChannels[requestId] = channelId;
    final cmd = CmdRegisterOutboundHandle(requestId, channelId: channelId);
    _send(cmd);
    return completer.future.timeout(
      const Duration(seconds: 15),
      onTimeout: () {
        _pendingOhRegistrations.remove(requestId);
        _pending.remove(cmd);
        throw TimeoutException(
          'OH registration timed out',
          const Duration(seconds: 15),
        );
      },
    );
  }

  @override
  Future<List<DecryptedMessage>> fetchMessages(OHRegistration oh) async {
    // Polling is handled internally by the client in the isolate; fetched
    // messages are delivered via [incomingMessages]. This facade method
    // therefore has nothing to return directly.
    return [];
  }

  @override
  Future<void> restoreOutboundHandle(OHRegistration registration) async {
    await _isolateReady.future;
    // Its group may have been left during the wait.
    if (_replay.isForgotten(registration.channelId)) return;
    final cmd = CmdRestoreOutboundHandle(
      ohId: registration.ohId,
      privateKeyBytes: registration.keypair.privateKeyBytes.toList(),
      expiresAtMs: registration.expiresAtMs,
      channelId: registration.channelId,
      serverEndpoint: registration.serverEndpoint,
      lastCursor: registration.lastCursor,
    );
    _replay.recordOutboundHandle(cmd);
    _send(cmd);
  }

  @override
  Future<void> releaseOutboundHandle(OHRegistration registration) async {
    await _isolateReady.future;
    _replay.forgetOutboundHandle(registration.ohId);
    _send(CmdReleaseOutboundHandle(registration.ohId));
  }

  @override
  void beginStateRestore() {
    _restorePending = true;
    _send(CmdBeginStateRestore());
  }

  @override
  void completeStateRestore() {
    _restorePending = false;
    _send(CmdCompleteStateRestore());
  }

  @override
  Stream<StateUpdate> get stateUpdates => Stream.multi((listener) {
    // Still unanswered: a new listener may be the one to store it.
    _unanswered.values.forEach(listener.addSync);
    final subscription = _stateController.stream.listen(
      listener.addSync,
      onError: listener.addErrorSync,
      onDone: listener.closeSync,
    );
    listener.onCancel = subscription.cancel;
  }, isBroadcast: true);

  /// Batches the app has not answered yet, by id.
  final Map<String, ReceivedBatch> _unanswered = {};

  @override
  void confirmReceived(
    String batchId, {
    bool stored = true,
    Set<String> notStored = const {},
  }) {
    final batch = _unanswered.remove(batchId);
    if (batch != null && stored) _replay.apply(batch);
    _send(CmdReceivedStored(batchId, stored: stored, notStored: notStored));
  }

  @override
  Future<void> ensureOhRedundancy(String channelId) async {
    // No readiness await needed since TD115: the command is classified
    // [CommandRecovery.queuedUntilWorkerReady], so [_send] buffers it while
    // the worker is starting AND across a respawn gap — which awaiting
    // `_isolateReady` (completed once, forever) never covered.
    _send(CmdEnsureOhRedundancy(channelId));
  }

  /// Register channel encryption keys in the isolate client.
  @override
  void addChannelKeys(
    String channelId,
    List<int> encryptionKey, {
    List<int>? channelSecret,
    String? ownDisplayName,
    List<int>? counterpartOhId,
    String? counterpartOhEndpoint,
    List<OHDescriptor>? counterpartOhSet,
    required bool isChannelCreator,
    String? ratchetState,
    Map<String, int>? sessionTags,
    String? pendingRgbHex,
  }) {
    final cmd = CmdAddChannelKeys(
      channelId,
      encryptionKey,
      channelSecret: channelSecret,
      ownDisplayName: ownDisplayName,
      counterpartOhId: counterpartOhId,
      counterpartOhEndpoint: counterpartOhEndpoint,
      counterpartOhSet: counterpartOhSet
          ?.map(
            (d) => OhDescriptorData(
              endpoint: d.serverEndpoint,
              ohId: d.handleId,
              authPublicKey: d.authPublicKey,
            ),
          )
          .toList(),
      isChannelCreator: isChannelCreator,
      ratchetState: ratchetState,
      sessionTags: sessionTags,
      pendingRgbHex: pendingRgbHex,
    );
    _replay.recordChannelKeys(cmd);
    _send(cmd);
  }

  @override
  void setOwnName(String? name) {
    _replay.recordOwnName(name);
    _send(CmdSetOwnName(name));
  }

  @override
  void restoreNodeScores(List<NodeScore> scores) {
    _replay.recordNodeScores(scores);
    _send(CmdRestoreNodeScores(scores));
  }

  /// As in [RedPandaLightClient], which the worker builds; a root that cannot
  /// be read fails there.
  @override
  bool get keepsCryptoState =>
      protocol24 && (testRootJson != null || EmbeddedRoot.active);

  @override
  Future<void> restoreCryptoState(StoredCryptoState state) async {
    _replay.recordCryptoState(state);
    _send(CmdRestoreCryptoState(state));
  }

  @override
  void confirmPolicyPersisted(Uint8List signedPolicy, {required bool stored}) {
    // recorded first, so that a worker attached from now on starts with it
    if (stored) _replay.recordStoredPolicy(signedPolicy);
    _send(CmdPolicyPersisted(signedPolicy, stored: stored));
  }

  // -----------------------------------------------------------------------
  // Groups (Frontend MS08)
  // -----------------------------------------------------------------------

  @override
  void registerGroup(GroupRegistration registration) {
    final cmd = CmdRegisterGroup(registration);
    _replay.recordGroup(cmd);
    _send(cmd);
  }

  @override
  void unregisterGroup(String groupId) {
    if (_replay.forgetGroup(groupId)) {
      _unanswered.removeWhere((_, batch) => batch.channelId == groupId);
      // Registrations asked for before this are not replayed either.
      _registrationChannels.removeWhere((_, channelId) => channelId == groupId);
    }
    _send(CmdUnregisterGroup(groupId));
  }

  @override
  Future<String> sendSign(
    String conversationId,
    Sign sign, {
    required bool otherMailbox,
    DateTime? deadline,
  }) async {
    // From the call on, also while no worker is ready.
    final latest =
        deadline ?? DateTime.now().add(RedPandaLightClient.signDeadline);
    await _isolateReady.future;
    return _sendBounded(
      'sendSign',
      (requestId) => CmdSendSign(
        requestId,
        conversationId,
        sign,
        otherMailbox: otherMailbox,
        deadlineMs: latest.millisecondsSinceEpoch,
      ),
    );
  }

  @override
  Future<void> sendPicturePiece(
    String conversationId,
    Uint8List bytes, {
    required int turn,
  }) async {
    await _isolateReady.future;
    await _sendBounded(
      'sendPicturePiece',
      (requestId) =>
          CmdSendPicturePiece(requestId, conversationId, bytes, turn: turn),
    );
  }

  @override
  Future<void> sendPictureReport(
    String conversationId,
    PictureReport report, {
    required int turn,
    DateTime? deadline,
  }) async {
    // From the call on, also while no worker is ready.
    final latest =
        deadline ?? DateTime.now().add(RedPandaLightClient.signDeadline);
    await _isolateReady.future;
    await _sendBounded(
      'sendPictureReport',
      (requestId) => CmdSendPictureReport(
        requestId,
        conversationId,
        report,
        turn: turn,
        deadlineMs: latest.millisecondsSinceEpoch,
      ),
    );
  }

  /// A send which is given up, also in the queue, if no answer comes.
  Future<String> _sendBounded(
    String name,
    IsolateCommand Function(int requestId) command,
  ) {
    final requestId = _nextRequestId++;
    final completer = Completer<String>();
    _pendingSends[requestId] = completer;
    final cmd = command(requestId);
    _send(cmd);
    const limit = Duration(seconds: 15);
    return completer.future.timeout(
      limit,
      onTimeout: () {
        _pendingSends.remove(requestId);
        _pending.remove(cmd);
        throw TimeoutException('$name timed out', limit);
      },
    );
  }

  @override
  Future<void> removeChannel(String channelId) {
    _replay.forgetChannel(channelId);
    _unanswered.removeWhere((_, batch) => batch.channelId == channelId);
    // Registrations asked for before this are not replayed either.
    final asked = {
      for (final entry in _registrationChannels.entries)
        if (entry.value == channelId) entry.key,
    };
    asked.forEach(_registrationChannels.remove);
    if (_sendPort == null) {
      // A queued registration must not reach the next worker.
      _pending.removeWhere(
        (c) => c is CmdRegisterOutboundHandle && asked.contains(c.requestId),
      );
      for (final requestId in asked) {
        _pendingOhRegistrations
            .remove(requestId)
            ?.completeError(StateError('channel removed'));
      }
      return Future.value();
    }
    final removalId = _nextRequestId++;
    final completer = Completer<void>();
    _pendingRemovals[removalId] = completer;
    _send(CmdRemoveChannel(removalId, channelId));
    return completer.future.timeout(
      removalTimeout,
      onTimeout: () {
        _pendingRemovals.remove(removalId);
        throw TimeoutException('removeChannel timed out', removalTimeout);
      },
    );
  }

  Future<GroupChangeResult?> _groupOp(
    IsolateCommand Function(int requestId) build,
  ) async {
    await _isolateReady.future;
    final requestId = _nextRequestId++;
    final completer = Completer<GroupChangeResult?>();
    _pendingGroupOps[requestId] = completer;
    final cmd = build(requestId);
    _send(cmd);
    return completer.future.timeout(
      const Duration(seconds: 60),
      onTimeout: () {
        _pendingGroupOps.remove(requestId);
        _pending.remove(cmd);
        throw TimeoutException(
          'group operation timed out',
          const Duration(seconds: 60),
        );
      },
    );
  }

  @override
  Future<void> rotateGroupKey(
    String groupId, {
    required List<GroupMemberInfo> members,
    String? label,
  }) {
    return _groupOp(
      (requestId) =>
          CmdRotateGroupKey(requestId, groupId, members, label: label),
    );
  }

  @override
  Future<void> rotateGroupKeyDeferred(
    String groupId, {
    required List<GroupMemberInfo> members,
    String? label,
  }) {
    return _groupOp(
      (requestId) => CmdRotateGroupKey(
        requestId,
        groupId,
        members,
        label: label,
        deliver: false,
      ),
    );
  }

  @override
  Future<GroupChangeResult> changeGroup(
    String groupId,
    GroupIntent intent,
  ) async {
    final result = await _groupOp(
      (requestId) => CmdChangeGroup(requestId, groupId, intent),
    );
    return result!;
  }

  @override
  Future<void> retryPendingRotations(
    String groupId, {
    int? storedEpoch,
    int? storedRevision,
  }) {
    return _groupOp(
      (requestId) => CmdRetryPendingRotations(
        requestId,
        groupId,
        storedEpoch: storedEpoch,
        storedRevision: storedRevision,
      ),
    );
  }

  @override
  Future<void> sendPairing(
    String channelId, {
    List<int>? commit,
    List<int>? nonce,
  }) {
    return _groupOp(
      (requestId) =>
          CmdSendPairing(requestId, channelId, commit: commit, nonce: nonce),
    );
  }

  @override
  Future<void> sendGroupHandshake(String channelId, List<int> handshake) {
    return _groupOp(
      (requestId) => CmdSendGroupHandshake(requestId, channelId, handshake),
    );
  }

  @override
  Future<void> sendGroupInfoUpdate(String groupId, String label) {
    return _groupOp(
      (requestId) => CmdSendGroupInfoUpdate(requestId, groupId, label),
    );
  }

  // Lifecycle hooks proxied
  @override
  void onPause() {
    _lifecyclePaused = true;
    _send(CmdLifecyclePause());
  }

  @override
  void onResume() {
    _lifecyclePaused = false;
    _send(CmdLifecycleResume());
  }
}

/// The entry point for the background isolate.
void _isolateEntryPoint(SendPort mainSendPort) {
  // RpLog state is per-isolate: without a sink the worker's operational
  // logs end in `dart:developer.log` inside this isolate — a no-op in
  // release AOT and invisible to field tests (T17). Forward info lines to
  // the main isolate instead, where the app's sink decides their fate.
  // LogLevel.debug (OH ids, peer addresses, payload sizes) is NOT
  // forwarded and stays suppressed inside the worker.
  RpLog.sink = (message, level) {
    if (level == LogLevel.info) {
      mainSendPort.send(EventLog(message));
    }
  };
  installWorkerDiagnostics(mainSendPort);

  // Catch every uncaught async error (e.g. a socket write failing with
  // "connection reset by peer") so a single bad connection can never take
  // down the whole network worker. The supervision in
  // [RedPandaIsolateClient] remains as the last line of defense.
  runZonedGuarded(() => runWorker(mainSendPort), (error, stack) {
    mainSendPort.send(EventLog('RedPandaWorker: uncaught error: $error'));
  });
}

/// The command loop of the worker. Visible only so that a test worker can run
/// it with a substitute client ([createClient]); the barrel hides it.
@visibleForTesting
void runWorker(
  SendPort mainSendPort, {
  RedPandaLightClient Function({
        required NodeId selfNodeId,
        required KeyPair selfKeys,
        List<String> seeds,
        bool protocol24,
        String? testRootJson,
        String seedPins,
      })
      createClient =
      RedPandaLightClient.new,
}) {
  final receivePort = ReceivePort();
  mainSendPort.send(receivePort.sendPort);

  RedPandaLightClient? client;

  // T234: handle restores await their key; "restore complete" must not
  // overtake them.
  var restoring = Future<void>.value();

  receivePort.listen((message) async {
    // T180: handled before the init check — the switch arrives ahead of
    // CmdInit on a (re)spawn.
    if (handleWorkerDiagnosticsCommand(message)) return;
    if (message is CmdInit) {
      RpLog.debug('RedPandaWorker: Initializing client...');

      final KeyPair keyPair = message.keyPair ?? await KeyPair.generate();
      final NodeId nodeId = message.nodeId ?? NodeId.fromPublicKey(keyPair);

      client = createClient(
        selfNodeId: nodeId,
        selfKeys: keyPair,
        seeds: message.seeds,
        protocol24: message.protocol24,
        testRootJson: message.testRootJson,
        seedPins: message.seedPins,
      );

      // Listen to client streams and forward to main isolate
      client!.connectionStatus.listen((status) {
        mainSendPort.send(EventConnectionStatus(status));
      });

      client!.peerCountStream.listen((count) {
        mainSendPort.send(EventPeerCount(count));
      });

      client!.awaitsStored = true;

      // ONE forwarder for every state change (ratchet, garlic, OH mailbox/
      // fetch/own-set/peer-set, ACKs, node scores, group state + handshakes).
      // A new state event needs no new listener here.
      client!.stateUpdates.listen((update) {
        mainSendPort.send(EventStateUpdate(update));
      });

      // Send periodic peer stats snapshots to main thread
      Timer.periodic(const Duration(seconds: 3), (_) {
        if (client != null) {
          mainSendPort.send(
            EventPeerStatsSnapshot(
              client!.getDebugPeerStats(),
              client!.activePeerAddresses.toList(),
              client!.connectingPeerAddresses.toList(),
            ),
          );
        }
      });

      RpLog.info('RedPandaWorker: Client initialized.');
    } else if (client == null) {
      RpLog.info('RedPandaWorker: Error - Client not initialized yet.');
      return;
    }

    // Handle other commands
    try {
      if (message is CmdConnect) {
        await client!.connect();
      } else if (message is CmdDisconnect) {
        await client!.disconnect();
      } else if (message is CmdAddPeer) {
        await client!.addPeer(message.address);
      } else if (message is CmdLifecyclePause) {
        client!.onPause();
      } else if (message is CmdLifecycleResume) {
        client!.onResume();
      } else if (message is CmdSendMessage) {
        try {
          final messageId = await client!.sendMessage(
            message.conversationId,
            message.body,
            messageId: message.messageId,
            sentAtMs: message.sentAtMs,
            onlyMemberIds: message.onlyMemberIds,
          );
          mainSendPort.send(EventMessageSent(message.requestId, messageId));
        } catch (e) {
          _sendFailure(
            mainSendPort,
            e,
            (error) => EventMessageSendFailed(message.requestId, error),
          );
        }
      } else if (message is CmdRunLoopbackTest) {
        // Never throws — failures travel inside the result.
        final result = await client!.runLoopbackTest(message.channelId);
        mainSendPort.send(
          EventLoopbackResult(
            requestId: message.requestId,
            success: result.success,
            roundtripMs: result.roundtripMs,
            hopCount: result.hopCount,
            error: result.error,
          ),
        );
      } else if (message is CmdRunChannelDoctor) {
        // Never throws — failures travel inside the report's stages.
        final report = await client!.runChannelDoctor(message.channelId);
        mainSendPort.send(
          EventChannelDoctorResult(
            requestId: message.requestId,
            report: report,
          ),
        );
      } else if (message is CmdRegisterOutboundHandle) {
        try {
          final registration = await client!.registerOutboundHandle(
            channelId: message.channelId,
          );
          mainSendPort.send(
            EventOhRegistered(
              requestId: message.requestId,
              ohId: registration.ohId,
              privateKeyBytes: registration.keypair.privateKeyBytes.toList(),
              expiresAtMs: registration.expiresAtMs,
              channelId: registration.channelId,
              serverEndpoint: registration.serverEndpoint,
            ),
          );
        } catch (e) {
          _sendFailure(
            mainSendPort,
            e,
            (error) => EventOhRegisterFailed(message.requestId, error),
          );
        }
      } else if (message is CmdAddChannelKeys) {
        client!.addChannelKeys(
          message.channelId,
          message.encryptionKey,
          channelSecret: message.channelSecret,
          ownDisplayName: message.ownDisplayName,
          counterpartOhId: message.counterpartOhId,
          counterpartOhEndpoint: message.counterpartOhEndpoint,
          counterpartOhSet: message.counterpartOhSet
              ?.map(
                (d) => OHDescriptor(
                  serverEndpoint: d.endpoint,
                  handleId: d.ohId,
                  authPublicKey: d.authPublicKey,
                ),
              )
              .toList(),
          isChannelCreator: message.isChannelCreator,
          ratchetState: message.ratchetState,
          sessionTags: message.sessionTags,
          pendingRgbHex: message.pendingRgbHex,
        );
      } else if (message is CmdEnsureOhRedundancy) {
        unawaited(
          client!.ensureOhRedundancy(message.channelId).catchError((Object e) {
            RpLog.info('RedPandaIsolateClient: ensureOhRedundancy failed: $e');
          }),
        );
      } else if (message is CmdRestoreRendezvousState) {
        client!.restoreRendezvousMergeState(
          message.channelId,
          message.mergeStateJson,
        );
      } else if (message is CmdSetOwnName) {
        client!.setOwnName(message.name);
      } else if (message is CmdRestoreNodeScores) {
        client!.restoreNodeScores(message.scores);
      } else if (message is CmdRestoreCryptoState) {
        await client!.restoreCryptoState(message.state);
      } else if (message is CmdReceivedStored) {
        client!.confirmReceived(
          message.batchId,
          stored: message.stored,
          notStored: message.notStored,
        );
      } else if (message is CmdPolicyPersisted) {
        client!.confirmPolicyPersisted(
          message.signedPolicy,
          stored: message.stored,
        );
      } else if (message is CmdRegisterGroup) {
        client!.registerGroup(message.registration);
      } else if (message is CmdReleaseOutboundHandle) {
        client!.releaseOwnHandle(message.ohId);
      } else if (message is CmdUnregisterGroup) {
        client!.unregisterGroup(message.groupId);
      } else if (message is CmdRemoveChannel) {
        await client!.removeChannel(message.channelId);
        mainSendPort.send(EventChannelRemoved(message.removalId));
      } else if (message is CmdRotateGroupKey) {
        await _runGroupOp(
          mainSendPort,
          message.requestId,
          () => client!.rotateGroupKey(
            message.groupId,
            members: message.members,
            label: message.label,
            deliver: message.deliver,
          ),
        );
      } else if (message is CmdRetryPendingRotations) {
        await _runGroupOp(
          mainSendPort,
          message.requestId,
          () => client!.retryPendingRotations(
            message.groupId,
            storedEpoch: message.storedEpoch,
            storedRevision: message.storedRevision,
          ),
        );
      } else if (message is CmdChangeGroup) {
        GroupChangeResult? result;
        await _runGroupOp(
          mainSendPort,
          message.requestId,
          () async => result = await client!.changeGroup(
            message.groupId,
            message.intent,
          ),
          change: () => result,
        );
      } else if (message is CmdSendSign) {
        try {
          final id = await client!.sendSign(
            message.conversationId,
            message.sign,
            otherMailbox: message.otherMailbox,
            deadline: DateTime.fromMillisecondsSinceEpoch(message.deadlineMs),
          );
          mainSendPort.send(EventMessageSent(message.requestId, id));
        } catch (e) {
          _sendFailure(
            mainSendPort,
            e,
            (error) => EventMessageSendFailed(message.requestId, error),
          );
        }
      } else if (message is CmdSendPicturePiece) {
        try {
          await client!.sendPicturePiece(
            message.conversationId,
            message.bytes,
            turn: message.turn,
          );
          mainSendPort.send(EventMessageSent(message.requestId, ''));
        } catch (e) {
          _sendFailure(
            mainSendPort,
            e,
            (error) => EventMessageSendFailed(message.requestId, error),
          );
        }
      } else if (message is CmdSendPictureReport) {
        try {
          await client!.sendPictureReport(
            message.conversationId,
            message.report,
            turn: message.turn,
            deadline: DateTime.fromMillisecondsSinceEpoch(message.deadlineMs),
          );
          mainSendPort.send(EventMessageSent(message.requestId, ''));
        } catch (e) {
          _sendFailure(
            mainSendPort,
            e,
            (error) => EventMessageSendFailed(message.requestId, error),
          );
        }
      } else if (message is CmdSendPairing) {
        await _runGroupOp(
          mainSendPort,
          message.requestId,
          () => client!.sendPairing(
            message.channelId,
            commit: message.commit,
            nonce: message.nonce,
          ),
        );
      } else if (message is CmdSendGroupHandshake) {
        await _runGroupOp(
          mainSendPort,
          message.requestId,
          () =>
              client!.sendGroupHandshake(message.channelId, message.handshake),
        );
      } else if (message is CmdSendGroupInfoUpdate) {
        await _runGroupOp(
          mainSendPort,
          message.requestId,
          () => client!.sendGroupInfoUpdate(message.groupId, message.label),
        );
      } else if (message is CmdRestoreOutboundHandle) {
        final restore = () async {
          await client!.restoreOutboundHandle(
            OHRegistration(
              ohId: message.ohId,
              keypair: await OHKeypair.fromPrivateKeyBytes(
                Uint8List.fromList(message.privateKeyBytes),
              ),
              expiresAtMs: message.expiresAtMs,
              channelId: message.channelId,
              serverEndpoint: message.serverEndpoint,
              lastCursor: message.lastCursor,
            ),
          );
        }();
        final earlier = restoring;
        restoring = () async {
          await earlier;
          await restore.catchError((Object _) {}); // reported below
        }();
        await restore;
      } else if (message is CmdBeginStateRestore) {
        client!.beginStateRestore();
      } else if (message is CmdCompleteStateRestore) {
        await restoring;
        client!.completeStateRestore();
      }
    } catch (e, stack) {
      RpLog.debug('RedPandaWorker: Error handling command $message: $e');
      RpLog.debug(stack.toString());
    }
  });
}

/// T180: routes the worker isolate's [RpDiag] events to the main isolate.
/// Part of the worker entry point; public so a test worker can use the same
/// wiring.
void installWorkerDiagnostics(SendPort mainSendPort) {
  RpDiag.sink = (event) => mainSendPort.send(EventDiag(event));
}

/// T180: applies a [CmdSetDiagnostics] inside the worker; returns whether
/// [message] was one. Public for the same reason as
/// [installWorkerDiagnostics].
bool handleWorkerDiagnosticsCommand(Object? message) {
  if (message is! CmdSetDiagnostics) return false;
  RpDiag.setEnabled(message.enabled);
  return true;
}

/// Sends the failure of a request with the thrown object itself, so that the
/// caller gets its type and fields. An object that cannot cross the isolate
/// boundary goes as a [StateError] with its text: the request must not hang.
void _sendFailure(
  SendPort mainSendPort,
  Object error,
  IsolateEvent Function(Object error) event,
) {
  try {
    mainSendPort.send(event(error));
  } on ArgumentError {
    mainSendPort.send(event(StateError(error.toString())));
  }
}

/// Runs a group operation and reports its outcome as [EventGroupOpDone].
Future<void> _runGroupOp(
  SendPort mainSendPort,
  int requestId,
  Future<void> Function() op, {
  GroupChangeResult? Function()? change,
}) async {
  try {
    await op();
    mainSendPort.send(EventGroupOpDone(requestId, change: change?.call()));
  } catch (e) {
    _sendFailure(
      mainSendPort,
      e,
      (error) => EventGroupOpDone(requestId, error: error),
    );
  }
}
