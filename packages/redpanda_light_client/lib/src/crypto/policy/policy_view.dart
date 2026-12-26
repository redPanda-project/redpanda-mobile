import 'dart:typed_data';

import '../api/api.dart';
import '../suite/suite.dart';
import 'policy_content.dart';
import 'policy_verifier.dart';

/// What a policy allows this build to use (MS-CA spec §6.2). A policy chooses
/// only among the suites the build ships: any other suite is
/// [SuiteState.forbidden], and so are a shipped suite without a rule and,
/// under every policy, a LINK row without a KEM (the protocol-23 link).
abstract interface class PolicyView {
  SuiteState stateOf(SuiteId suite);

  /// What to offer and produce, best first: preferred in the order of the
  /// rules, then active, then, under a testnet root only, experimental.
  List<SuiteId> preferenceOrder(Layer layer);

  /// What to accept, best first: preferred, active, sunset, then, under a
  /// testnet root only, experimental.
  List<SuiteId> acceptanceOrder(Layer layer);

  /// Whether the suite is in the [acceptanceOrder] of its layer.
  bool accepts(SuiteId suite);

  /// Whether an identity may sign with these algorithms: all members of at
  /// least one accepted set, and none that is in no accepted set.
  bool acceptsSigSet(List<AlgId> algIds);

  /// The layers without a shipped suite that is preferred or active (rule 4).
  /// Not empty means this build needs an update.
  List<Layer> get unusableLayers;

  int get epoch;

  /// Whether the root this build trusts is a testnet profile.
  bool get testnetRoot;
}

/// The view of one verified policy. Immutable.
final class AppliedPolicy implements PolicyView {
  final SuiteRegistry _registry;
  final PolicyContent content;

  /// The `SignedPolicy` bytes, to pass on; unmodifiable.
  final Uint8List signedPolicy;

  @override
  final bool testnetRoot;

  /// The states of the suites this build can use, in the order of the rules.
  final Map<SuiteId, SuiteState> _states = {};

  AppliedPolicy(
    this._registry,
    VerifiedPolicy verified, {
    required this.testnetRoot,
  }) : content = verified.content,
       signedPolicy = verified.signedPolicy {
    for (final rule in content.rules) {
      if (_usable(rule.suite)) _states[rule.suite] = rule.state;
    }
  }

  bool _usable(SuiteId suite) =>
      (_registry.findLink(suite)?.usesKem ?? false) ||
      _registry.findOnion(suite) != null ||
      _registry.findE2e(suite) != null;

  @override
  SuiteState stateOf(SuiteId suite) => _states[suite] ?? SuiteState.forbidden;

  @override
  List<SuiteId> preferenceOrder(Layer layer) => _inStates(layer, _offered);

  @override
  List<SuiteId> acceptanceOrder(Layer layer) => _inStates(layer, _accepted);

  @override
  bool accepts(SuiteId suite) => _accepted.contains(stateOf(suite));

  List<SuiteState> get _offered => [
    SuiteState.preferred,
    SuiteState.active,
    if (testnetRoot) SuiteState.experimental,
  ];

  List<SuiteState> get _accepted => [
    SuiteState.preferred,
    SuiteState.active,
    SuiteState.sunset,
    if (testnetRoot) SuiteState.experimental,
  ];

  List<SuiteId> _inStates(Layer layer, List<SuiteState> order) {
    final shipped = _registry.shipped(layer);
    return List.unmodifiable([
      for (final state in order)
        for (final MapEntry(key: suite, value: own) in _states.entries)
          if (own == state && shipped.contains(suite)) suite,
    ]);
  }

  @override
  bool acceptsSigSet(List<AlgId> algIds) =>
      content.sigSets.any((set) => set.every(algIds.contains)) &&
      algIds.every((id) => content.sigSets.any((set) => set.contains(id)));

  @override
  List<Layer> get unusableLayers => List.unmodifiable([
    for (final layer in Layer.values)
      if (preferenceOrder(
        layer,
      ).every((suite) => stateOf(suite) == SuiteState.experimental))
        layer,
  ]);

  @override
  int get epoch => content.epoch;

  @override
  String toString() => 'AppliedPolicy[epoch=$epoch]';
}
