/// What became of a signed policy. Whether the effective policy changed is not
/// told by it: compare `PolicyService.current` before and after.
enum PolicyDecision {
  /// Verified, newer than the effective policy, stored and in effect.
  applied,

  /// The signed bytes of the effective policy; its signatures are not looked
  /// at.
  same,

  /// Larger than a limit of this build, in bytes or in the number of entries.
  tooLarge,

  /// Not protobuf, a value out of range or a list the form does not allow.
  malformed,

  /// The epoch is below the lowest one this build accepts.
  belowFloor,

  /// Made for another root profile than the one this build trusts.
  wrongRoot,

  lowerEpoch,

  /// Not below the effective policy, but not above a stored one that this
  /// build cannot use.
  superseded,

  /// Another policy of the effective epoch with a valid cheap signature; the
  /// effective policy stays.
  equivocation,

  /// Not one signature of the right length per algorithm of the root profile.
  signatureShape,

  badSignature,

  /// The store failed; the policy was not applied.
  notStored,
}

/// A policy is rejected; [decision] says why.
final class PolicyException implements Exception {
  final PolicyDecision decision;

  PolicyException(this.decision);

  @override
  String toString() => 'PolicyException: ${decision.name}';
}

/// What became of a signed policy that was handed in.
final class PolicyResult {
  final PolicyDecision decision;

  /// The epoch the policy states, 0 if it could not be read; not verified
  /// unless [decision] says so.
  final int epoch;

  const PolicyResult(this.decision, this.epoch);

  /// Whether the sender of the policy is to blame. For a penalty held in
  /// memory only: the message that carries a policy does not authenticate who
  /// sent it.
  ///
  /// [claimedEpoch] is the epoch the sender had announced before it delivered
  /// the policy, 0 if none.
  bool countsAgainstSender(int claimedEpoch) => switch (decision) {
    PolicyDecision.malformed ||
    PolicyDecision.signatureShape ||
    PolicyDecision.badSignature => true,
    // An old policy is no fault. It counts if a higher one had been announced.
    PolicyDecision.lowerEpoch ||
    PolicyDecision.belowFloor => claimedEpoch > epoch,
    _ => false,
  };

  @override
  String toString() => 'PolicyResult(${decision.name}, epoch $epoch)';
}
