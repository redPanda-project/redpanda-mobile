import '../api/api.dart';
import 'policy_view.dart';

/// Suite selection (MS-CA spec §4.4): pure functions of the offers and the
/// local policy. Pass one fixed state of the policy for a whole handshake,
/// such as `PolicyService.current`.
abstract final class SuiteSelector {
  /// What a dialer offers. It follows its policy only, never a failed
  /// handshake.
  static List<SuiteId> offer(PolicyView policy, Layer layer) =>
      policy.preferenceOrder(layer);

  /// What the accepting side selects: the first suite in its own order that
  /// was offered. Null means there is no common suite.
  static SuiteId? select(
    List<SuiteId> offered,
    PolicyView policy,
    Layer layer,
  ) {
    for (final suite in policy.acceptanceOrder(layer)) {
      if (offered.contains(suite)) return suite;
    }
    return null;
  }

  /// The check both sides repeat after authentication, against the policy in
  /// force by then, for the layer the suite was selected for.
  static bool stillAcceptable(
    SuiteId selected,
    PolicyView policy,
    Layer layer,
  ) => policy.acceptanceOrder(layer).contains(selected);
}
