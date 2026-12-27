import 'dart:async';
import 'dart:typed_data';

import '../../crypto/policy/policy.dart';
import '../../crypto/proto/proto.dart';
import 'frame_type.dart';
import 'link24.dart';

/// How the crypto policy spreads over one connection (the comments on
/// `PolicyAnnounce` and `PolicyAnswer` in `crypto.proto`): what each side has
/// named, the one open request and what was delivered. Nothing is kept beyond
/// the connection. Java: `im.redpanda.transport.PolicyExchangeV24`.
final class PolicyExchange {
  /// How long a request is open.
  static const Duration answerDeadline = Duration(seconds: 15);

  /// How long after an unsuccessful try the next request waits.
  static const Duration pause = Duration(seconds: 65);

  /// How long after a delivery the same epoch is delivered again at the
  /// earliest.
  static const Duration repeat = Duration(seconds: 60);

  /// Deliveries of one epoch, the first one included.
  static const int maxDeliveries = 5;

  /// The policy epochs of the two hellos of the handshake.
  final int ownHelloEpoch;
  final int peerHelloEpoch;

  final AppliedPolicy Function() _current;

  /// Judges a delivered policy and applies it if it is newer.
  final Future<PolicyResult> Function(Uint8List signedPolicy) _judge;
  final void Function(Command24 command, List<int> body) _send;

  /// Ends the connection: the node has delivered a policy that is at fault.
  final void Function() _penalize;
  final DateTime Function() _now;
  final TimerFactory _createTimer;

  /// The highest epoch the node has named.
  int _peerEpoch;

  /// The highest epoch announced to the node.
  int _announced = 0;

  /// The epoch of the open request, 0 if none is open.
  int _requested = 0;

  /// An answer to the open request is being judged.
  bool _judging = false;

  /// The end of the open request or of the pause; never both at once.
  Timer? _timer;
  bool _paused = false;

  int _deliveredEpoch = 0;
  DateTime? _deliveredAt;
  int _deliveries = 0;
  bool _closed = false;

  PolicyExchange({
    required this.ownHelloEpoch,
    required this.peerHelloEpoch,
    required this._current,
    required this._judge,
    required this._send,
    required this._penalize,
    required this._now,
    required this._createTimer,
  }) : _peerEpoch = peerHelloEpoch;

  /// The connection stands: what the handshake has left open.
  void connected() {
    final own = _current().epoch;
    if (own > peerHelloEpoch || own > ownHelloEpoch) _announce(own);
    _askIfDue();
  }

  /// Another policy is in effect.
  void policyChanged() {
    final own = _current().epoch;
    if (own > _announced) _announce(own);
    _askIfDue();
  }

  /// One of the three policy messages of the node. A body that cannot be read
  /// is skipped.
  void receive(Command24 command, Uint8List body) {
    if (_closed) return;
    try {
      switch (command) {
        case Command24.policyAnnounce:
          final epoch = WirePolicyAnnounce.parse(body).epoch;
          // a uint64 from 2^63 on is negative here
          if (epoch <= _peerEpoch) return;
          _peerEpoch = epoch;
          _askIfDue();
        case Command24.policyRequest:
          _deliver();
        case Command24.policyAnswer:
          if (_requested == 0 || _judging) return;
          _take(WirePolicyAnswer.parse(body).signedPolicy);
        default:
      }
    } on MalformedCryptoMessageException {
      return;
    }
  }

  void close() {
    _closed = true;
    _timer?.cancel();
  }

  void _announce(int epoch) {
    if (_closed) return;
    _announced = epoch;
    _send(Command24.policyAnnounce, WirePolicyAnnounce(epoch).encode());
  }

  void _askIfDue() {
    if (_closed || _requested != 0 || _paused) return;
    if (_peerEpoch <= _current().epoch) return;
    _requested = _peerEpoch;
    _timer = _createTimer(answerDeadline, () {
      // an answer that is being judged has arrived in time
      if (_judging) return;
      _requested = 0;
      _pause();
    });
    _send(Command24.policyRequest, const []);
  }

  void _pause() {
    _paused = true;
    _timer = _createTimer(pause, () {
      _paused = false;
      _askIfDue();
    });
  }

  void _deliver() {
    final policy = _current();
    if (policy.epoch <= peerHelloEpoch) return;
    final now = _now();
    if (policy.epoch == _deliveredEpoch) {
      if (_deliveries >= maxDeliveries ||
          now.difference(_deliveredAt!) < repeat) {
        return;
      }
      _deliveries++;
    } else {
      _deliveredEpoch = policy.epoch;
      _deliveries = 1;
    }
    _deliveredAt = now;
    _send(
      Command24.policyAnswer,
      WirePolicyAnswer(policy.signedPolicy).encode(),
    );
  }

  /// Judges the answer beside the connection; the request stays open for it.
  void _take(Uint8List signedPolicy) {
    _judging = true;
    unawaited(
      _judge(signedPolicy).then(
        _judged,
        onError: (Object _) =>
            _judged(const PolicyResult(PolicyDecision.notStored, 0)),
      ),
    );
  }

  void _judged(PolicyResult result) {
    if (_closed) return;
    final requested = _requested;
    _requested = 0;
    _judging = false;
    _timer?.cancel();
    final decision = result.decision;
    final unsuccessful =
        decision == PolicyDecision.notStored ||
        decision == PolicyDecision.wrongRoot ||
        decision == PolicyDecision.tooLarge;
    // The node's epoch never falls within a connection, and what it delivers
    // is well formed and signed.
    if (!unsuccessful &&
        decision != PolicyDecision.superseded &&
        (decision == PolicyDecision.malformed ||
            decision == PolicyDecision.signatureShape ||
            decision == PolicyDecision.badSignature ||
            result.epoch < requested)) {
      _penalize();
      return;
    }
    final own = _current().epoch;
    // nothing came of it and nothing higher was announced: asking at once
    // would repeat it
    if (unsuccessful || (_peerEpoch > own && _peerEpoch <= requested)) {
      _pause();
    } else {
      _askIfDue();
    }
  }
}
