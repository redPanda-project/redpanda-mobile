import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../../crypto/identity/identity.dart';
import '../../crypto/proto/proto.dart';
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
///
/// A missing or ending bundle is asked for at the identity itself if it is
/// connected, then at a node that named it, then at the others, at each of them
/// once before the first one again. A bundle that is held and only named with
/// a higher `seq` is asked for at the node that named that `seq`.
final class HopBundles<C extends Object> {
  /// With this many usable bundles no missing one is asked for. Of what one
  /// connected node names, only [nodeShare] count towards it while another one
  /// has names that are not fetched; from `target + nodeShare` usable ones on
  /// none is asked for.
  static const int target = 32;
  static const int nodeShare = target ~/ 2;

  /// How long a request is open (`KeyBundleRequest` in `crypto.proto`).
  static const Duration answerDeadline = Duration(seconds: 10);

  /// The pause between two requests.
  static const Duration spacing = Duration(seconds: 1);

  /// The longest sleep without a request. What time makes due is waited for,
  /// but the wall clock can run apart from the timers (sleeping device, clock
  /// set), and a bundle can be dropped from the cache in the meantime.
  static const Duration maxSleep = Duration(hours: 1);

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

  /// Requests of one connection within a day for a newer `seq` of a bundle
  /// that is held. They count towards the daily limit as well.
  static const int maxSeqRequests = 16;

  /// After this many answers that did not bear out its `seq`, the `seq` hints
  /// of a connection are left aside.
  static const int maxUnmetHints = 3;

  /// Nodes remembered as asked for one identity.
  static const int maxTried = 16;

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

  /// By the node that named them, the one heard last at the end: each identity
  /// with the `seq` that node has named, 0 for none.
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

  /// The nodes a connection stands to.
  Set<Fingerprint> get connectedNodes => {
    for (final connection in _connections.values) connection.node,
  };

  /// The nodes whose peer lists named [fingerprint], as far as hints are held.
  Set<Fingerprint> namedBy(Fingerprint fingerprint) => {
    for (final MapEntry(:key, :value) in _hints.entries)
      if (value.containsKey(fingerprint)) key,
  };

  /// The number of hints held.
  int get hintCount => _hints.values.fold(0, (sum, of) => sum + of.length);

  /// The number of connections and whether the step timer runs.
  @visibleForTesting
  ({int connections, bool timer}) get activity =>
      (connections: _connections.length, timer: _timer?.isActive ?? false);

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
      _tried(_pauseOf(open.fingerprint), gone.node);
    }
    // a `seq` hint lasts as long as its node is connected
    if (!_connections.values.any((c) => c.node == gone.node)) {
      _hints[gone.node]?.updateAll((_, _) => 0);
    }
    if (_connections.isEmpty) {
      _timer?.cancel();
      _timer = null;
    } else {
      _wake(spacing);
    }
  }

  /// Another policy is in effect: other bundles may be acceptable now.
  void policyChanged() => _wake(spacing);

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
    final WireKeyBundleAnswer answer;
    try {
      answer = WireKeyBundleAnswer.parse(body);
      if (Fingerprint(answer.fingerprint) != open.fingerprint) {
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
    var answered = 0;
    if (answer.signedKeyBundle.isEmpty) {
      // does not count towards the daily limit
      if (from.day == open.day) from.fetched--;
    } else {
      open.judging = true;
      try {
        final bundle = await _bundles.verifyRequested(
          answer.signedKeyBundle,
          open.fingerprint,
        );
        // a newer `seq` named elsewhere is asked for there
        success = !_expiring(bundle);
        answered = bundle.content.seq;
      } on BundleException catch (e) {
        if (e.reason == BundleReason.anchorSignature) from.badSignatures++;
      } catch (_) {
        // counts as an unsuccessful request
      }
    }
    if (_closed) return;
    from.open = null;
    _settle(from, open, success: success, answered: answered);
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
    _settle(from, open, success: false);
  }

  /// Books the end of a request; [answered] is the `seq` of the bundle it has
  /// brought, 0 for none. One for a newer `seq` that does not bring it drops
  /// that hint and sets no pause.
  void _settle(
    _Connection from,
    _Request open, {
    required bool success,
    int answered = 0,
  }) {
    final fingerprint = open.fingerprint;
    if (open.seq == 0 ? success : answered >= open.seq) {
      _pauses.remove(fingerprint);
    } else if (open.seq == 0) {
      _failed(fingerprint, from.node);
    } else {
      final named = _hints[from.node];
      if (named != null && named.containsKey(fingerprint)) {
        named[fingerprint] = 0;
      }
      from.unmetHints++;
      _tried(_pauseOf(fingerprint), from.node);
    }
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
      ..until = _elapsed() + wait;
    _tried(pause, node);
  }

  void _tried(_Pause pause, Fingerprint node) {
    pause.tried
      ..remove(node)
      ..add(node);
    if (pause.tried.length > maxTried) pause.tried.remove(pause.tried.first);
  }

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
        due.add((fingerprint, held));
      }
      final usable = {
        for (final MapEntry(:key, :value) in view.entries)
          if (!_expiring(value)) key,
      };
      final short = _short(usable);
      for (final (fingerprint, held) in due) {
        final forSeq = held != null && !_expiring(held);
        if (!forSeq &&
            usable.length >= target &&
            !short.contains(fingerprint)) {
          continue;
        }
        final connection = forSeq
            ? _connectionForSeq(fingerprint, held.content.seq)
            : _connectionFor(fingerprint);
        if (connection == null) continue;
        _ask(
          connection,
          fingerprint,
          seq: forSeq
              ? _hints[_connections[connection]!.node]![fingerprint]!
              : 0,
        );
        return _wake(spacing);
      }
      _wake(_sleep());
    } finally {
      _stepping = false;
    }
  }

  /// How long nothing can become due by time alone: until a pause ends, a
  /// held bundle starts to end or a connection at a limit starts its next day.
  /// Everything else wakes by a call. A connection that is not usable does not
  /// become usable again.
  Duration _sleep() {
    var sleep = maxSleep;
    void until(Duration wait) {
      if (wait > Duration.zero && wait < sleep) sleep = wait;
    }

    final now = _elapsed();
    for (final pause in _pauses.values) {
      until(pause.until - now);
    }
    final unix = _unixSeconds();
    for (final bundle in view.values) {
      final left = Duration(seconds: bundle.content.notAfter - unix);
      until(left - expiryMargin);
    }
    for (final c in _connections.values) {
      if (c.fetched >= _dailyLimit ||
          c.seqFetched >= maxSeqRequests ||
          c.badSignatures >= maxBadSignatures) {
        until(c.since + Duration(days: c.day + 1) - now);
      }
    }
    return sleep < spacing ? spacing : sleep;
  }

  /// The names still to be fetched with [target] usable bundles or more: those
  /// of a connected node for which the target is not reached without what
  /// another one has beyond [nodeShare]; none from `target + nodeShare` on.
  Set<Fingerprint> _short(Set<Fingerprint> usable) {
    if (usable.length < target || usable.length >= target + nodeShare) {
      return const {};
    }
    final names = [
      for (final node in {for (final c in _connections.values) c.node})
        ?_hints[node],
    ];
    final held = [
      for (final of in names) of.keys.where(usable.contains).toList(),
    ];
    final short = <Fingerprint>{};
    for (final own in names) {
      var excess = 0;
      for (final theirs in held) {
        final others = theirs.where((f) => !own.containsKey(f)).length;
        excess = math.max(excess, others - nodeShare);
      }
      if (usable.length - excess < target) short.addAll(own.keys);
    }
    return short;
  }

  /// Whether [connection] may be asked at all now; starts its next day.
  bool _mayAsk(C connection, _Connection state) {
    if (!_usable(connection)) return false;
    // days count from the start of the connection
    final day = (_elapsed() - state.since).inHours ~/ 24;
    if (day != state.day) {
      state
        ..day = day
        ..fetched = 0
        ..seqFetched = 0
        ..badSignatures = 0;
    }
    return state.fetched < _dailyLimit &&
        state.badSignatures < maxBadSignatures;
  }

  /// The free connection to ask for a missing or ending bundle.
  C? _connectionFor(Fingerprint fingerprint) {
    final eligible = [
      for (final MapEntry(:key, :value) in _connections.entries)
        if (_mayAsk(key, value)) (key, value),
    ];
    final tried = _pauses[fingerprint]?.tried ?? <Fingerprint>{};
    var open = [
      for (final c in eligible)
        if (!tried.contains(c.$2.node)) c,
    ];
    if (open.isEmpty && eligible.isNotEmpty) {
      // all have been asked: from the start, but not the last one again
      final last = tried.lastOrNull;
      open = [
        for (final c in eligible)
          if (c.$2.node != last) c,
      ];
      if (open.isEmpty) open = eligible;
      tried.clear();
      if (last != null) tried.add(last);
    }
    int rank(Fingerprint node) => node == fingerprint
        ? 0
        : (_hints[node]?.containsKey(fingerprint) ?? false)
        ? 1
        : 2;
    (C, _Connection)? best;
    for (final c in open) {
      if (c.$2.open != null) continue;
      if (best == null || rank(c.$2.node) < rank(best.$2.node)) best = c;
    }
    return best?.$1;
  }

  /// A free connection whose node has named a higher `seq` than [held].
  C? _connectionForSeq(Fingerprint fingerprint, int held) {
    final tried = _pauses[fingerprint]?.tried;
    C? again;
    for (final MapEntry(key: connection, value: state)
        in _connections.entries) {
      if ((_hints[state.node]?[fingerprint] ?? 0) <= held) continue;
      if (_mayAsk(connection, state) &&
          state.open == null &&
          state.seqFetched < maxSeqRequests &&
          state.unmetHints < maxUnmetHints) {
        if (!(tried?.contains(state.node) ?? false)) return connection;
        again ??= connection;
      }
    }
    return again;
  }

  void _ask(C connection, Fingerprint fingerprint, {required int seq}) {
    final state = _connections[connection]!;
    late final _Request request;
    request = _Request(
      fingerprint,
      _elapsed(),
      state.day,
      seq,
      _createTimer(answerDeadline, () {
        if (identical(state.open, request)) _expire(state, request);
      }),
    );
    state
      ..open = request
      ..fetched += 1
      ..seqFetched += seq == 0 ? 0 : 1;
    _send(connection, WireKeyBundleRequest(fingerprint.bytes).encode());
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
  int seqFetched = 0;
  int badSignatures = 0;
  int unmetHints = 0;
}

final class _Request {
  _Request(this.fingerprint, this.sent, this.day, this.seq, this.timer);

  final Fingerprint fingerprint;
  final Duration sent;

  /// The day of its connection it was sent in.
  final int day;

  /// The newer `seq` of a held bundle that is wanted, 0 for any bundle.
  final int seq;
  final Timer timer;

  /// Its answer is being verified.
  bool judging = false;
}

final class _Pause {
  int failures = 0;
  Duration until = Duration.zero;

  /// The nodes asked without success, the last one at the end.
  final Set<Fingerprint> tried = {};
}
