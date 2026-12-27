import 'dart:async';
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

  final Handshake _handshake;
  final HandshakeEnvironment _environment;
  final Future<PolicyResult> Function(Uint8List signedPolicy) _judgePolicy;
  final Duration _deadline;
  final void Function(Uint8List frame) write;
  final void Function(SecureChannel channel) onConnected;
  final void Function(Command24 command, Uint8List body) onCommand;
  final void Function(int latencyMs) onLatency;
  final void Function(String reason) onClosed;
  final DateTime Function() _now;
  final TimerFactory _createTimer;

  final FrameReader _reader = FrameReader();

  /// Received bytes are processed, and frames sealed, strictly one after the
  /// other.
  Future<void> _rx = Future.value();
  Future<void> _tx = Future.value();

  SecureChannel? _channel;
  PolicyExchange? _policy;
  int _unsealed = 0;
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

  /// The PING whose PONG is measured.
  DateTime? _latencyFrom;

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

  bool get isConnected => _connected && !_closed;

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

  /// Whether every frame taken by [send] has been written.
  bool get sendIdle => _unsealed == 0;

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
          if (!_closed) write(frame);
        })
        .catchError(_fail);
  }

  /// Takes received bytes. Completes when every complete frame in them has
  /// been processed; the caller stops reading until then.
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
        }
      })
      .catchError(_fail);

  /// Seals [command] and writes it; dropped before the handshake is done and
  /// after the end. A command the app does not send and a body over its limit
  /// are a [StateError].
  void send(Command24 command, [List<int> body = const []]) {
    final channel = _channel;
    if (_closed || channel == null) return;
    channel.checkSendable(command, body.length);
    _unsealed++;
    _tx = _tx
        .then((_) async {
          if (_closed) return;
          final frame = await channel.seal(command, body);
          if (!_closed) write(frame);
          _unsealed--;
        })
        .catchError(_fail);
  }

  /// Ends the connection without calling [onClosed], and erases its keys.
  void dispose() {
    _closed = true;
    _timer?.cancel();
    _policy?.close();
    _handshake.abort();
    _handshake.established?.close();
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
      FrameException() => HandshakeFailure.ofFrameFault(error.fault),
      _ => HandshakeFailure.internalError,
    };
    _failure = failure;
    _close('protocol24_${failure.name}');
  }

  Future<void> _handshakeFrame(Frame frame) async {
    final answer = await _handshake.receive(frame);
    if (_closed) return;
    answer.forEach(write);
    final channel = _handshake.established;
    if (channel == null) return;
    _channel = channel;
    // right behind the own Finished
    _lastPing = _latencyFrom = _now();
    send(Command24.ping);
  }

  Future<void> _trafficFrame(SecureChannel channel, Frame frame) async {
    final received = await channel.open(frame);
    if (_closed) return;
    final now = _lastOpened = _now();
    _probedAt = null;
    if (!_connected) {
      _connected = true;
      _timer?.cancel();
      _lastTick = now;
      _armTick();
      _terms = LinkTerms(
        suite: channel.suite,
        peerSuites: _handshake.peerSuites,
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
      case Command24.pong:
        final from = _latencyFrom;
        _latencyFrom = null;
        if (from != null) onLatency(now.difference(from).inMilliseconds);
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
    final probed = _probedAt;
    if (gap.isNegative || gap > suspensionGap) {
      // The answer to an open PING may be waiting to be read: start over.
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
    send(Command24.ping);
  }
}
