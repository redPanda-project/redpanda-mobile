import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/domain/network_view.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

void main() {
  for (final (success, failure, word) in [
    (0, 0, 'New'),
    (4, 0, 'New'),
    (0, 4, 'New'),
    (5, 0, 'Very reliable'),
    (19, 1, 'Very reliable'),
    (18, 2, 'Reliable'),
    (4, 1, 'Reliable'),
    (79, 21, 'Sometimes not reached'),
    (2, 3, 'Sometimes not reached'),
    (39, 61, 'Often not reached'),
    (0, 5, 'Often not reached'),
  ]) {
    test('$success answered, $failure failed: $word', () {
      expect(reliabilityWord(success, failure), word);
    });
  }

  test('ago', () {
    final now = DateTime(2026, 1, 2, 12);
    String ago(Duration d) => agoText(now.subtract(d), now);
    expect(ago(const Duration(seconds: -5)), 'Just now');
    expect(ago(const Duration(seconds: 1)), '1 second ago');
    expect(ago(const Duration(seconds: 12)), '12 seconds ago');
    expect(ago(const Duration(minutes: 2)), '2 minutes ago');
    expect(ago(const Duration(hours: 1)), '1 hour ago');
    expect(ago(const Duration(days: 3)), '3 days ago');
  });

  test('waiting', () {
    String name(String id) => 'Tom';
    expect(waitingSummary({}, name), 'Nothing');
    expect(waitingSummary({'t': 1}, name), '1 to Tom');
    expect(waitingSummary({'t': 2, 'b': 1}, name), '3 in 2 chats');
  });

  test('nodes: each once, mailbox first, unknown id and time', () {
    PeerStats peer(String address, {String? nodeId, int latency = 9999}) =>
        PeerStats(address: address, nodeId: nodeId, averageLatencyMs: latency);
    final nodes = splitNodes(
      PeerStatsSnapshot(
        allPeers: [
          peer('a:1', nodeId: '11' * 20, latency: 10),
          peer('name:1', nodeId: '11' * 20),
          peer('b:1', latency: 500),
          peer('c:1', latency: 20),
        ],
        activePeerAddresses: {'a:1', 'b:1'},
        connectingPeerAddresses: {},
      ),
      online: true,
      mailboxes: {'b:1'},
    );
    expect(nodes.connected.map((n) => n.stats.address), ['b:1', 'a:1']);
    expect(nodes.connected.first.name, 'New node');
    expect(nodes.connected.first.hasMailbox, isTrue);
    expect(nodes.connected.first.answerTime, 'Answers in 500 ms');
    // The second address of a connected node is not listed again.
    expect(nodes.known.map((n) => n.stats.address), ['c:1']);
    expect(nodes.known.single.answerTime, 'Answered in 20 ms');
    expect(peer('d:1').averageLatencyMs, unknownLatencyMs);
  });
}
