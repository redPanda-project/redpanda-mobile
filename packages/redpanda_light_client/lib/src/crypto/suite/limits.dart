/// The registry values of identity key bundles (MS-CA spec §3.2): sizes in
/// bytes, times in seconds. All of them are positive and a bundle is renewed
/// before it expires. Java: `im.redpanda.crypto.suite.BundleLimits`.
final class BundleLimits {
  /// Largest `SignedKeyBundle`.
  final int maxSignedBundleBytes;

  /// Longest validity of a bundle.
  final int maxLifetimeSeconds;

  /// How far `not_after` may lie beyond now plus the lifetime.
  final int notAfterToleranceSeconds;

  /// Age from which a node renews its bundle.
  final int renewAfterSeconds;

  /// Exact length of the proof-of-work nonce.
  final int powNonceLength;

  /// Leading zero bits the proof of work needs.
  final int powLeadingZeroBits;

  final int maxKemKeys;
  final int maxSigKeys;
  final int maxAnchorSigs;
  final int maxSuites;

  /// Verified bundles kept.
  final int bundleCacheEntries;

  /// Evicted bundles remembered.
  final int tombstoneEntries;

  /// Failed bundles remembered.
  final int negativeCacheEntries;

  /// How long a failed bundle is remembered.
  final int negativeCacheSeconds;

  /// Throws [ArgumentError] unless every value is positive,
  /// [renewAfterSeconds] is below [maxLifetimeSeconds] and the proof of work
  /// can be met.
  BundleLimits({
    required this.maxSignedBundleBytes,
    required this.maxLifetimeSeconds,
    required this.notAfterToleranceSeconds,
    required this.renewAfterSeconds,
    required this.powNonceLength,
    required this.powLeadingZeroBits,
    required this.maxKemKeys,
    required this.maxSigKeys,
    required this.maxAnchorSigs,
    required this.maxSuites,
    required this.bundleCacheEntries,
    required this.tombstoneEntries,
    required this.negativeCacheEntries,
    required this.negativeCacheSeconds,
  }) {
    _positive({
      'maxSignedBundleBytes': maxSignedBundleBytes,
      'maxLifetimeSeconds': maxLifetimeSeconds,
      'notAfterToleranceSeconds': notAfterToleranceSeconds,
      'renewAfterSeconds': renewAfterSeconds,
      'powNonceLength': powNonceLength,
      'powLeadingZeroBits': powLeadingZeroBits,
      'maxKemKeys': maxKemKeys,
      'maxSigKeys': maxSigKeys,
      'maxAnchorSigs': maxAnchorSigs,
      'maxSuites': maxSuites,
      'bundleCacheEntries': bundleCacheEntries,
      'tombstoneEntries': tombstoneEntries,
      'negativeCacheEntries': negativeCacheEntries,
      'negativeCacheSeconds': negativeCacheSeconds,
    });
    if (renewAfterSeconds >= maxLifetimeSeconds) {
      throw ArgumentError('renewAfterSeconds must be below maxLifetimeSeconds');
    }
    // the search counts in a u64 and the proof of work is a 32-byte hash
    if (powNonceLength < 8 || powLeadingZeroBits > 256) {
      throw ArgumentError('proof of work limits cannot be met');
    }
  }
}

/// The registry limits of signed crypto policies (MS-CA spec §6); all of them
/// positive. Java: `im.redpanda.crypto.suite.PolicyLimits`.
///
/// A limit is never narrower than in an earlier release: a stored policy that
/// exceeds the limits of this build cannot be used.
final class PolicyLimits {
  /// Largest `SignedPolicy`.
  final int maxSignedPolicyBytes;

  /// Most suite rules of a policy.
  final int maxRules;

  /// Most accepted signature sets of a policy.
  final int maxSigSets;

  /// Most algorithms of one signature set.
  final int maxSigSetAlgorithms;

  /// Throws [ArgumentError] unless every value is positive.
  PolicyLimits({
    required this.maxSignedPolicyBytes,
    required this.maxRules,
    required this.maxSigSets,
    required this.maxSigSetAlgorithms,
  }) {
    _positive({
      'maxSignedPolicyBytes': maxSignedPolicyBytes,
      'maxRules': maxRules,
      'maxSigSets': maxSigSets,
      'maxSigSetAlgorithms': maxSigSetAlgorithms,
    });
  }
}

void _positive(Map<String, int> values) {
  for (final MapEntry(key: name, :value) in values.entries) {
    if (value <= 0) throw ArgumentError('$name must be positive: $value');
  }
}
