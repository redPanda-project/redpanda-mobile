import 'dart:typed_data';

import '../api/api.dart';
import '../proto/proto.dart';
import '../suite/suite.dart';
import 'policy_view.dart';
import 'suite_selector.dart';

/// A LINK suite a link can use: the suite and its id as the two bytes of the
/// wire. Java: `im.redpanda.crypto.policy.NegotiatedSuite`.
final class NegotiatedLink {
  final LinkSuite suite;

  /// `u16(suite_id)`, unmodifiable.
  final Uint8List tag;

  NegotiatedLink._(this.suite) : tag = suite.id.toBytes().asUnmodifiableView();
}

/// The LINK suite negotiation of the dialing side of one handshake in the
/// numbers of the hello fields, so that the protocol code never holds a suite
/// id. Only suites over a KEM take part. Java:
/// `im.redpanda.crypto.policy.LinkNegotiator`.
final class LinkNegotiator {
  final SuiteRegistry _registry;
  final PolicyView _policy;

  /// [policy] is one fixed state of the policy for the whole handshake, such as
  /// `PolicyService.current`.
  LinkNegotiator(this._registry, this._policy);

  /// What to offer, preferred first. The first entry is the suite of the key
  /// share.
  List<int> offer() => [
    for (final suite in _overKem(SuiteSelector.offer(_policy, Layer.link)))
      suiteIdValue(suite.id),
  ];

  /// Everything this side would accept, preference order.
  List<int> acceptance() => [
    for (final suite in _overKem(_policy.acceptanceOrder(Layer.link)))
      suiteIdValue(suite.id),
  ];

  /// The suite of [number], a suite number of a hello; null if this side does
  /// not accept it.
  NegotiatedLink? select(int number) {
    for (final suite in _overKem(_policy.acceptanceOrder(Layer.link))) {
      if (suiteIdValue(suite.id) == number) return NegotiatedLink._(suite);
    }
    return null;
  }

  /// The check both sides repeat after authentication, against the policy in
  /// force by then.
  bool stillAcceptable(NegotiatedLink selected, PolicyView current) =>
      SuiteSelector.stillAcceptable(selected.suite.id, current, Layer.link);

  Iterable<LinkSuite> _overKem(List<SuiteId> ids) sync* {
    for (final id in ids) {
      final suite = _registry.findLink(id);
      if (suite != null && suite.usesKem) yield suite;
    }
  }
}
