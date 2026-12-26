import 'package:test/test.dart';

import 'package:redpanda_light_client/src/models/peer_stats.dart';

PeerStats _seen(Duration? ago) => PeerStats(
  address: 'node:5000',
  averageLatencyMs: 99,
  lastSeen: ago == null ? null : DateTime.now().subtract(ago),
);

void main() {
  for (final (name, ago, factor) in [
    ('an hour ago', const Duration(hours: 1), 1.0),
    ('25 hours ago', const Duration(hours: 25), 0.5),
    ('8 days ago', const Duration(days: 8), 0.1),
    ('never', null, 1.0),
  ]) {
    test('a peer seen $name keeps $factor of its score', () {
      expect(_seen(ago).score, closeTo(_seen(null).score * factor, 1e-9));
    });
  }
}
