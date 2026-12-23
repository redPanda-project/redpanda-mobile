import 'package:hex/hex.dart';
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/garlic/hop_selector.dart';
import 'package:redpanda_light_client/src/garlic/node_scorer.dart';
import 'package:redpanda_light_client/src/peer_repository.dart';

/// Adds a peer with the given identity to [repo]. [firstByte] controls the
/// KademliaId prefix used by the diversity heuristic; [suffix] (default:
/// [firstByte]) fills the remaining id bytes so distinct peers can share a
/// prefix without sharing the full id.
void addPeer(
  InMemoryPeerRepository repo,
  String address,
  int firstByte, {
  int? suffix,
  bool withEncryptionKey = true,
}) {
  final nodeId = List<int>.filled(20, (suffix ?? firstByte) & 0xff)
    ..[0] = firstByte;
  repo.updatePeer(
    address,
    nodeId: HEX.encode(nodeId),
    encryptionPublicKey: withEncryptionKey
        ? HEX.encode(List<int>.filled(32, firstByte))
        : null,
  );
}

void main() {
  late InMemoryPeerRepository repo;
  late HopSelector selector;

  setUp(() {
    repo = InMemoryPeerRepository();
    selector = HopSelector(repo);
  });

  test('selects the requested number of distinct hops', () {
    for (var i = 1; i <= 6; i++) {
      addPeer(repo, '10.0.0.$i:5000', i);
    }

    final hops = selector.selectHops(count: 3);
    expect(hops, hasLength(3));
    final ids = hops.map((h) => HEX.encode(h.nodeId)).toSet();
    expect(ids, hasLength(3), reason: 'hops must be distinct relays');
  });

  test('only peers with an encryption key qualify', () {
    addPeer(repo, '10.0.0.1:5000', 1);
    addPeer(repo, '10.0.0.2:5000', 2, withEncryptionKey: false);
    repo.updatePeer('10.0.0.3:5000'); // address only, no identity

    final hops = selector.selectHops(count: 3);
    expect(hops, hasLength(1));
    expect(hops.single.nodeId[0], 1);
  });

  test('excluded addresses and node ids never appear in the path', () {
    for (var i = 1; i <= 5; i++) {
      addPeer(repo, '10.0.0.$i:5000', i);
    }
    final excludedNodeId = HEX.encode(List<int>.filled(20, 2)..[0] = 2);

    for (var run = 0; run < 20; run++) {
      final hops = selector.selectHops(
        count: 3,
        excludeAddresses: {'10.0.0.1:5000'},
        excludeNodeIds: {excludedNodeId},
      );
      expect(hops, hasLength(3));
      for (final hop in hops) {
        expect(hop.nodeId[0], isNot(1), reason: 'excluded by address');
        expect(hop.nodeId[0], isNot(2), reason: 'excluded by node id');
      }
    }
  });

  test('returns fewer hops when not enough candidates exist', () {
    addPeer(repo, '10.0.0.1:5000', 1);
    addPeer(repo, '10.0.0.2:5000', 2);

    expect(selector.selectHops(count: 3), hasLength(2));
    expect(
      selector.selectHops(
        count: 3,
        excludeAddresses: {'10.0.0.1:5000', '10.0.0.2:5000'},
      ),
      isEmpty,
    );
  });

  test('the same node known under two addresses is used at most once', () {
    addPeer(repo, '10.0.0.1:5000', 7);
    addPeer(repo, 'alias.example:5000', 7); // same KademliaId
    addPeer(repo, '10.0.0.2:5000', 8);

    final hops = selector.selectHops(count: 3);
    expect(hops, hasLength(2));
  });

  test('prefers distinct KademliaId prefixes when possible', () {
    // Three candidates share prefix 0x01; two have distinct prefixes. A
    // diverse pick must include both distinct prefixes every time.
    addPeer(repo, '10.0.1.1:5000', 1, suffix: 11);
    addPeer(repo, '10.0.1.2:5000', 1, suffix: 12);
    addPeer(repo, '10.0.1.3:5000', 1, suffix: 13);
    addPeer(repo, '10.0.2.1:5000', 2);
    addPeer(repo, '10.0.3.1:5000', 3);

    for (var run = 0; run < 20; run++) {
      final prefixes = selector
          .selectHops(count: 3)
          .map((h) => h.nodeId[0])
          .toList();
      expect(prefixes, contains(2));
      expect(prefixes, contains(3));
      expect(prefixes, hasLength(3));
    }
  });

  test('candidateFilter pins the candidate set', () {
    for (var i = 1; i <= 6; i++) {
      addPeer(repo, '10.0.0.$i:5000', i);
    }
    final filtered = HopSelector(
      repo,
      candidateFilter: (peer) => peer.address.endsWith('1:5000'),
    );

    final hops = filtered.selectHops(count: 3);
    expect(hops, hasLength(1));
    expect(hops.single.nodeId[0], 1);
  });

  group('soft exclusion', () {
    String id(int firstByte) =>
        HEX.encode(List<int>.filled(20, firstByte & 0xff));

    /// Peers 1..[count], connected right now unless listed in [idle].
    final connected = <String>{};

    setUp(connected.clear);

    void addConnected(int count, {Set<int> idle = const {}}) {
      for (var i = 1; i <= count; i++) {
        addPeer(repo, '10.0.0.$i:5000', i);
        repo.updatePeer('10.0.0.$i:5000', isSuccess: true);
        if (!idle.contains(i)) connected.add(id(i));
      }
    }

    Set<int> pick(
      HopSelector selector, {
      Set<String> excludeNodeIds = const {},
    }) => {
      for (final hop in selector.selectHops(excludeNodeIds: excludeNodeIds))
        hop.nodeId[0],
    };

    HopSelector excluding({
      Set<int> addresses = const {},
      Set<int> nodeIds = const {},
      NodeScorer? scorer,
    }) => HopSelector(
      repo,
      nodeScorer: scorer,
      connectedNodeIds: () => connected,
      softExclude: () => (
        addresses: {for (final i in addresses) '10.0.0.$i:5000'},
        nodeIds: {for (final i in nodeIds) id(i)},
      ),
    );

    test('leaves the named nodes out while enough others remain', () {
      addConnected(6);
      final soft = excluding(addresses: {1}, nodeIds: {2, 3});
      for (var run = 0; run < 20; run++) {
        expect(pick(soft), {4, 5, 6});
      }
    });

    test('covers a node listed under a second address', () {
      addConnected(4);
      addPeer(repo, 'name:5000', 1);
      final soft = HopSelector(
        repo,
        connectedNodeIds: () => connected,
        softExclude: () => (addresses: {'name:5000'}, nodeIds: <String>{}),
      );
      for (var run = 0; run < 20; run++) {
        expect(pick(soft), {2, 3, 4});
      }
    });

    test('changes nothing when too few others remain', () {
      // Four nodes: the submit node and the counterpart's host are excluded.
      addConnected(4);
      final four = excluding(nodeIds: {3});
      expect(pick(four, excludeNodeIds: {id(1), id(2)}), {3, 4});
      // Three candidates, two of them named.
      expect(pick(excluding(nodeIds: {2, 3}), excludeNodeIds: {id(1)}), {
        2,
        3,
        4,
      });
    });

    test('prefers a named node over candidates not connected', () {
      addConnected(4, idle: {4});
      final soft = excluding(nodeIds: {1});
      var named = 0;
      for (var run = 0; run < 40; run++) {
        if (pick(soft).contains(1)) named++;
      }
      // Nothing is narrowed, so 3 of the 4 candidates are drawn.
      expect(named, greaterThan(0));
      // Only two usable others: the selection is as without soft exclusion.
      expect(pick(soft, excludeNodeIds: {id(4)}), {1, 2, 3});
    });

    test('once narrowed, takes only candidates known to work', () {
      addConnected(5, idle: {5});
      final soft = excluding(nodeIds: {1});
      for (var run = 0; run < 20; run++) {
        expect(pick(soft), {2, 3, 4});
      }
    });

    test('narrows nothing when no candidate is named', () {
      addConnected(4, idle: {4});
      final soft = excluding(nodeIds: {9});
      final seen = <int>{};
      for (var run = 0; run < 60; run++) {
        seen.addAll(pick(soft));
      }
      expect(seen, {1, 2, 3, 4});
    });

    test('counts a recent round trip and not a node the scorer avoids', () {
      addConnected(4, idle: {4});
      var now = DateTime(2026);
      final scorer = NodeScorer(now: () => now)..recordSuccess([id(4)], 10);
      final soft = excluding(nodeIds: {1}, scorer: scorer);
      for (var run = 0; run < 20; run++) {
        expect(pick(soft), {2, 3, 4});
      }

      // An hour later the round trip says nothing any more.
      now = now.add(const Duration(hours: 1));
      expect(scorer.deliveredRecently(id(4)), isFalse);
      scorer.recordSuccess([id(4)], 10);

      for (var i = 0; i < 6; i++) {
        scorer.recordFailure([id(2)]);
      }
      // Two usable others are left, so the named node stays a candidate.
      for (var run = 0; run < 20; run++) {
        expect(pick(soft), {1, 3, 4});
      }
    });

    test('restored scores alone do not make a node usable', () {
      addConnected(4, idle: {2, 3, 4});
      final scorer = NodeScorer()
        ..restore([
          for (var i = 1; i <= 4; i++)
            NodeScore.empty(id(i)).withSuccess(10, 1),
        ]);
      final soft = excluding(nodeIds: {1}, scorer: scorer);
      var named = 0;
      for (var run = 0; run < 40; run++) {
        if (pick(soft).contains(1)) named++;
      }
      expect(named, greaterThan(0));
    });

    // Three own hosts and three other relays, one of which (6) is gone.
    test('after a first failed round the named nodes are candidates '
        'again', () {
      addConnected(6, idle: {1, 2, 3, 4, 5, 6});
      final scorer = NodeScorer()
        ..recordSuccess([for (var i = 1; i <= 6; i++) id(i)], 10);
      final soft = excluding(nodeIds: {1, 2, 3}, scorer: scorer);
      for (var run = 0; run < 20; run++) {
        expect(pick(soft), {4, 5, 6});
      }

      scorer.recordFailure([id(4), id(5), id(6)]);

      var withoutGone = 0;
      for (var run = 0; run < 100; run++) {
        if (!pick(soft).contains(6)) withoutGone++;
      }
      expect(withoutGone, greaterThan(0));
    });

    // Three own hosts and three other connected relays, one of which (6)
    // does not forward.
    test('a connection does not count after a failed round until the next '
        'successful one', () {
      addConnected(6);
      for (var run = 0; run < 20; run++) {
        final scorer = NodeScorer();
        for (var i = 0; i < 20; i++) {
          scorer.recordSuccess([for (var n = 1; n <= 6; n++) id(n)], 10);
        }
        final soft = excluding(nodeIds: {1, 2, 3}, scorer: scorer);
        var delivered = false;
        for (var attempt = 0; attempt < 12 && !delivered; attempt++) {
          final path = pick(soft);
          delivered = !path.contains(6);
          if (!delivered) scorer.recordFailure([for (final n in path) id(n)]);
        }
        expect(delivered, isTrue);

        scorer.recordSuccess([id(4), id(5), id(6)], 10);
        expect(pick(soft), {4, 5, 6});
      }
    });

    // Submit node and partner host aside: three live candidates, two of them
    // own hosts, and three old directory entries (7 to 9).
    test('old directory entries leave the first attempt unchanged', () {
      addConnected(9, idle: {6, 7, 8, 9});
      // Connected: 1 submits, 2 is the partner host, 3 to 5 are live.
      final soft = excluding(nodeIds: {3, 4});
      final seen = <int>{};
      for (var run = 0; run < 100; run++) {
        seen.addAll(pick(soft, excludeNodeIds: {id(1), id(2)}));
      }
      expect(seen, {3, 4, 5, 6, 7, 8, 9});
    });
  });

  group('unreachable nodes', () {
    final failing = <String>{};
    final undialable = <String>{};
    bool? judge(String address) =>
        undialable.contains(address) ? null : failing.contains(address);

    void fails(int i) => failing.add('10.0.0.$i:5000');

    Set<int> pick() => {for (final hop in selector.selectHops()) hop.nodeId[0]};

    setUp(() {
      failing.clear();
      undialable.clear();
      selector = HopSelector(repo, dialFailing: judge);
      for (var i = 1; i <= 5; i++) {
        addPeer(repo, '10.0.0.$i:5000', i);
      }
    });

    test('are skipped while enough others remain', () {
      addPeer(repo, '10.0.0.6:5000', 6);
      fails(1);
      fails(2);
      // Failing, but connected before.
      fails(3);
      repo.updatePeer('10.0.0.3:5000', isSuccess: true);
      final seen = <int>{};
      for (var run = 0; run < 60; run++) {
        seen.addAll(pick());
      }
      expect(seen, {3, 4, 5, 6});
    });

    // 1 and 2 work, 3 worked before, 4 delivers but we cannot dial it.
    test('stay eligible when only failing or avoided nodes would make up '
        'the path', () {
      for (var avoided = 0; avoided < 2; avoided++) {
        final scorer = NodeScorer();
        final repo = InMemoryPeerRepository();
        for (var i = 1; i <= 4; i++) {
          addPeer(repo, '10.0.0.$i:5000', i);
        }
        repo.updatePeer('10.0.0.3:5000', isSuccess: true);
        failing.clear();
        fails(4);
        if (avoided == 0) {
          fails(3);
        } else {
          final gone = HEX.encode(List<int>.filled(20, 3));
          for (var i = 0; i < 3; i++) {
            scorer.recordFailure([gone]);
          }
        }
        final selector = HopSelector(
          repo,
          dialFailing: judge,
          nodeScorer: scorer,
        );
        var used = 0;
        for (var run = 0; run < 60; run++) {
          if (selector.selectHops().any((hop) => hop.nodeId[0] == 4)) used++;
        }
        expect(used, greaterThan(0));
      }
    });

    test('stay eligible when the others are too few', () {
      for (var i = 1; i <= 3; i++) {
        fails(i);
      }
      final seen = <int>{};
      for (var run = 0; run < 60; run++) {
        final hops = pick();
        expect(hops, hasLength(3));
        seen.addAll(hops);
      }
      expect(seen, {1, 2, 3, 4, 5});
    });

    test('count as reachable with a second address not failing', () {
      fails(1);
      fails(2);
      fails(3);
      addPeer(repo, 'name:5000', 1);
      for (var run = 0; run < 20; run++) {
        expect(pick(), {1, 4, 5});
      }
    });

    test('are judged by the addresses the client can dial', () {
      fails(1);
      fails(2);
      addPeer(repo, 'v6:of:1', 1);
      undialable.add('v6:of:1');
      // A node known under such an address only is never skipped.
      undialable.add('10.0.0.3:5000');
      for (var run = 0; run < 20; run++) {
        expect(pick(), {3, 4, 5});
      }
    });

    test('do not count towards leaving out a named node', () {
      fails(4);
      final connected = {
        for (var i = 2; i <= 4; i++) HEX.encode(List<int>.filled(20, i)),
      };
      final soft = HopSelector(
        repo,
        dialFailing: judge,
        connectedNodeIds: () => connected,
        softExclude: () => (addresses: {'10.0.0.1:5000'}, nodeIds: <String>{}),
      );
      var named = 0;
      for (var run = 0; run < 60; run++) {
        if (soft.selectHops().any((hop) => hop.nodeId[0] == 1)) named++;
      }
      expect(named, greaterThan(0));
    });
  });
}
