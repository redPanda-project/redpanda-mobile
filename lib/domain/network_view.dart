import 'package:redpanda_light_client/redpanda_light_client.dart';

/// What the network page says. No I/O: counters, rows and the clock go in,
/// words come out.

/// How often the app reached a node, in words. [successCount] counts completed
/// handshakes and answered pings, [failureCount] dials that failed and
/// connections that broke. A failure can be the phone's own, so the words do
/// not say that the node was away.
String reliabilityWord(int successCount, int failureCount) {
  final tries = successCount + failureCount;
  if (tries < 5) return 'New';
  final share = successCount * 100 / tries;
  if (share >= 95) return 'Very reliable';
  if (share >= 80) return 'Reliable';
  if (share >= 40) return 'Sometimes not reached';
  return 'Often not reached';
}

/// The stored value of a node whose answer time is not known.
const int unknownLatencyMs = 9999;

/// The most nodes a snapshot of the client names.
const int maxSnapshotPeers = 100;

/// One node, as the list shows it.
class NetworkNode {
  final PeerStats stats;
  final bool connected;

  /// Holds a mailbox of this device.
  final bool hasMailbox;

  /// False for a connected node the snapshot names without its counts.
  final bool hasFigures;

  const NetworkNode(
    this.stats, {
    required this.connected,
    required this.hasMailbox,
    this.hasFigures = true,
  });

  String get name {
    final id = fullId;
    return id == null ? 'New node' : 'Node ${id.substring(0, 4)}';
  }

  String? get fullId =>
      stats.nodeId == null ? null : NodeId.fromHex(stats.nodeId!).toBase58();

  String get answerTime => stats.averageLatencyMs >= unknownLatencyMs
      ? 'No answer time yet'
      : '${connected ? 'Answers' : 'Answered'} in '
            '${stats.averageLatencyMs} ms';

  String get reliability => hasFigures
      ? reliabilityWord(stats.successCount, stats.failureCount)
      : 'Unknown';
}

/// The connected and the other known nodes, each node once even with several
/// addresses. Connected ones: those with a mailbox first, then the best;
/// the others: the best first.
({List<NetworkNode> connected, List<NetworkNode> known}) splitNodes(
  PeerStatsSnapshot? snapshot, {
  required bool online,
  Set<String> mailboxes = const {},
}) {
  if (snapshot == null) return (connected: const [], known: const []);
  final active = online ? snapshot.activePeerAddresses : const <String>{};
  final byAddress = {for (final p in snapshot.allPeers) p.address: p};
  final sorted = [
    ...snapshot.allPeers,
    for (final address in active)
      if (!byAddress.containsKey(address)) PeerStats(address: address),
  ]..sort((a, b) => b.score.compareTo(a.score));
  final mailboxNodes = {
    for (final p in sorted)
      if (mailboxes.contains(p.address)) ?p.nodeId,
  };
  NetworkNode node(PeerStats p) => NetworkNode(
    p,
    connected: active.contains(p.address),
    hasMailbox:
        mailboxes.contains(p.address) || mailboxNodes.contains(p.nodeId),
    hasFigures: byAddress.containsKey(p.address),
  );

  final seen = <String>{};
  List<NetworkNode> once(Iterable<PeerStats> peers) => [
    for (final p in peers)
      if (seen.add(p.nodeId ?? p.address)) node(p),
  ];
  final connected = once(sorted.where((p) => active.contains(p.address)));
  return (
    connected: [
      ...connected.where((n) => n.hasMailbox),
      ...connected.where((n) => !n.hasMailbox),
    ],
    known: once(sorted.where((p) => !active.contains(p.address))),
  );
}

/// Without a number while the snapshot does not name a connected node yet.
String connectedNodesText(int count) => switch (count) {
  0 => 'Connected',
  1 => 'Connected to 1 node',
  _ => 'Connected to $count nodes',
};

/// "12 seconds ago"; a time ahead of the clock counts as now.
String agoText(DateTime then, DateTime now) {
  final passed = now.difference(then);
  String ago(int n, String unit) => '$n $unit${n == 1 ? '' : 's'} ago';
  if (passed.inSeconds < 1) return 'Just now';
  if (passed.inMinutes < 1) return ago(passed.inSeconds, 'second');
  if (passed.inHours < 1) return ago(passed.inMinutes, 'minute');
  if (passed.inDays < 1) return ago(passed.inHours, 'hour');
  return ago(passed.inDays, 'day');
}

/// "Nothing", "1 to Tom" or "3 in 2 chats". [counts] is per conversation id.
String waitingSummary(
  Map<String, int> counts,
  String Function(String conversationId) nameOf,
) {
  if (counts.isEmpty) return 'Nothing';
  final total = counts.values.fold(0, (a, b) => a + b);
  return counts.length == 1
      ? '$total to ${nameOf(counts.keys.first)}'
      : '$total in ${counts.length} chats';
}
