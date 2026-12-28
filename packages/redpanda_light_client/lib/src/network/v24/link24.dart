import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import '../../crypto/identity/identity.dart';
import '../../crypto/policy/policy.dart';
import 'frame_reader.dart';
import 'frame_type.dart';
import 'handshake.dart';
import 'handshake_failure.dart';
import 'link_terms.dart';
import 'policy_exchange.dart';
import 'secure_channel.dart';

typedef TimerFactory = Timer Function(Duration wait, void Function() callback);

/// One protocol-24 connection of the dialing side, without a socket: the
/// handshake, then the traffic. It is fed with the bytes received, writes
/// frames through [write], and ends once, with [onClosed] unless the owner
/// ends it by [dispose].
///
/// The connection counts as established with the first traffic frame of the
/// node, which shows that it has accepted this side.
final class Link24 {
  /// Silence after which a PING asks whether the node is still there.
  static const Duration silenceBeforePing = Duration(seconds: 10);

  /// Silence after such a PING that ends the connection.
  static const Duration silenceAfterPing = Duration(seconds: 30);

  /// How often a PING measures the round trip.
  static const Duration latencyInterval = Duration(seconds: 30);

  /// The period of the liveness check.
  static const Duration tickInterval = Duration(seconds: 5);

  /// A longer gap between two checks means the process did not run.
  static const Duration suspensionGap = Duration(seconds: 15);

  /// How long the node has to take the bytes of one frame.
  static const Duration writeTimeout = Duration(seconds: 30);

  /// With more than this of answers to the node waiting to be taken, no further
  /// frame of it is processed. The value of the node. What the app sends on its
  /// own does not count here: it must not keep the node's frames from being
  /// read.
  static const int backpressureBytes = 64 * 1024;

  /// With more than this waiting, what the app sends ends the connection.
  static const int maxUnwrittenBytes = 4 * 1024 * 1024;

  final Handshake _handshake;
  final HandshakeEnvironment _environment;
  final Future<PolicyResult> Function(Uint8List signedPolicy) _judgePolicy;
  final Duration _deadline;

  /// Writes one frame; completes when the socket has taken its bytes, and is
  /// not called again before.
  final Future<void> Function(Uint8List frame) write;
  final void Function(SecureChannel channel) onConnected;
  final void Function(Command24 command, Uint8List body) onCommand;
  final void Function(int latencyMs) onLatency;
  final void Function(String reason) onClosed;
  final DateTime Function() _now;
  final TimerFactory _createTimer;

  final FrameReader _reader = FrameReader();

  /// Received bytes are processed strictly one after the other.
  Future<void> _rx = Future.value();

  /// The frames to seal and write, in this order, by one loop, which runs while
  /// [_draining]. Not a chain of futures: a stack trace taken in one walks all
  /// that wait behind it.
  final Queue<({int size, Future<Uint8List> Function() frame, bool reply})>
  _tx = Queue();
  bool _draining = false;

  /// The bytes of the frames not yet taken, and of those that answer the node.
  int _unwritten = 0;
  int _unwrittenReplies = 0;

  /// Completes when [_unwrittenReplies] is within [backpressureBytes] again, or
  /// at the end.
  Completer<void>? _replyRoom;

  /// Since when the socket has not taken the frame being written, and what
  /// completes when it has, or at the end.
  DateTime? _writingSince;
  Completer<void>? _taken;

  SecureChannel? _channel;
  PolicyExchange? _policy;
  bool _penalized = false;
  Timer? _timer;
  bool _closed = false;
  bool _connected = false;
  HandshakeFailure? _failure;

  late DateTime _lastOpened;
  late DateTime _lastTick;
  late DateTime _lastPing;

  /// When the PING that has to end the silence went out.
  DateTime? _probedAt;

  /// The PING whose PONG is measured: the last one. The PONGs come in the
  /// order of the PINGs, so it is the one that leaves none unanswered.
  DateTime? _latencyFrom;
  int _unansweredPings = 0;

  /// Whether the times have been started over after a gap and nothing has
  /// been opened since.
  bool _startedOver = false;

  Link24({
    required HandshakeEnvironment environment,
    Fingerprint? expectedFingerprint,
    // Judges a policy asked for over the standing connection; by default as
    // one of the handshake.
    Future<PolicyResult> Function(Uint8List signedPolicy)? judgePolicy,
    required this.write,
    required this.onConnected,
    required this.onCommand,
    required this.onLatency,
    required this.onClosed,
    required this._now,
    TimerFactory? createTimer,
  }) : _handshake = Handshake(
         environment,
         expectedFingerprint: expectedFingerprint,
       ),
       _environment = environment,
       _judgePolicy = judgePolicy ?? environment.acceptPolicy,
       _deadline = Duration(
         seconds: environment.registry.handshakeLimits.deadlineSeconds,
       ),
       _createTimer = createTimer ?? Timer.new;

  /// Whether a PING of the node has been answered.
  bool get pongSent => _pongSent;
  bool _pongSent = false;

  /// Why the connection ended by a rule; null if it did not.
  HandshakeFailure? get failure => _failure;

  /// Whether the node has answered with an `Alert`, which is not
  /// authenticated.
  bool get alerted => _handshake.alerted;

  /// The policy epoch of the own hello; 0 before it.
  int get heldEpoch => _handshake.ownEpoch;

  /// What the handshake has agreed on; null before the connection stands.
  LinkTerms? get terms => _terms;
  LinkTerms? _terms;

  /// Whether the node has delivered a policy that is at fault.
  bool get penalized => _penalized;

  /// Whether the socket has taken every frame of [send].
  bool get sendIdle => _unwritten == 0;

  /// The policy in force has changed; tells the node.
  void policyChanged() => _policy?.policyChanged();

  /// Sends the hello and starts the deadline; to call once, when the
  /// connection stands.
  void start() {
    _timer = _createTimer(_deadline, () => _close('handshake_timeout'));
    final hello = _handshake.start();
    _rx = _rx
        .then((_) async {
          final frame = await hello;
          if (!_closed) _queueFrame(frame);
        })
        .catchError(_fail);
  }

  /// Takes received bytes. Completes when every complete frame in them has
  /// been processed; with more than [backpressureBytes] of answers waiting, not
  /// before the node has taken enough of them. The caller stops reading until
  /// then.
  Future<void> receive(List<int> bytes) => _rx = _rx
      .then((_) async {
        if (_closed) return;
        _reader.feed(bytes);
        while (!_closed) {
          // The state after one frame decides how the next one is judged.
          final channel = _channel;
          final frame = _reader.next(
            accepts: channel?.accepts ?? _handshake.accepts,
            maxLength: channel?.maximumLength ?? _handshake.maximumLength,
            minLength: channel?.minimumLength ?? _handshake.minimumLength,
          );
          if (frame == null) break;
          if (channel == null) {
            await _handshakeFrame(frame);
          } else {
            await _trafficFrame(channel, frame);
          }
          if (_unwrittenReplies > backpressureBytes && !_closed) {
            await (_replyRoom = Completer<void>()).future;
          }
        }
      })
      .catchError(_fail);

  /// Seals [command] and writes it; dropped before the handshake is done,
  /// after the end and with [maxUnwrittenBytes] waiting. False if dropped. A
  /// command the app does not send and a body over its limit are a
  /// [StateError].
  bool send(Command24 command, [List<int> body = const []]) {
    final channel = _channel;
    if (_closed || channel == null) return false;
    channel.checkSendable(command, body.length);
    if (_unwritten > maxUnwrittenBytes) {
      // not from inside the call of the sender
      scheduleMicrotask(() => _close('protocol24_write_queue_full'));
      return false;
    }
    _queue(
      // as on the wire, with the tag
      frameHeaderLength + body.length + channel.minimumLength(command.byte),
      () => channel.seal(command, body),
      reply: command == Command24.pong || command == Command24.policyAnswer,
    );
    return true;
  }

  void _queueFrame(Uint8List frame) => _queue(frame.length, () async => frame);

  void _queue(
    int size,
    Future<Uint8List> Function() frame, {
    bool reply = false,
  }) {
    _unwritten += size;
    if (reply) _unwrittenReplies += size;
    _tx.add((size: size, frame: frame, reply: reply));
    if (_draining) return;
    _draining = true;
    // not from inside the call of the sender
    scheduleMicrotask(_drain);
  }

  Future<void> _drain() async {
    while (_tx.isNotEmpty) {
      final (:size, :frame, :reply) = _tx.removeFirst();
      try {
        final bytes = await frame();
        if (_closed) break;
        _writingSince = _now();
        final taken = _taken = Completer<void>();
        void done([Object? _]) {
          if (!taken.isCompleted) taken.complete();
        }

        // a failed write is the socket's to report
        unawaited(write(bytes).then(done, onError: done));
        await taken.future;
        _writingSince = null;
        _unwritten -= size;
        if (reply) _unwrittenReplies -= size;
        if (_unwrittenReplies <= backpressureBytes) _makeRoom();
      } catch (error, trace) {
        _fail(error, trace);
      }
    }
    _draining = false;
  }

  void _makeRoom() {
    _replyRoom?.complete();
    _replyRoom = null;
  }

  /// Ends the connection without calling [onClosed], and erases its keys.
  void dispose() {
    _closed = true;
    _tx.clear();
    _timer?.cancel();
    _policy?.close();
    _handshake.abort();
    _handshake.established?.close();
    final taken = _taken;
    if (taken != null && !taken.isCompleted) taken.complete();
    _makeRoom();
  }

  void _close(String reason) {
    if (_closed) return;
    dispose();
    onClosed(reason);
  }

  void _fail(Object error, StackTrace _) {
    // what closing has broken under a running step is no failure
    if (_closed) return;
    final failure = switch (error) {
      HandshakeException() => error.failure,
      FrameException() => _frameFailure(error.fault),
      _ => HandshakeFailure.internalError,
    };
    _failure = failure;
    _close('protocol24_${failure.name}');
  }

  HandshakeFailure _frameFailure(FrameFault fault) {
    if (_channel != null) return HandshakeFailure.ofFrameFault(fault);
    // the handshake records it, so that both name the same
    _handshake.refuseFrame(fault);
    return _handshake.failure!;
  }

  Future<void> _handshakeFrame(Frame frame) async {
    final answer = await _handshake.receive(frame);
    if (_closed) return;
    answer.forEach(_queueFrame);
    final channel = _handshake.established;
    if (channel == null) return;
    _channel = channel;
    // right behind the own Finished
    _ping(_now());
  }

  Future<void> _trafficFrame(SecureChannel channel, Frame frame) async {
    final received = await channel.open(frame);
    if (_closed) return;
    final now = _lastOpened = _now();
    _probedAt = null;
    _startedOver = false;
    if (!_connected) {
      _connected = true;
      _timer?.cancel();
      _lastTick = now;
      _armTick();
      _terms = LinkTerms(
        suite: channel.suite,
        peerSuites: _handshake.peerSuites,
        acceptedSuites: _handshake.acceptedSuites,
        ownEpoch: _handshake.ownEpoch,
        peerEpoch: _handshake.peerEpoch,
        signatureAlgorithms: [
          for (final key in channel.bundle.content.sigKeys) key.alg,
        ],
      );
      final policy = _policy = _newPolicyExchange();
      onConnected(channel);
      if (!_closed) policy.connected();
    }
    if (received == null || _closed) return;
    switch (received.command) {
      case Command24.ping:
        send(Command24.pong);
        _pongSent = true;
      case Command24.pong:
        // one that nobody asked for would let the count go below zero
        if (_unansweredPings == 0) break;
        final from = _latencyFrom;
        if (--_unansweredPings != 0 || from == null) break;
        _latencyFrom = null;
        // not the time across a suspension or a clock that was set
        final took = now.difference(from);
        if (!took.isNegative && took <= silenceAfterPing) {
          onLatency(took.inMilliseconds);
        }
      case Command24.policyAnnounce ||
          Command24.policyRequest ||
          Command24.policyAnswer:
        _policy!.receive(received.command, received.body);
      default:
        onCommand(received.command, received.body);
    }
  }

  PolicyExchange _newPolicyExchange() => PolicyExchange(
    ownHelloEpoch: _handshake.ownEpoch,
    peerHelloEpoch: _handshake.peerEpoch,
    current: _environment.currentPolicy,
    judge: _judgePolicy,
    send: send,
    penalize: () {
      _penalized = true;
      _close('protocol24_policy_penalty');
    },
    now: _now,
    createTimer: _createTimer,
  );

  void _armTick() => _timer = _createTimer(tickInterval, _tick);

  void _tick() {
    if (_closed) return;
    final now = _now();
    final gap = now.difference(_lastTick);
    _lastTick = now;
    // once only: a device that always runs its timers late closes too
    final startOver = !_startedOver && (gap.isNegative || gap > suspensionGap);
    if (startOver) _startedOver = true;
    final writing = _writingSince;
    final probed = _probedAt;
    if (writing != null) {
      if (startOver) {
        _writingSince = now;
      } else if (now.difference(writing) >= writeTimeout) {
        _close('protocol24_write_stalled');
        return;
      }
      // no silence of the node while a PING may be stuck behind what it has
      // yet to take
      _probedAt = null;
    } else if (startOver) {
      // The answer to an open PING may be waiting to be read.
      _probe(now);
    } else if (probed != null) {
      if (now.difference(probed) >= silenceAfterPing) {
        _close('protocol24_silent');
        return;
      }
    } else if (now.difference(_lastOpened) >= silenceBeforePing) {
      _probe(now);
    } else if (now.difference(_lastPing) >= latencyInterval) {
      _ping(now);
    }
    _armTick();
  }

  void _probe(DateTime now) {
    _probedAt = now;
    _ping(now);
  }

  void _ping(DateTime now) {
    _lastPing = _latencyFrom = now;
    _unansweredPings++;
    send(Command24.ping);
  }
}
