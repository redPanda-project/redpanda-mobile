import 'dart:math';

import 'package:hex/hex.dart';

import 'package:redpanda_light_client/src/garlic/garlic_builder.dart';
import 'package:redpanda_light_client/src/garlic/node_scorer.dart';
import 'package:redpanda_light_client/src/models/peer_stats.dart';
import 'package:redpanda_light_client/src/peer_repository.dart';

/// Selects relay hops for a Flaschenpost v2 garlic path (Frontend MS04).
///
/// Candidates are known peers with an X25519 encryption public key (learned
/// via the peer exchange, MS04). Constraints (frontend spec):
///
/// - excluded by address: the connected node the packet is submitted
///   through and the destination OH endpoint (anti-correlation),
/// - excluded by KademliaId: the submission node (its address in the peer
///   list may differ from the address we dialed),
/// - diversity: random selection that prefers distinct KademliaId prefixes
///   (first byte) where the candidate set allows it.
///
/// MS06: with a [NodeScorer], reliably delivering nodes are preferred —
/// candidates are ordered by score plus random jitter (scores steer, they
/// never fully determine, so paths stay diverse) and nodes below the avoid
/// threshold are dropped when enough other candidates exist.
///
/// Nodes that never accepted a connection and whose dials keep failing
/// ([dialFailing]) are skipped while enough other candidates remain that can
/// be dialled and are not avoided by the scorer.
///
/// Nodes that went down since the client was connected to them ([downNodes])
/// are left out while the others fill a path.
///
/// [softExclude] names nodes (the own mailbox hosts) that are left out only
/// while a full path can be built from other nodes known to work now: part of
/// a recent R-ACK round trip, or connected ([connectedNodeIds]) with no failed
/// one since the last successful one, and not avoided by the scorer.
class HopSelector {
  final PeerRepository _peerRepository;

  /// Optional R-ACK-based node scoring (MS06); null selects unscored.
  final NodeScorer? nodeScorer;

  /// Jitter added to the score when ordering candidates, so a small score
  /// difference does not deterministically pin the same hops every time.
  static const double scoreJitter = 0.25;

  /// Optional additional candidate predicate. Used by tests to pin the
  /// candidate set (e.g. to local nodes in E2E); null accepts all.
  final bool Function(PeerStats peer)? candidateFilter;

  /// Optional soft exclusion by address and node id, read on each selection.
  final ({Set<String> addresses, Set<String> nodeIds}) Function()? softExclude;

  /// The client's judgement of its dials to an address: true if they keep
  /// failing, null if it cannot dial that address at all.
  final bool? Function(String address)? dialFailing;

  /// The nodes whose connection broke and has not come back.
  final Set<String> Function()? downNodes;

  /// Node ids of the connections that can be used right now.
  final Set<String> Function()? connectedNodeIds;

  /// The node id at an address, where the peer list is not to be believed
  /// about it; null takes the stored one.
  final String? Function(String address)? nodeIdAt;

  HopSelector(
    this._peerRepository, {
    this.nodeIdAt,
    this.candidateFilter,
    this.nodeScorer,
    this.softExclude,
    this.dialFailing,
    this.downNodes,
    this.connectedNodeIds,
  });

  /// Picks up to [count] distinct hops. Returns fewer (possibly zero) hops
  /// when not enough eligible candidates are known — the caller decides how
  /// to degrade (fewer hops with a warning, or the direct MS02b path).
  List<GarlicHop> selectHops({
    int count = 3,
    Set<String> excludeAddresses = const {},
    Set<String> excludeNodeIds = const {},
    Set<String> preferWithout = const {},
  }) {
    final seenNodeIds = <String>{};
    final candidates = <PeerStats>[];
    for (final address in _peerRepository.knownAddresses.toList()) {
      final peer = _peerRepository.getPeer(address);
      if (peer == null) continue;
      final nodeId = peer.nodeId;
      final encryptionKey = peer.encryptionPublicKey;
      if (nodeId == null || nodeId.length != GarlicHop.nodeIdLength * 2) {
        continue;
      }
      if (encryptionKey == null || encryptionKey.length != 64) continue;
      if (excludeAddresses.contains(peer.address)) continue;
      if (excludeNodeIds.contains(nodeId)) continue;
      if (candidateFilter != null && !candidateFilter!(peer)) continue;
      // The same node may be known under several addresses — never build a
      // path that visits one relay twice.
      if (!seenNodeIds.add(nodeId)) continue;
      candidates.add(peer);
    }

    final byId = {for (final peer in candidates) peer.nodeId!: peer};
    return [
      for (final nodeId in choose(
        byId.keys.toList(),
        count: count,
        preferWithout: preferWithout,
      ))
        GarlicHop(
          nodeId: HEX.decode(nodeId),
          encryptionPublicKey: HEX.decode(byId[nodeId]!.encryptionPublicKey!),
        ),
    ];
  }

  /// The node id behind [address], if known.
  String? knownNodeId(String address) {
    final at = nodeIdAt;
    return at != null ? at(address) : _peerRepository.getPeer(address)?.nodeId;
  }

  /// Picks up to [count] of the distinct node ids [nodeIds], best first: dial
  /// failures, soft exclusion, scores and diversity as described above.
  ///
  /// With a [voucherOf], at most one of the chosen ids has the same non-null
  /// voucher, and none one of [takenVouchers], as long as others are left.
  /// This is a preference among the ids neither avoided nor unreachable: those
  /// come before all others.
  ///
  /// The ids in [preferWithout] are left out only while the others fill the
  /// path with nodes nothing is known against.
  List<String> choose(
    List<String> nodeIds, {
    required int count,
    String? Function(String nodeId)? voucherOf,
    Set<String> takenVouchers = const {},
    Set<String> preferWithout = const {},
  }) {
    final candidates = List.of(nodeIds);
    final (:failing, :unreachable) = _judgeDials();
    bool sound(String id) =>
        !unreachable.contains(id) && !(nodeScorer?.shouldAvoid(id) ?? false);

    // how many of [ids] a path can take without a voucher twice
    int room(Iterable<String> ids) {
      if (voucherOf == null) return ids.length;
      final vouchers = <String>{};
      var free = 0;
      for (final id in ids.where(sound)) {
        final voucher = voucherOf(id);
        if (voucher == null) {
          free++;
        } else if (!takenVouchers.contains(voucher)) {
          vouchers.add(voucher);
        }
      }
      return free + vouchers.length;
    }

    // whether [narrowed] still fills a path as well as all candidates do
    bool enough(List<String> narrowed) =>
        narrowed.length >= count &&
        room(narrowed) >= min(count, room(candidates));

    final down = downNodes?.call() ?? const <String>{};
    if (candidates.any(down.contains)) {
      final up = [
        for (final id in candidates)
          if (!down.contains(id) && !unreachable.contains(id)) id,
      ];
      if (enough(up)) {
        candidates
          ..clear()
          ..addAll(up);
      }
    }

    final reachable = [
      for (final id in candidates)
        if (!unreachable.contains(id)) id,
    ];
    final good = [
      for (final id in reachable)
        if (!failing.contains(id) && sound(id)) id,
    ];
    if (enough(good)) {
      candidates
        ..clear()
        ..addAll(reachable);
    }
    final excluded = _softExcluded();
    _applySoftExclusion(candidates, excluded, unreachable, enough);
    if (candidates.any(preferWithout.contains)) {
      bool open(String id) => !takenVouchers.contains(voucherOf?.call(id));
      final others = [
        for (final id in candidates)
          if (!preferWithout.contains(id) &&
              !excluded.contains(id) &&
              !down.contains(id) &&
              !failing.contains(id) &&
              !(nodeScorer?.failedSinceSuccess(id) ?? false) &&
              sound(id))
            id,
      ];
      // nor may a node whose voucher is taken move up
      if (enough(others) &&
          others.where(open).length >=
              min(count, candidates.where(open).length)) {
        candidates
          ..clear()
          ..addAll(others);
      }
    }
    candidates.shuffle();

    // MS06: drop unreliable nodes when the candidate set allows it, then
    // order by score plus jitter (highest first) so proven nodes are
    // preferred without pinning the same path every time.
    final scorer = nodeScorer;
    if (scorer != null) {
      final reliable = candidates
          .where((id) => !scorer.shouldAvoid(id))
          .toList();
      if (enough(reliable)) {
        candidates
          ..clear()
          ..addAll(reliable);
      }
      final random = Random();
      final jittered = <String, double>{
        for (final id in candidates)
          id: scorer.score(id) + random.nextDouble() * scoreJitter,
      };
      candidates.sort((a, b) => jittered[b]!.compareTo(jittered[a]!));
    }

    // Greedy diversity pass: prefer candidates whose KademliaId first byte
    // differs from already selected hops; top up with the remainder if the
    // candidate set is too uniform, and only then with a voucher again.
    final selected = <String>[];
    final usedPrefixes = <String>{};
    final usedVouchers = {...takenVouchers};
    void take(bool Function(String id) fits) {
      for (final id in candidates) {
        if (selected.length == count) return;
        if (selected.contains(id) || !fits(id)) continue;
        selected.add(id);
        usedPrefixes.add(id.substring(0, 2));
        final voucher = voucherOf?.call(id);
        if (voucher != null) usedVouchers.add(voucher);
      }
    }

    bool vouched(String id) => !usedVouchers.contains(voucherOf?.call(id));
    bool newPrefix(String id) => !usedPrefixes.contains(id.substring(0, 2));
    bool notTaken(String id) => !takenVouchers.contains(voucherOf?.call(id));
    // without vouchers no order is put between sound ids and others
    for (final first in [if (voucherOf != null) sound, (String _) => true]) {
      take((id) => first(id) && vouched(id) && newPrefix(id));
      take((id) => first(id) && vouched(id));
      take((id) => first(id) && notTaken(id) && newPrefix(id));
      take((id) => first(id) && notTaken(id));
      take((id) => first(id) && newPrefix(id));
      take(first);
    }
    return selected;
  }

  /// The nodes every dialable address of which keeps failing ([failing]), and
  /// those of them no address of which ever connected ([unreachable]).
  ({Set<String> failing, Set<String> unreachable}) _judgeDials() {
    final judge = dialFailing;
    if (judge == null) return (failing: const {}, unreachable: const {});
    final failing = <String>{};
    final open = <String>{};
    final connected = <String>{};
    for (final address in _peerRepository.knownAddresses.toList()) {
      final peer = _peerRepository.getPeer(address);
      final nodeId = knownNodeId(address);
      if (peer == null || nodeId == null) continue;
      final verdict = judge(address);
      if (peer.successCount > 0) connected.add(nodeId);
      if (verdict == false) open.add(nodeId);
      if (verdict == true) failing.add(nodeId);
    }
    final closed = failing.difference(open);
    return (failing: closed, unreachable: closed.difference(connected));
  }

  /// The node ids [softExclude] names.
  Set<String> _softExcluded() {
    final soft = softExclude?.call();
    return {
      ...?soft?.nodeIds,
      for (final address in soft?.addresses ?? const <String>{})
        ?knownNodeId(address),
    };
  }

  /// Narrows [candidates] to the usable ones outside [excluded] if one of
  /// them is excluded and the usable others are [enough].
  void _applySoftExclusion(
    List<String> candidates,
    Set<String> excluded,
    Set<String> unreachable,
    bool Function(List<String>) enough,
  ) {
    if (!candidates.any(excluded.contains)) return;

    final connected = connectedNodeIds?.call() ?? const <String>{};
    bool usable(String nodeId) =>
        !unreachable.contains(nodeId) &&
        !(nodeScorer?.shouldAvoid(nodeId) ?? false) &&
        ((connected.contains(nodeId) &&
                !(nodeScorer?.failedSinceSuccess(nodeId) ?? false)) ||
            (nodeScorer?.deliveredRecently(nodeId) ?? false));
    final others = [
      for (final id in candidates)
        if (!excluded.contains(id) && usable(id)) id,
    ];
    if (!enough(others)) return;
    candidates
      ..clear()
      ..addAll(others);
  }
}
