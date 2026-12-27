import 'dart:async';
import 'dart:collection';

import '../../crypto/api/api.dart';
import 'link24.dart';
import 'link_terms.dart';

/// Makes standing connections anew after a new crypto policy, each at a random
/// time. [C] is one connection; a redial of its address makes another one.
///
/// A connection whose suite is refused is gone by the latest of its [delays]
/// after the change, several at once if need be, and finishes what is under
/// way only as far as that time allows. The others take turns, one at a time,
/// without losing what is under way on them.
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

  /// Time since a fixed start, which no clock setting moves.
  final Duration Function() _elapsed;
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

  /// Retired for a refused suite and still finishing, with the next check.
  final Map<C, Timer> _leaving = {};

  /// When the policy last changed.
  Duration? _changed;

  final Map<String, ({int epoch, int count})> _preferences = {};

  /// The one under way, and the timer of its current step.
  C? _current;
  bool _replaced = false;
  Timer? _step;
  bool _closed = false;

  LinkRenewal({
    required this._elapsed,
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

  /// To call when the policy changes, before the connections are considered.
  void policyChanged() => _changed = _elapsed();

  /// To call when [connection] stands, and again when the policy changes; not
  /// for one that has been retired.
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
    var delay = _between(earliest, latest);
    final refused = reason == RenewalReason.suiteRefused;
    // what is left of the time for what is under way
    var room = Duration.zero;
    if (refused) {
      _due.remove(connection);
      // one that stood only after the change has no more time than the others
      final changed = _changed;
      var left = changed == null ? latest : latest - (_elapsed() - changed);
      if (left.isNegative) left = Duration.zero;
      if (delay > left) delay = left;
      room = left - delay;
    }
    _scheduled[connection] = (
      reason: reason,
      timer: _createTimer(delay, () {
        _scheduled.remove(connection);
        if (refused) {
          _leave(connection, room < drainLimit ? room : drainLimit);
          return;
        }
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
    for (final timer in _leaving.values) {
      timer.cancel();
    }
    _leaving.clear();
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
      _drain(connection, drainLimit, (check) => _step = check, () {
        _replaced = true;
        _step = _createTimer(returnLimit, () {
          _finish();
          _next();
        });
        // one that is gone already is redialled as any lost connection
        if (_alive(connection)) _replace(connection);
      });
    }
  }

  /// A connection whose suite is refused does not wait for a turn.
  void _leave(C connection, Duration limit) {
    if (!_alive(connection) ||
        _judge(connection) != RenewalReason.suiteRefused) {
      return;
    }
    _retire(connection);
    _drain(connection, limit, (check) => _leaving[connection] = check, () {
      _leaving.remove(connection);
      if (_alive(connection)) _replace(connection);
    });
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

  /// Calls [then] when nothing is under way on [connection] or it is gone, at
  /// the latest after [limit]. The time is counted in checks, so that setting
  /// the clock changes nothing. [keep] takes the timer of the next check.
  void _drain(
    C connection,
    Duration limit,
    void Function(Timer check) keep,
    void Function() then,
  ) {
    if (_alive(connection) && !_idle(connection) && limit >= drainCheck) {
      keep(
        _createTimer(
          drainCheck,
          () => _drain(connection, limit - drainCheck, keep, then),
        ),
      );
      return;
    }
    then();
  }

  void _finish() {
    _step?.cancel();
    _current = null;
    _replaced = false;
    scheduleMicrotask(_next);
  }
}
