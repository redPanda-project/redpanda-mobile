/// Failed dials per address, kept in memory to tell which relays we cannot
/// reach at present. A failed dial counts only if another connection has
/// delivered data since it began, so that being offline says nothing about a
/// node. A connection that merely looks open proves nothing: in a dead spot
/// no socket reports an error.
class FailedDials {
  FailedDials(this._now);

  final DateTime Function() _now;
  final Map<String, ({int count, DateTime last})> _failures = {};

  /// Failures after which an address counts as failing.
  static const int threshold = 3;

  /// Failures are forgotten this long after the last one.
  static const Duration memory = Duration(hours: 1);

  /// A failure without that proof still counts if data arrives this soon
  /// after it: a dial is refused long before an idle connection is next heard.
  static const Duration proofWithin = Duration(seconds: 15);

  /// When data last arrived over each address.
  final Map<String, DateTime> _heard = {};

  /// The failure per address that waits for its proof.
  final Map<String, DateTime> _unproven = {};

  /// The node each address was last connected to.
  final Map<String, String> _nodeAt = {};

  /// When the connection to an address broke, and whether that counts yet.
  final Map<String, ({DateTime at, bool proven})> _lost = {};

  // Marking a node as down asks for more than counting a failure: the data
  // that proves it must come over a connection that was already up before the
  // break or the dial. Otherwise the first node back after an outage would
  // speak against all the others.

  /// Since when the connection to each address has been up.
  final Map<String, DateTime> _upSince = {};

  /// When data last arrived over an established connection to each address,
  /// and since when that connection had been up.
  final Map<String, ({DateTime at, DateTime up})> _witnesses = {};

  /// The failed dial per address that waits to mark it: began and failed.
  final Map<String, ({DateTime since, DateTime at})> _unmarked = {};

  /// When a failed dial last marked each address.
  final Map<String, DateTime> _missed = {};

  /// The connection to [address] is gone, for whatever reason.
  void closed(String address) => _upSince.remove(address);

  /// The connection to [address] broke, and not because the client ended it.
  /// It counts only once a connection that was up before delivers data.
  void lost(String address, {String? nodeId}) {
    if (nodeId != null) _nodeAt[address] = nodeId;
    _upSince.remove(address);
    _lost[address] = (at: _now(), proven: false);
  }

  /// The nodes to avoid as a relay: those with a broken connection and, with
  /// [failedDialsToo], those with a failed dial, both since they were last
  /// connected. Only addresses the client was connected to itself say which
  /// node it is, and a node is left alone while one of them has no mark.
  Set<String> downNodes({required bool failedDialsToo}) {
    final down = <String>{};
    final open = <String>{};
    for (final MapEntry(key: address, value: nodeId) in _nodeAt.entries) {
      final loss = _lost[address];
      final broke =
          loss != null && loss.proven && _now().difference(loss.at) < memory;
      final missed = _missed[address];
      final marked =
          broke ||
          (failedDialsToo &&
              missed != null &&
              _now().difference(missed) < memory);
      (marked ? down : open).add(nodeId);
    }
    return down.difference(open);
  }

  /// A dial to [address] that began at [since] never connected.
  void dialFailed(String address, {required DateTime since}) {
    final proven = _heard.entries.any(
      (e) => e.key != address && !e.value.isBefore(since),
    );
    if (proven) {
      _unproven.remove(address);
      failed(address);
    } else {
      _unproven[address] = _now();
    }
    final witnessed = _witnesses.entries.any(
      (e) =>
          e.key != address &&
          !e.value.at.isBefore(since) &&
          !e.value.up.isAfter(since),
    );
    if (witnessed) {
      _unmarked.remove(address);
      _mark(address);
    } else {
      _unmarked[address] = (since: since, at: _now());
    }
  }

  /// A failed dial that marks: it also says that a broken connection has not
  /// come back.
  void _mark(String address) {
    _missed[address] = _now();
    if (_lost.containsKey(address)) {
      _lost[address] = (at: _now(), proven: true);
    }
  }

  /// Data arrived over the connection to [address].
  void heard(String address) {
    final now = _now();
    _heard[address] = now;
    final up = _upSince[address];
    if (up != null) {
      _witnesses[address] = (at: now, up: up);
      for (final MapEntry(key: other, value: loss) in _lost.entries.toList()) {
        final age = now.difference(loss.at);
        if (other != address &&
            !up.isAfter(loss.at) &&
            !age.isNegative &&
            age <= proofWithin) {
          _lost[other] = (at: loss.at, proven: true);
        }
      }
      _unmarked.removeWhere((other, dial) {
        if (other == address) return false;
        final age = now.difference(dial.at);
        if (age.isNegative || age > proofWithin) return true;
        // one that was not up then may be followed by one that was
        if (up.isAfter(dial.since)) return false;
        _mark(other);
        return true;
      });
    }
    if (_unproven.isEmpty) return;
    _unproven.removeWhere((other, at) {
      if (other == address) return false;
      final age = now.difference(at);
      // a negative age: the clock was set back
      if (!age.isNegative && age <= proofWithin) failed(other);
      return true;
    });
  }

  void failed(String address) {
    final count = _recent(address)?.count ?? 0;
    _failures[address] = (count: count + 1, last: _now());
  }

  void connected(String address, {String? nodeId}) {
    if (nodeId != null) _nodeAt[address] = nodeId;
    _upSince.putIfAbsent(address, _now);
    _lost.remove(address);
    _missed.remove(address);
    _unmarked.remove(address);
    _failures.remove(address);
    _unproven.remove(address);
  }

  /// Forgets what waits for proof.
  void clear() {
    _heard.clear();
    _unproven.clear();
    _lost.clear();
    _upSince.clear();
    _witnesses.clear();
    _unmarked.clear();
  }

  /// Whether dials to [address] keep failing; null for an address the client
  /// cannot dial at all, which says nothing about its node.
  bool? failing(String address) {
    // The forms ActivePeer.connect can parse: one host, one port.
    final parts = address.split(':');
    if (parts.length != 2 || int.tryParse(parts[1]) == null) return null;
    return (_recent(address)?.count ?? 0) >= threshold;
  }

  ({int count, DateTime last})? _recent(String address) {
    final entry = _failures[address];
    if (entry == null || _now().difference(entry.last) < memory) return entry;
    _failures.remove(address);
    return null;
  }
}
