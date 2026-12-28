import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import '../../crypto/identity/identity.dart';
import '../../generated/crypto.pb.dart';
import 'link24.dart' show TimerFactory;

/// What a peer list says about an identity: the highest `seq` of its key
/// bundle that the sender knows, 0 for none. Never proof.
typedef BundleHint = ({Fingerprint fingerprint, int seq});

/// Collects the verified key bundles of possible hops (MS-CA spec §3.2) over
/// the connections [C] of the protocol-24 client: those of the connected nodes
/// and of the identities their peer lists name. Which bundle is taken is up to
/// the [BundleVerifier] alone, which also caches and reports it.
///
/// One request is open per connection and per identity. Requests go out one at
/// a time, [spacing] apart. Without a connection there is no timer.
final class HopBundles<C extends Object> {
  /// With this many usable bundles no missing one is asked for.
  static const int target = 32;

  /// How long a request is open (`KeyBundleRequest` in `crypto.proto`).
  static const Duration answerDeadline = Duration(seconds: 10);

  /// The pause between two requests.
  static const Duration spacing = Duration(seconds: 1);

  /// How often it is looked for expired bundles and ended pauses.
  static const Duration idleInterval = Duration(minutes: 1);

  /// The pause after the first unsuccessful request for an identity; it
  /// doubles with each further one, up to [maxPause].
  static const Duration firstPause = Duration(minutes: 1);
  static const Duration maxPause = Duration(hours: 1);

  /// A bundle that ends sooner is asked for again and does not count towards
  /// [target].
  static const Duration expiryMargin = Duration(days: 1);

  /// Hints kept of one node, and nodes whose hints are kept: together the
  /// bound on the hints.
  static const int maxHintsPerNode = 200;
  static const int maxHintingNodes = 8;

  /// Pauses remembered.
  static const int maxPauses = 2048;

  /// A connection that has delivered this many bundles with a bad signature
  /// within a day is not asked for the rest of it.
  static const int maxBadSignatures = 3;

  final BundleVerifier _bundles;
  final int Function() _unixSeconds;
  final Duration Function() _elapsed;
  final TimerFactory _createTimer;
  final int _dailyLimit;
  final bool Function(Fingerprint) _isOwn;
  final bool Function(C) _usable;
  final void Function(C, Uint8List) _send;

  final Map<C, _Connection> _connections = {};

  /// By the node that named them, the one heard last at the end.
  final Map<Fingerprint, Map<Fingerprint, int>> _hints = {};

  final Map<Fingerprint, _Pause> _pauses = {};

  Timer? _timer;
  Duration _due = Duration.zero;
  bool _stepping = false;
  bool _closed = false;

  HopBundles({
    required this._bundles,
    required this._unixSeconds,
    required this._elapsed,
    required this._createTimer,
    required this._dailyLimit,
    required this._isOwn,
    required this._usable,
    required this._send,
  });

  /// The verified, unexpired and policy-accepted bundles known now.
  Map<Fingerprint, VerifiedBundle> get view => Map.unmodifiable({
    for (final fingerprint in _bundles.cachedFingerprints)
      if (!_isOwn(fingerprint)) fingerprint: ?_bundles.peek(fingerprint),
  });

  /// The number of hints held.
  int get hintCount => _hints.values.fold(0, (sum, of) => sum + of.length);

  /// A connection to the authenticated [node] stands.
  void connected(C connection, Fingerprint node) {
    if (_closed) return;
    _connections.putIfAbsent(connection, () => _Connection(node, _elapsed()));
    _wake(spacing);
  }

  void closed(C connection) {
    final gone = _connections.remove(connection);
    if (gone == null) return;
    final open = gone.open;
    if (open != null && !open.judging) {
      open.timer.cancel();
      // no pause, but another connection is asked first
      _pauseOf(open.fingerprint).asked = gone.node;
    }
    if (_connections.isEmpty) {
      _timer?.cancel();
      _timer = null;
    } else {
      _wake(spacing);
    }
  }

  /// A peer list of [connection] has named these identities.
  void hinted(C connection, List<BundleHint> hints) {
    final from = _connections[connection];
    if (_closed || from == null) return;
    final of = _hints.remove(from.node) ?? <Fingerprint, int>{};
    for (final hint in hints) {
      if (_isOwn(hint.fingerprint)) continue;
      final known = of.remove(hint.fingerprint) ?? 0;
      of[hint.fingerprint] = math.max(known, hint.seq);
      if (of.length > maxHintsPerNode) of.remove(of.keys.first);
    }
    _hints[from.node] = of;
    if (_hints.length > maxHintingNodes) _hints.remove(_hints.keys.first);
    _wake(spacing);
  }

  /// The body of a `KeyBundleAnswer` of [connection]. One that does not belong
  /// to its open request is skipped.
  Future<void> answer(C connection, Uint8List body) async {
    final from = _connections[connection];
    final open = from?.open;
    if (_closed || from == null || open == null || open.judging) return;
    final KeyBundleAnswer answer;
    try {
      answer = KeyBundleAnswer.fromBuffer(body);
      if (Fingerprint(Uint8List.fromList(answer.fingerprint)) !=
          open.fingerprint) {
        return;
      }
    } catch (_) {
      return;
    }
    // the timer may run late
    if (_elapsed() - open.sent >= answerDeadline) {
      _expire(from, open);
      return;
    }
    open.timer.cancel();
    var success = false;
    if (answer.signedKeyBundle.isEmpty) {
      // does not count towards the daily limit
      from.fetched--;
    } else {
      open.judging = true;
      try {
        final bundle = await _bundles.verifyRequested(
          answer.signedKeyBundle,
          open.fingerprint,
        );
        success =
            !_expiring(bundle) &&
            bundle.content.seq >= _hintedSeq(open.fingerprint);
      } on BundleException catch (e) {
        if (e.reason == BundleReason.anchorSignature) from.badSignatures++;
      } catch (_) {
        // counts as an unsuccessful request
      }
    }
    if (_closed) return;
    from.open = null;
    if (success) {
      _pauses.remove(open.fingerprint);
    } else {
      _failed(open.fingerprint, from.node);
    }
    _wake(spacing);
  }

  void close() {
    _closed = true;
    _timer?.cancel();
    for (final connection in _connections.values) {
      connection.open?.timer.cancel();
    }
    _connections.clear();
  }

  void _expire(_Connection from, _Request open) {
    open.timer.cancel();
    from.open = null;
    _failed(open.fingerprint, from.node);
    _wake(spacing);
  }

  _Pause _pauseOf(Fingerprint fingerprint) {
    final pause = _pauses[fingerprint] ??= _Pause();
    if (_pauses.length > maxPauses) _pauses.remove(_pauses.keys.first);
    return pause;
  }

  void _failed(Fingerprint fingerprint, Fingerprint node) {
    final pause = _pauseOf(fingerprint);
    var wait = firstPause * (1 << math.min(pause.failures, 16));
    if (wait > maxPause) wait = maxPause;
    pause
      ..failures += 1
      ..until = _elapsed() + wait
      ..asked = node;
  }

  int _hintedSeq(Fingerprint fingerprint) =>
      _hints.values.fold(0, (seq, of) => math.max(seq, of[fingerprint] ?? 0));

  bool _expiring(VerifiedBundle bundle) =>
      bundle.content.notAfter - _unixSeconds() <= expiryMargin.inSeconds;

  /// The connected nodes, then the hints, one of each node in turn.
  Set<Fingerprint> _wanted() {
    final wanted = {for (final c in _connections.values) c.node};
    final lists = [for (final of in _hints.values) of.keys.toList()];
    for (var i = 0; i < maxHintsPerNode; i++) {
      for (final list in lists) {
        if (i < list.length) wanted.add(list[i]);
      }
    }
    return wanted..removeWhere(_isOwn);
  }

  void _wake(Duration wait) {
    if (_closed || _connections.isEmpty) return;
    final due = _elapsed() + wait;
    if (_timer != null && _due <= due) return;
    _timer?.cancel();
    _due = due;
    _timer = _createTimer(wait, () {
      _timer = null;
      unawaited(_step());
    });
  }

  /// Sends the next request, if one is due.
  Future<void> _step() async {
    if (_stepping) return _wake(spacing);
    _stepping = true;
    try {
      final asked = {for (final c in _connections.values) ?c.open?.fingerprint};
      final due = <(Fingerprint, VerifiedBundle?)>[];
      for (final fingerprint in _wanted()) {
        if (asked.contains(fingerprint)) continue;
        var held = _bundles.peek(fingerprint);
        if (held == null) {
          held = await _bundles.find(fingerprint);
          if (_closed) return;
          // stored bytes have just been verified: one of them per step
          if (held != null) return _wake(spacing);
        }
        final pause = _pauses[fingerprint];
        if (pause != null && _elapsed() < pause.until) continue;
        if (held == null ||
            _expiring(held) ||
            held.content.seq < _hintedSeq(fingerprint)) {
          due.add((fingerprint, held));
        }
      }
      final full = view.values.where((b) => !_expiring(b)).length >= target;
      for (final (fingerprint, held) in due) {
        // at the target only what counts towards it is renewed
        if (full && (held == null || _expiring(held))) continue;
        final connection = _connectionFor(fingerprint);
        if (connection == null) continue;
        _ask(connection, fingerprint);
        return _wake(spacing);
      }
      _wake(idleInterval);
    } finally {
      _stepping = false;
    }
  }

  /// A free connection within its daily limit, another one than was asked for
  /// this identity last if there is any.
  C? _connectionFor(Fingerprint fingerprint) {
    final last = _pauses[fingerprint]?.asked;
    final now = _elapsed();
    C? again;
    var others = false;
    for (final MapEntry(key: connection, value: state)
        in _connections.entries) {
      if (!_usable(connection)) continue;
      // days count from the start of the connection
      final day = (now - state.since).inHours ~/ 24;
      if (day != state.day) {
        state
          ..day = day
          ..fetched = 0
          ..badSignatures = 0;
      }
      if (state.fetched >= _dailyLimit ||
          state.badSignatures >= maxBadSignatures) {
        continue;
      }
      if (state.node != last) {
        others = true;
        if (state.open == null) return connection;
      } else if (state.open == null) {
        again = connection;
      }
    }
    return others ? null : again;
  }

  void _ask(C connection, Fingerprint fingerprint) {
    final state = _connections[connection]!;
    late final _Request request;
    request = _Request(
      fingerprint,
      _elapsed(),
      _createTimer(answerDeadline, () {
        if (identical(state.open, request)) _expire(state, request);
      }),
    );
    state
      ..open = request
      ..fetched += 1;
    _send(
      connection,
      KeyBundleRequest(fingerprint: fingerprint.bytes).writeToBuffer(),
    );
  }
}

/// What one connection has been asked.
final class _Connection {
  _Connection(this.node, this.since);

  final Fingerprint node;
  final Duration since;
  _Request? open;
  int day = 0;
  int fetched = 0;
  int badSignatures = 0;
}

final class _Request {
  _Request(this.fingerprint, this.sent, this.timer);

  final Fingerprint fingerprint;
  final Duration sent;
  final Timer timer;

  /// Its answer is being verified.
  bool judging = false;
}

final class _Pause {
  int failures = 0;
  Duration until = Duration.zero;

  /// The node asked last.
  Fingerprint? asked;
}
