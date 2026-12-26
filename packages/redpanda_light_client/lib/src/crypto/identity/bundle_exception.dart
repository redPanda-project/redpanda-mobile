/// Why a key bundle or an identity anchor is rejected; the names are those of
/// the node's `BundleException.Reason`.
enum BundleReason {
  tooLarge,

  /// Not protobuf, an id beyond 16 bits, or a signature block out of order.
  malformed,

  /// More `anchor_sigs` than the registry allows.
  anchorSigCount,

  /// The `identity_tlv` ends inside an entry.
  anchorMalformed,
  anchorOrder,
  anchorUnknownAlgorithm,
  anchorSet,
  anchorKey,
  powNonce,
  seq,
  notAfter,
  sigKeyCount,
  sigKeyOrder,
  sigKeyUnknownAlgorithm,
  sigKey,
  kemKeyCount,
  kemKeyOrder,
  kemKey,
  suiteCount,
  suiteDuplicate,

  /// These exact bytes failed their signature verification before.
  knownBad,

  /// Not the fingerprint and `seq` the caller asked for.
  unexpectedRef,

  /// The announced bundle's `sig_keys` are not of the algorithms of the peer's
  /// signature.
  signatureAlgorithms,

  /// A bundle with this `seq` or a higher one is already known.
  seqNotHigher,

  /// Rule (c): the policy does not accept the algorithms of the `sig_keys`.
  sigSet,
  expired,
  notAfterTooFar,
  proofOfWork,

  /// The anchor signatures are not one of the right length per anchor key.
  anchorSignatureShape,
  anchorSignature,
}

/// A key bundle or identity anchor is rejected.
final class BundleException implements Exception {
  final BundleReason reason;

  BundleException(this.reason);

  @override
  String toString() => 'BundleException: ${reason.name}';
}
