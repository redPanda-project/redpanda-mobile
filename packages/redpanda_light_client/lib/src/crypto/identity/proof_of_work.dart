import '../suite/suite.dart';
import 'fingerprint.dart';

/// The proof of work of an identity (MS-CA spec §3.1): `SHA-256d(fingerprint ‖
/// pow_nonce)` starts with the registry's number of zero bits.
abstract final class ProofOfWork {
  /// False as well for a nonce of the wrong length.
  static bool satisfies(
    SuiteRegistry registry,
    Fingerprint fingerprint,
    List<int> nonce,
  ) {
    final limits = registry.bundleLimits;
    if (nonce.length != limits.powNonceLength) return false;
    final digest = registry.fixedPurposeDigest(FixedPurpose.proofOfWork);
    final hash = digest.hash(digest.hash([...fingerprint.bytes, ...nonce]));
    for (var bit = 0; bit < limits.powLeadingZeroBits; bit++) {
      if (hash[bit ~/ 8] & (0x80 >> (bit % 8)) != 0) return false;
    }
    return true;
  }
}
