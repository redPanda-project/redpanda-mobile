/// Failed dials per address, kept in memory to tell which relays we cannot
/// reach at present. The caller only reports failures while another
/// connection is up, so that being offline says nothing about a node.
class FailedDials {
  FailedDials(this._now);

  final DateTime Function() _now;
  final Map<String, ({int count, DateTime last})> _failures = {};

  /// Failures after which an address counts as failing.
  static const int threshold = 3;

  /// Failures are forgotten this long after the last one.
  static const Duration memory = Duration(hours: 1);

  void failed(String address) {
    final count = _recent(address)?.count ?? 0;
    _failures[address] = (count: count + 1, last: _now());
  }

  void connected(String address) => _failures.remove(address);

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
