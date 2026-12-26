import 'dart:typed_data';

import '../api/api.dart';
import '../proto/proto.dart';
import '../suite/suite.dart';
import 'bundle_exception.dart';
import 'identity_anchor.dart';

/// The decoded `KeyBundle` of MS-CA spec §3.2 together with its exact bytes,
/// which are what the anchor signs.
///
/// **Not verified.** Decoding checks the form of the bundle and rules (a) and
/// (b) on its anchor. It checks no signature, no proof of work, not whether
/// `not_after` has passed and not the policy's rule (c) on `sig_keys`.
final class BundleContent {
  /// The exact `bundle` bytes, unmodifiable.
  final Uint8List bytes;

  final IdentityAnchor anchor;
  final Uint8List powNonce;

  /// At least 1.
  final int seq;

  /// Unix seconds, at least 1.
  final int notAfter;

  /// The operational signature keys, one per algorithm, ascending.
  final List<PublicKey> sigKeys;

  /// The static key-agreement keys of algorithms this build knows, ascending.
  final List<PublicKey> kemKeys;

  /// ONION suites in preference order; may name suites this build does not
  /// ship.
  final List<SuiteId> suites;

  BundleContent._({
    required this.bytes,
    required this.anchor,
    required this.powNonce,
    required this.seq,
    required this.notAfter,
    required this.sigKeys,
    required this.kemKeys,
    required this.suites,
  });

  /// Reads the `bundle` bytes from the other side, cheap checks first; throws
  /// [BundleException].
  factory BundleContent.decode(SuiteRegistry registry, List<int> bytes) {
    final limits = registry.bundleLimits;
    if (bytes.length > limits.maxSignedBundleBytes) {
      throw BundleException(BundleReason.tooLarge);
    }
    final copy = Uint8List.fromList(bytes).asUnmodifiableView();
    try {
      final message = WireKeyBundle.parse(copy);
      final anchor = IdentityAnchor.decode(registry, message.identityTlv);
      if (message.powNonce.length != limits.powNonceLength) {
        throw BundleException(BundleReason.powNonce);
      }
      // uint64 on the wire: values from 2^63 are negative here
      if (message.seq <= 0) throw BundleException(BundleReason.seq);
      if (message.notAfter <= 0) throw BundleException(BundleReason.notAfter);
      return BundleContent._(
        bytes: copy,
        anchor: anchor,
        // its own buffer: the parsed field is a view into one as large as
        // the whole bundle, and a cache keeps this value
        powNonce: Uint8List.fromList(message.powNonce).asUnmodifiableView(),
        seq: message.seq,
        notAfter: message.notAfter,
        sigKeys: _sigKeys(registry, message.sigKeys),
        kemKeys: _kemKeys(registry, message.kemKeys),
        suites: _suites(limits, message.suites),
      );
    } on MalformedCryptoMessageException {
      throw BundleException(BundleReason.malformed);
    }
  }

  static List<PublicKey> _sigKeys(
    SuiteRegistry registry,
    List<WireTypedKey> entries,
  ) {
    if (entries.isEmpty || entries.length > registry.bundleLimits.maxSigKeys) {
      throw BundleException(BundleReason.sigKeyCount);
    }
    final keys = <PublicKey>[];
    var previous = -1;
    for (final entry in entries) {
      final id = algId(entry.algId);
      if (entry.algId <= previous) {
        throw BundleException(BundleReason.sigKeyOrder);
      }
      previous = entry.algId;
      final verifier =
          registry.findVerifier(id) ??
          (throw BundleException(BundleReason.sigKeyUnknownAlgorithm));
      if (!verifier.isValidPublicKey(entry.key)) {
        throw BundleException(BundleReason.sigKey);
      }
      keys.add(verifier.publicKeyFromBytes(entry.key));
    }
    return List.unmodifiable(keys);
  }

  /// Keys of algorithms this build does not know are skipped: a later build
  /// may add one.
  static List<PublicKey> _kemKeys(
    SuiteRegistry registry,
    List<WireTypedKey> entries,
  ) {
    if (entries.length > registry.bundleLimits.maxKemKeys) {
      throw BundleException(BundleReason.kemKeyCount);
    }
    final keys = <PublicKey>[];
    var previous = -1;
    for (final entry in entries) {
      final id = algId(entry.algId);
      if (entry.algId <= previous) {
        throw BundleException(BundleReason.kemKeyOrder);
      }
      previous = entry.algId;
      if (entry.key.isEmpty) throw BundleException(BundleReason.kemKey);
      final port = registry.findOnionKeyAgreement(id);
      if (port == null) continue;
      if (entry.key.length != port.publicKeyLength) {
        throw BundleException(BundleReason.kemKey);
      }
      keys.add(port.publicKeyFromBytes(entry.key));
    }
    return List.unmodifiable(keys);
  }

  static List<SuiteId> _suites(BundleLimits limits, List<int> entries) {
    if (entries.length > limits.maxSuites) {
      throw BundleException(BundleReason.suiteCount);
    }
    final suites = <SuiteId>[];
    for (final entry in entries) {
      final suite = suiteId(entry);
      if (suites.contains(suite)) {
        throw BundleException(BundleReason.suiteDuplicate);
      }
      suites.add(suite);
    }
    return List.unmodifiable(suites);
  }
}

/// The two parts of a `SignedKeyBundle`, not verified and the bundle not yet
/// decoded.
final class SignedBundle {
  /// Signature context of the anchor signatures over the `bundle` bytes.
  static const String signatureContext = 'key bundle';

  /// The signed bytes, unmodifiable.
  final Uint8List bundle;

  final SignatureBlock anchorSigs;

  SignedBundle._(this.bundle, this.anchorSigs);

  /// Splits wire bytes from the other side; the size is checked before
  /// anything is parsed. Throws [BundleException].
  factory SignedBundle.decode(SuiteRegistry registry, List<int> wire) {
    final limits = registry.bundleLimits;
    if (wire.length > limits.maxSignedBundleBytes) {
      throw BundleException(BundleReason.tooLarge);
    }
    try {
      final message = WireSignedKeyBundle.parse(wire);
      // before any entry is translated
      if (message.anchorSigs.length > limits.maxAnchorSigs) {
        throw BundleException(BundleReason.anchorSigCount);
      }
      return SignedBundle._(message.bundle, signatureBlock(message.anchorSigs));
    } on MalformedCryptoMessageException {
      throw BundleException(BundleReason.malformed);
    }
  }

  /// The canonical envelope of the two parts: nothing unsigned that came with
  /// them is in it.
  Uint8List encode() => WireSignedKeyBundle(
    bundle: bundle,
    anchorSigs: wireSignatures(anchorSigs),
  ).encode().asUnmodifiableView();
}
