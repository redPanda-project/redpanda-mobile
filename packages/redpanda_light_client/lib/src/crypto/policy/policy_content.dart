import 'dart:typed_data';

import '../api/api.dart';
import '../proto/proto.dart';
import '../suite/suite.dart';
import 'policy_decision.dart';

/// The state a policy gives a suite (MS-CA spec §6.2), in the order of the
/// wire values.
enum SuiteState {
  /// Offered and accepted under a testnet root only.
  experimental,
  active,
  preferred,

  /// Accepted, no longer offered.
  sunset,
  forbidden;

  /// A rule without a state is [experimental]; a value this build does not
  /// know is [forbidden].
  static SuiteState fromWire(int? value) => value == null
      ? experimental
      : value < values.length
      ? values[value]
      : forbidden;
}

/// One rule of a policy.
final class SuiteRule {
  /// May name a suite this build does not ship.
  final SuiteId suite;
  final SuiteState state;

  /// A hint for logs and UI only, a `uint64` on the wire.
  final int sunsetHint;

  const SuiteRule(this.suite, this.state, [this.sunsetHint = 0]);
}

/// The decoded `CryptoPolicy` together with its exact bytes, which are what
/// the root signs. Immutable.
///
/// **Not verified.** Decoding checks the form only: no signature, not the epoch
/// floor and not whether the root profile is the one a build trusts. Ids of
/// suites and algorithms that this build does not know are kept.
///
/// The form is never relaxed while builds that check the old form are running:
/// to them a policy in a relaxed form is [PolicyDecision.malformed], which
/// counts against whoever delivers it.
final class PolicyContent {
  static const int _maxRootProfile = 0xFFFF;

  /// The exact `policy` bytes, unmodifiable.
  final Uint8List bytes;

  /// `1..0xFFFF`.
  final int rootProfile;

  /// At least 1.
  final int epoch;

  /// Unix seconds, information only.
  final int issuedAt;

  /// In the order of the policy, one per suite.
  final List<SuiteRule> rules;

  /// The accepted operational signature sets, preference order, each
  /// ascending; at least one.
  final List<List<AlgId>> sigSets;

  PolicyContent._(
    this.bytes,
    WireCryptoPolicy message,
    this.rules,
    this.sigSets,
  ) : rootProfile = message.rootProfile,
      epoch = message.epoch,
      issuedAt = message.issuedAt;

  /// The content of [message], which was parsed from [bytes]. Throws
  /// [PolicyException].
  factory PolicyContent.of(
    PolicyLimits limits,
    WireCryptoPolicy message,
    List<int> bytes,
  ) {
    // uint64 on the wire: values from 2^63 are negative here
    if (message.rootProfile <= 0 ||
        message.rootProfile > _maxRootProfile ||
        message.epoch <= 0 ||
        message.issuedAt < 0 ||
        message.nodeSigSets.isEmpty) {
      throw PolicyException(PolicyDecision.malformed);
    }
    if (message.rules.length > limits.maxRules ||
        message.nodeSigSets.length > limits.maxSigSets) {
      throw PolicyException(PolicyDecision.tooLarge);
    }
    try {
      return PolicyContent._(
        Uint8List.fromList(bytes).asUnmodifiableView(),
        message,
        _rules(message.rules),
        _sigSets(limits, message.nodeSigSets),
      );
    } on MalformedCryptoMessageException {
      throw PolicyException(PolicyDecision.malformed);
    }
  }

  static List<SuiteRule> _rules(List<WireSuiteRule> entries) {
    final rules = <SuiteRule>[];
    final named = <SuiteId>{};
    for (final entry in entries) {
      final suite = suiteId(entry.suiteId);
      if (!named.add(suite)) {
        throw PolicyException(PolicyDecision.malformed);
      }
      rules.add(
        SuiteRule(suite, SuiteState.fromWire(entry.state), entry.sunsetHint),
      );
    }
    return List.unmodifiable(rules);
  }

  static List<List<AlgId>> _sigSets(
    PolicyLimits limits,
    List<List<int>> entries,
  ) {
    final sets = <List<AlgId>>[];
    for (final entry in entries) {
      if (entry.isEmpty) throw PolicyException(PolicyDecision.malformed);
      if (entry.length > limits.maxSigSetAlgorithms) {
        throw PolicyException(PolicyDecision.tooLarge);
      }
      final set = <AlgId>[];
      var previous = -1;
      for (final value in entry) {
        final id = algId(value);
        if (value <= previous) {
          throw PolicyException(PolicyDecision.malformed);
        }
        previous = value;
        set.add(id);
      }
      sets.add(List.unmodifiable(set));
    }
    return List.unmodifiable(sets);
  }
}
