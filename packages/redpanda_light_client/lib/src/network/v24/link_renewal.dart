import 'dart:async';
import 'dart:collection';

import '../../crypto/api/api.dart';
import 'link24.dart';
import 'link_terms.dart';

/// Makes standing connections anew after a new crypto policy, each at a random
/// time, one at a time, and without losing what is under way on them. [C] is
/// one connection; a redial of its address makes another one.
final class LinkRenewal<C extends Object> {
  /// The earliest and latest moment of the renewal for each reason.
  static const Map<RenewalReason, (Duration, Duration)> delays = {
    RenewalReason.suiteRefused: (Duration(seconds: 5), Duration(seconds: 20)),
    // the node has a minute to sign a new bundle
    RenewalReason.signaturesRefused: (
      Duration(seconds: 65),
      Duration(seconds: 80),
    ),
    RenewalReason.suitePreference: (
      Duration(seconds: 10),
      Duration(seconds: 120),
    ),
  };

  /// Renewals for another first choice of one address under one epoch, as a
  /// node that stays behind would get the same suite again.
  static const int maxPreferenceRenewals = 2;

  /// How long a connection may take to finish what is under way.
  static const Duration drainLimit = Duration(seconds: 10);

  static const Duration drainCheck = Duration(milliseconds: 250);

  /// How long the next renewal waits for the previous address to be back.
  static const Duration returnLimit = Duration(seconds: 15);

  final DateTime Function() _now;
  final TimerFactory _createTimer;
  final RandomSource _random;
  final int Function() _epoch;
  final RenewalReason? Function(C connection) _judge;
  final String Function(C connection) _addressOf;
  final bool Function(C connection) _alive;

  /// Whether nothing is waiting to be sent or answered.
  final bool Function(C connection) _idle;

  /// The connection is to take nothing new from now on.
  final void Function(C connection) _retire;

  /// Closes the connection and dials its address again, holding nothing
  /// against it.
  final void Function(C connection) _replace;

  final Map<C, ({RenewalReason reason, Timer timer})> _scheduled = {};

  /// Due, waiting for their turn.
  final Queue<C> _due = Queue();

  final Map<String, ({int epoch, int count})> _preferences = {};

  /// The one under way, and the timer of its current step.
  C? _current;
  bool _replaced = false;
  Timer? _step;
  bool _closed = false;

  LinkRenewal({
    required this._now,
    required this._createTimer,
    required this._random,
    required this._epoch,
    required this._judge,
    required this._addressOf,
    required this._alive,
    required this._idle,
    required this._retire,
    required this._replace,
  });

  /// To call when [connection] stands, and again when the policy changes.
  void consider(C connection) {
    if (_closed) return;
    final current = _current;
    if (_replaced &&
        current != null &&
        !identical(current, connection) &&
        _addressOf(current) == _addressOf(connection)) {
      _finish();
    }
    final reason = _judge(connection);
    final scheduled = _scheduled[connection];
    // the time drawn for it stays
    if (scheduled != null && scheduled.reason == reason) return;
    scheduled?.timer.cancel();
    _scheduled.remove(connection);
    if (reason == null) return;
    final (earliest, latest) = delays[reason]!;
    _scheduled[connection] = (
      reason: reason,
      timer: _createTimer(_between(earliest, latest), () {
        _scheduled.remove(connection);
        if (!_due.contains(connection)) _due.add(connection);
        _next();
      }),
    );
  }

  void close() {
    _closed = true;
    _step?.cancel();
    for (final entry in _scheduled.values) {
      entry.timer.cancel();
    }
    _scheduled.clear();
    _due.clear();
  }

  Duration _between(Duration earliest, Duration latest) {
    final bytes = _random.bytes(4);
    final number = bytes[0] << 24 | bytes[1] << 16 | bytes[2] << 8 | bytes[3];
    final span = (latest - earliest).inMilliseconds;
    return earliest + Duration(milliseconds: number % (span + 1));
  }

  void _next() {
    while (!_closed && _current == null && _due.isNotEmpty) {
      final connection = _due.removeFirst();
      // what made it due may be gone by now
      final reason = _alive(connection) ? _judge(connection) : null;
      if (reason == null) continue;
      if (reason == RenewalReason.suitePreference && !_count(connection)) {
        continue;
      }
      _current = connection;
      _replaced = false;
      _retire(connection);
      _drain(connection, _now().add(drainLimit));
    }
  }

  bool _count(C connection) {
    final address = _addressOf(connection);
    final epoch = _epoch();
    final before = _preferences[address];
    final count = before?.epoch == epoch ? before!.count : 0;
    if (count >= maxPreferenceRenewals) return false;
    _preferences[address] = (epoch: epoch, count: count + 1);
    return true;
  }

  void _drain(C connection, DateTime until) {
    if (_alive(connection) && !_idle(connection) && _now().isBefore(until)) {
      _step = _createTimer(drainCheck, () => _drain(connection, until));
      return;
    }
    _replaced = true;
    _step = _createTimer(returnLimit, () {
      _finish();
      _next();
    });
    // one that is gone already is redialled as any lost connection
    if (_alive(connection)) _replace(connection);
  }

  void _finish() {
    _step?.cancel();
    _current = null;
    _replaced = false;
    scheduleMicrotask(_next);
  }
}
