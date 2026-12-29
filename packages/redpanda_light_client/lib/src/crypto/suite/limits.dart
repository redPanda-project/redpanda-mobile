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

  /// Most bundles a node hands out on one connection within a day.
  final int fetchesPerConnectionAndDay;

  /// Throws [ArgumentError] unless every value is positive,
  /// [renewAfterSeconds] is below [maxLifetimeSeconds] and the proof of work
  /// can be met.
  BundleLimits({
    required this.fetchesPerConnectionAndDay,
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

/// The registry values of the protocol-24 handshake that a dialer needs (MS-CA
/// spec §4.1, §4.2): sizes in bytes, the deadline in seconds, all of them
/// positive. A frame size is the largest `length` field of a frame of that
/// type, with the tag if the body is encrypted. Java:
/// `im.redpanda.crypto.suite.HandshakeLimits`.
final class HandshakeLimits {
  /// Largest `Identity`.
  final int identityMaxBytes;

  /// Largest `Verify`.
  final int verifyMaxBytes;

  /// Largest `PolicyOffer`.
  final int offerMaxBytes;

  /// Largest `Alert`.
  final int alertMaxBytes;

  /// Largest of every other handshake message.
  final int messageMaxBytes;

  /// Time a handshake has to finish.
  final int deadlineSeconds;

  /// Throws [ArgumentError] unless every value is positive.
  HandshakeLimits({
    required this.identityMaxBytes,
    required this.verifyMaxBytes,
    required this.offerMaxBytes,
    required this.alertMaxBytes,
    required this.messageMaxBytes,
    required this.deadlineSeconds,
  }) {
    _positive({
      'identityMaxBytes': identityMaxBytes,
      'verifyMaxBytes': verifyMaxBytes,
      'offerMaxBytes': offerMaxBytes,
      'alertMaxBytes': alertMaxBytes,
      'messageMaxBytes': messageMaxBytes,
      'deadlineSeconds': deadlineSeconds,
    });
  }
}

/// The content sizes of the DHT records of protocol 24, in bytes. Java:
/// `im.redpanda.crypto.suite.DhtRecordLimits`.
final class DhtRecordLimits {
  /// Exact content length of a channel record.
  final int channelRecordBytes;

  /// Exact content length of a mailbox announcement.
  final int mailboxRecordBytes;

  /// Throws [ArgumentError] unless both values are positive.
  DhtRecordLimits({
    required this.channelRecordBytes,
    required this.mailboxRecordBytes,
  }) {
    _positive({
      'channelRecordBytes': channelRecordBytes,
      'mailboxRecordBytes': mailboxRecordBytes,
    });
  }
}

void _positive(Map<String, int> values) {
  for (final MapEntry(key: name, :value) in values.entries) {
    if (value <= 0) throw ArgumentError('$name must be positive: $value');
  }
}
