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
  }

  /// Data arrived over the connection to [address].
  void heard(String address) {
    final now = _now();
    _heard[address] = now;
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

  void connected(String address) {
    _failures.remove(address);
    _unproven.remove(address);
  }

  /// Forgets what waits for proof.
  void clear() {
    _heard.clear();
    _unproven.clear();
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
