import '../../crypto/api/api.dart';
import '../../crypto/policy/policy.dart';
import '../../crypto/suite/suite.dart';

/// Why a standing connection has to be made anew under the policy in force.
enum RenewalReason {
  /// Its LINK suite is no longer accepted.
  suiteRefused,

  /// The signature set of the node's bundle is no longer accepted.
  signaturesRefused,

  /// Another suite is the first choice by now.
  suitePreference,
}

/// What a finished handshake has agreed on, which a connection keeps while the
/// policy moves on. Java: `im.redpanda.transport.v24.LinkTermsV24`.
final class LinkTerms {
  /// The number of the LINK suite.
  final int suite;

  /// The suites the node accepts, as its hello listed them.
  final List<int> peerSuites;

  /// The suites accepted under the policy of the own hello.
  final List<int> acceptedSuites;

  final int ownEpoch;
  final int peerEpoch;

  /// The algorithms of the node's bundle.
  final List<AlgId> signatureAlgorithms;

  LinkTerms({
    required this.suite,
    required this.peerSuites,
    required this.acceptedSuites,
    required this.ownEpoch,
    required this.peerEpoch,
    required this.signatureAlgorithms,
  });

  /// Null if [policy] leaves the connection as it is.
  RenewalReason? judge(SuiteRegistry registry, AppliedPolicy policy) {
    final negotiator = LinkNegotiator(registry, policy);
    if (negotiator.select(suite) == null) return RenewalReason.suiteRefused;
    if (!policy.acceptsSigSet(signatureAlgorithms)) {
      return RenewalReason.signaturesRefused;
    }
    if (ownEpoch >= policy.epoch && peerEpoch >= policy.epoch) return null;
    // A suite the node's hello did not name counts as one it cannot use only
    // if that says something: its hello named this epoch or a later one, or
    // both sides made the handshake under one epoch whose policy accepted it.
    bool cannot(int number) =>
        !peerSuites.contains(number) &&
        (peerEpoch >= policy.epoch ||
            (peerEpoch == ownEpoch && acceptedSuites.contains(number)));
    final first = negotiator
        .acceptance()
        .where((number) => !cannot(number))
        .firstOrNull;
    return first == null || first == suite
        ? null
        : RenewalReason.suitePreference;
  }
}
