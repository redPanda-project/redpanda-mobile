/// Composition root of the crypto core: the only file outside `provider/`
/// that imports `provider/` (MS-CA spec §8).
library;

import 'package:meta/meta.dart';

import 'api/api.dart';
import 'provider/standard_crypto_provider.dart';
import 'suite/suite.dart';

/// Today's suite per layer, the signature scheme, the random source and the
/// hash, wired once per isolate.
///
/// Protocol code reads ports and lengths from here (`crypto.link.aead`,
/// `crypto.signatures.signer`, `crypto.random`) and never names an
/// algorithm. Selecting a suite by id and policy later replaces exactly this
/// class.
final class CryptoRoot {
  /// Wires [provider] with the standard rows, or with [registry] when a test
  /// registers its own.
  factory CryptoRoot.of(CryptoProvider provider, {SuiteRegistry? registry}) {
    final suites = registry ?? SuiteRegistry.standard(provider);
    return CryptoRoot._(
      registry: suites,
      link: suites.link(StandardSuites.linkC1),
      onion: suites.onion(StandardSuites.onionC1),
      e2e: suites.e2e(StandardSuites.e2eC1),
      signatures: suites.signatureScheme(StandardSuites.ed25519),
      random: provider.random,
      digest: provider.digest(StandardSuites.hkdfSha256),
    );
  }

  /// The real algorithms. [random] replaces the secure system source, for
  /// tests that need reproducible keys and nonces.
  factory CryptoRoot.standard({RandomSource? random}) =>
      CryptoRoot.of(StandardCryptoProvider(random: random));

  const CryptoRoot._({
    required this.registry,
    required this.link,
    required this.onion,
    required this.e2e,
    required this.signatures,
    required this.random,
    required this.digest,
  });

  final SuiteRegistry registry;

  /// Today's transport suite (L-C1).
  final LinkSuite link;

  /// Today's onion suite (O-C1).
  final OnionSuite onion;

  /// Today's end-to-end suite (E-C1).
  final E2eSuite e2e;

  /// Today's signature scheme (Ed25519).
  final SignatureScheme signatures;

  final RandomSource random;

  /// SHA-256, synchronous.
  final Digest digest;
}

CryptoRoot? _crypto;

/// The crypto core of the current isolate, built on first use.
CryptoRoot get crypto => _crypto ??= CryptoRoot.standard();

/// Replaces [crypto] for the current isolate until [resetCryptoForTesting].
@visibleForTesting
void overrideCryptoForTesting(CryptoRoot root) {
  _crypto = root;
}

/// Drops an override (and the cached instance); the next [crypto] access
/// builds the standard root again.
@visibleForTesting
void resetCryptoForTesting() {
  _crypto = null;
}
