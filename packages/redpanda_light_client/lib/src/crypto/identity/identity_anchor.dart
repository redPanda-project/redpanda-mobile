import 'dart:typed_data';

import '../api/api.dart';
import '../suite/suite.dart';
import 'bundle_exception.dart';
import 'fingerprint.dart';

/// The immutable keys of an identity (MS-CA spec §3.1):
///
/// ```
/// identity_tlv = for each anchor key, ascending AlgId: u16(alg_id) ‖ u16(len) ‖ key
/// fingerprint  = SHA-256("rp-identity-v1" ‖ identity_tlv)
/// ```
///
/// An instance satisfies rules (a) and (b): one key per algorithm, ascending,
/// and the algorithms of one anchor set of the registry.
final class IdentityAnchor {
  static const int _entryHeaderLength = 4;

  /// The exact `identity_tlv` bytes, unmodifiable.
  final Uint8List tlv;

  /// One key per algorithm, ascending.
  final List<PublicKey> keys;

  /// The anchor set of these keys: what signs and verifies a bundle of this
  /// identity.
  final SignatureSet signatureSet;

  final Fingerprint fingerprint;

  IdentityAnchor._(this.tlv, this.keys, this.signatureSet, this.fingerprint);

  /// Reads an `identity_tlv` from the other side; throws [BundleException].
  factory IdentityAnchor.decode(SuiteRegistry registry, List<int> tlv) {
    if (tlv.length > registry.bundleLimits.maxSignedBundleBytes) {
      throw BundleException(BundleReason.tooLarge);
    }
    final copy = Uint8List.fromList(tlv).asUnmodifiableView();
    final algIds = <AlgId>[];
    final verifiers = <Verifier>[];
    final encodedKeys = <Uint8List>[];
    var previous = -1;
    var position = 0;
    while (position < copy.length) {
      if (copy.length - position < _entryHeaderLength) {
        throw BundleException(BundleReason.anchorMalformed);
      }
      final algId = AlgId.readFrom(copy, position);
      final order = copy[position] << 8 | copy[position + 1];
      final keyLength = copy[position + 2] << 8 | copy[position + 3];
      position += _entryHeaderLength;
      if (keyLength > copy.length - position) {
        throw BundleException(BundleReason.anchorMalformed);
      }
      if (order <= previous) {
        throw BundleException(BundleReason.anchorOrder);
      }
      previous = order;
      verifiers.add(
        registry.findVerifier(algId) ??
            (throw BundleException(BundleReason.anchorUnknownAlgorithm)),
      );
      algIds.add(algId);
      encodedKeys.add(copy.sublist(position, position + keyLength));
      position += keyLength;
    }
    final set =
        registry.anchorSetOf(algIds) ??
        (throw BundleException(BundleReason.anchorSet));
    final keys = <PublicKey>[];
    for (var i = 0; i < verifiers.length; i++) {
      if (!verifiers[i].isValidPublicKey(encodedKeys[i])) {
        throw BundleException(BundleReason.anchorKey);
      }
      keys.add(verifiers[i].publicKeyFromBytes(encodedKeys[i]));
    }
    final digest = registry.fixedPurposeDigest(FixedPurpose.fingerprint);
    return IdentityAnchor._(
      copy,
      List.unmodifiable(keys),
      set,
      Fingerprint(digest.hash([...latin1Bytes('rp-identity-v1'), ...copy])),
    );
  }
}
