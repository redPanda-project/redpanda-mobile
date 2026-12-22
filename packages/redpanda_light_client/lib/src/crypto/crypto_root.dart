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
///
/// Production code gets its root from [crypto] and nowhere else: the
/// factories below take a provider or a random source from the caller and
/// are `@visibleForTesting`, and the import rule
/// (`test/crypto_core/crypto_import_rule_test.dart`) rejects their names in
/// shipped code, so that no root with injected randomness is built
/// unnoticed.
final class CryptoRoot {
  /// Wires [provider] with the standard rows.
  @visibleForTesting
  factory CryptoRoot.of(CryptoProvider provider) =>
      CryptoRoot.fromRegistry(SuiteRegistry.standard(provider));

  /// Wires a ready [registry], for a test that registers rows of its own
  /// next to the standard ones.
  ///
  /// [random] and [digest] come from [SuiteRegistry.provider], the provider
  /// the registry resolved its suites against, so that key generation in
  /// the suites and [random] always draw from the same source.
  ///
  /// Throws [ArgumentError] if [registry] or its provider lacks one of the
  /// suites, the signature scheme or the hash the root wires: a root that
  /// cannot be built is a programming error, as with [SuiteRegistry].
  @visibleForTesting
  factory CryptoRoot.fromRegistry(SuiteRegistry registry) {
    try {
      return CryptoRoot._(
        registry: registry,
        link: registry.link(StandardSuites.linkP23),
        onion: registry.onion(StandardSuites.onionC1),
        e2e: registry.e2e(StandardSuites.e2eC1),
        signatures: registry.signatureScheme(StandardSuites.ed25519),
        random: registry.provider.random,
        digest: registry.provider.digest(StandardSuites.hkdfSha256),
      );
    } on UnknownCryptoIdException catch (e, stackTrace) {
      Error.throwWithStackTrace(ArgumentError(e.message), stackTrace);
    }
  }

  /// The real algorithms. [random] replaces the secure system source, for
  /// tests that need reproducible keys and nonces.
  @visibleForTesting
  factory CryptoRoot.standard({RandomSource? random}) =>
      CryptoRoot.of(StandardCryptoProvider(random: random));

  /// The production root: the real algorithms with the secure system
  /// random source. Takes nothing from the caller.
  factory CryptoRoot._production() =>
      CryptoRoot.fromRegistry(SuiteRegistry.standard(StandardCryptoProvider()));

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

  /// Today's transport suite (L-P23, the protocol-23 link).
  final LinkSuite link;

  /// Today's onion suite (O-C1).
  final OnionSuite onion;

  /// Today's end-to-end suite (E-C1).
  final E2eSuite e2e;

  /// Today's signature scheme (Ed25519).
  final SignatureScheme signatures;

  /// The random source of the provider behind [registry]: the one the
  /// suites' and [signatures]' key generation draws from.
  final RandomSource random;

  /// SHA-256, synchronous.
  final Digest digest;
}

CryptoRoot? _crypto;

CryptoRoot Function() _build = CryptoRoot._production;

/// The crypto core of the current isolate, built on first use.
///
/// Throws [StateError] if it cannot be built, whatever the build threw: the
/// first access may happen while protocol code parses bytes of a peer, and
/// that code treats [ArgumentError], [FormatException] and
/// [UnknownCryptoIdException] as a rejected input. The message and the stack
/// trace of the cause are kept.
CryptoRoot get crypto => _crypto ??= _buildCrypto();

CryptoRoot _buildCrypto() {
  try {
    return _build();
  } catch (e, stackTrace) {
    Error.throwWithStackTrace(
      StateError('the crypto core cannot be built: $e'),
      stackTrace,
    );
  }
}

/// Replaces [crypto] for the current isolate until [resetCryptoForTesting].
///
/// The override does not cross isolates: code that runs in a spawned
/// isolate (the worker of `IsolateClient`) builds its own standard root
/// with the secure random source. A test that needs reproducible bytes must
/// drive the in-isolate client, or hand the seed to the worker itself.
@visibleForTesting
void overrideCryptoForTesting(CryptoRoot root) {
  _crypto = root;
}

/// Makes the next [crypto] accesses build their root with [build] until
/// [resetCryptoForTesting], for a test of a root that cannot be built.
@visibleForTesting
void overrideCryptoBuildForTesting(CryptoRoot Function() build) {
  _crypto = null;
  _build = build;
}

/// Drops the overrides (and the cached instance); the next [crypto] access
/// builds the standard root again.
@visibleForTesting
void resetCryptoForTesting() {
  _crypto = null;
  _build = CryptoRoot._production;
}
