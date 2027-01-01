import 'package:hex/hex.dart';

import '../crypto/api/api.dart';
import '../crypto/identity/identity.dart';
import '../crypto/suite/suite.dart';
import 'garlic_builder.dart';
import 'hop_selector.dart';

/// The hops of one path on protocol 24: all under one [suite], with the keys
/// of that suite.
typedef HopPath = ({
  OnionSuite suite,
  List<GarlicHop> hops,

  /// Unix seconds: the earliest `not_after` of the bundles of [hops].
  int notAfter,
});

/// Chooses hops on protocol 24 (MS-CA spec §5) from verified key bundles
/// alone; the peer table gives no key. The node id of a hop is the start of its
/// fingerprint. Which hops are preferred is up to the [HopSelector].
///
/// Hops are spread over the nodes that named them: a bundle named by several
/// counts for itself, any other goes with the one node that named it (a
/// connected node with itself), and a path takes one of each such node while
/// others are left. Bundles without a known namer, and those of a connected
/// node that is left out, are taken only when nothing else usable is left.
class BundleHopSelector {
  final HopSelector _selector;
  final SuiteRegistry _registry;

  /// The ONION suites of the policy to produce with, best first.
  final List<SuiteId> Function() _suiteOrder;

  /// The verified, unexpired and policy-accepted bundles of others.
  final Map<Fingerprint, VerifiedBundle> Function() _bundles;
  final Set<Fingerprint> Function() _connectedNodes;
  final Set<Fingerprint> Function(Fingerprint) _namedBy;

  /// False in tests that rule out relays; the closing node and [hopFor] stay.
  final bool _relays;

  /// Hop keys (hex) that cannot be used; a node with such a key is left out for
  /// the rest of the run. By key, so that a wrong key named by somebody else
  /// does not take the node with it.
  final Set<String> unusableKeys = {};

  BundleHopSelector(
    this._selector, {
    required this._registry,
    required this._suiteOrder,
    required this._bundles,
    required this._connectedNodes,
    required this._namedBy,
    this._relays = true,
  });

  static String nodeIdOf(Fingerprint fingerprint) =>
      HEX.encode(fingerprint.bytes.sublist(0, GarlicHop.nodeIdLength));

  /// Up to [count] relays, followed by the node [closingNodeId] if one is
  /// given. The suite is the first of the policy with which the path is full,
  /// else the one with the most hops. Null if there is no hop, or if the
  /// closing node has no bundle with a suite of the policy.
  HopPath? selectPath({
    int count = 3,
    String? closingNodeId,
    Set<String> excludeAddresses = const {},
    Set<String> excludeNodeIds = const {},
    // see [HopSelector.choose]
    Set<String> preferWithout = const {},
  }) {
    final bundles = _byNodeId();
    final connected = _connectedNodes();
    String? voucherOf(String nodeId) {
      final fingerprint = bundles[nodeId]!.fingerprint;
      if (connected.contains(fingerprint)) return nodeId;
      final namers = _namedBy(fingerprint).difference({fingerprint});
      if (namers.length > 1) return null;
      // '' stands for no known namer
      return namers.isEmpty ? '' : nodeIdOf(namers.single);
    }

    final excluded = {
      ...excludeNodeIds,
      ?closingNodeId,
      for (final address in excludeAddresses) ?_selector.knownNodeId(address),
    };

    final taken = {
      '',
      for (final fingerprint in connected)
        if (excluded.contains(nodeIdOf(fingerprint))) nodeIdOf(fingerprint),
    };

    HopPath? best;
    var bestRelays = -1;
    for (final suite in _suites()) {
      final closing = closingNodeId == null
          ? null
          : _keyOf(bundles[closingNodeId], suite);
      if (closingNodeId != null && closing == null) continue;
      final relays = _selector.choose(
        [
          for (final MapEntry(:key, :value) in bundles.entries)
            if (_relays &&
                !excluded.contains(key) &&
                _keyOf(value, suite) != null)
              key,
        ],
        count: count,
        voucherOf: voucherOf,
        preferWithout: preferWithout,
        takenVouchers: {
          ...taken,
          if (closingNodeId != null) ?voucherOf(closingNodeId),
        },
      );
      if (relays.length <= bestRelays) continue;
      final ids = [...relays, ?closingNodeId];
      if (ids.isEmpty) continue;
      best = _path(suite, [for (final id in ids) bundles[id]!]);
      bestRelays = relays.length;
      if (relays.length == count) break;
    }
    return best;
  }

  /// The one hop [nodeId] from its bundle, under [suite] or else the first of
  /// the policy it has; null without such a bundle.
  HopPath? hopFor(String nodeId, {OnionSuite? suite}) {
    final bundle = _byNodeId()[nodeId];
    for (final candidate in _suites()) {
      if (suite != null && candidate.id != suite.id) continue;
      if (_keyOf(bundle, candidate) != null) return _path(candidate, [bundle!]);
    }
    return null;
  }

  /// Whether a node outside [excludeNodeIds] can be a hop.
  bool hasRelay({Set<String> excludeNodeIds = const {}}) =>
      _byNodeId().entries.any(
        (entry) =>
            !excludeNodeIds.contains(entry.key) &&
            _suites().any((suite) => _keyOf(entry.value, suite) != null),
      );

  /// The key values (hex, top bit cleared) no shared secret can be made with.
  static final Set<String> _noSecret = {
    '00' * 32,
    '01${'00' * 31}',
    'e0eb7a7c3b41b8ae1656e3faf19fc46ada098deb9c32b1fd866205165f49b800',
    '5f9c95bca3508c24b1d0b1559c83ef5b04445cc4581c8e86d8224eddd09f1157',
    'ec${'ff' * 30}7f',
    'ed${'ff' * 30}7f',
    'ee${'ff' * 30}7f',
  };

  /// What [_isUsable] found, by key (hex).
  final Map<String, bool> _checked = {};

  bool _isUsable(PublicKey key) {
    final hex = HEX.encode(key.bytes);
    if (unusableKeys.contains(hex)) return false;
    return _checked[hex] ??=
        key.bytes.length != 32 ||
        !_noSecret.contains(
          HEX.encode([...key.bytes.sublist(0, 31), key.bytes[31] & 0x7f]),
        );
  }

  Map<String, VerifiedBundle> _byNodeId() => {
    for (final MapEntry(:key, :value) in _bundles().entries)
      if (value.content.kemKeys.every(_isUsable)) nodeIdOf(key): value,
  };

  Iterable<OnionSuite> _suites() sync* {
    for (final id in _suiteOrder()) {
      final suite = _registry.findOnion(id);
      if (suite != null) yield suite;
    }
  }

  /// The key of [bundle] for [suite], if it announces the suite and has one.
  PublicKey? _keyOf(VerifiedBundle? bundle, OnionSuite suite) {
    if (bundle == null || !bundle.content.suites.contains(suite.id)) {
      return null;
    }
    for (final key in bundle.content.kemKeys) {
      if (key.alg == suite.dh.id) return key;
    }
    return null;
  }

  HopPath _path(OnionSuite suite, List<VerifiedBundle> bundles) => (
    suite: suite,
    hops: [
      for (final bundle in bundles)
        GarlicHop(
          nodeId: bundle.fingerprint.bytes.sublist(0, GarlicHop.nodeIdLength),
          encryptionPublicKey: _keyOf(bundle, suite)!.bytes,
        ),
    ],
    notAfter: bundles
        .map((bundle) => bundle.content.notAfter)
        .reduce((a, b) => a < b ? a : b),
  );
}
