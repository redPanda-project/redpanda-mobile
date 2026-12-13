/// Testing-only entry points of the crypto core, for tests of this package
/// and of the app: swap the crypto core of the current isolate for one with
/// a deterministic random source.
///
/// ```dart
/// setUp(() => overrideCryptoForTesting(CryptoRoot.standard(random: seeded)));
/// tearDown(resetCryptoForTesting);
/// ```
///
/// **Never import this from shipped code** (`lib/`, `bin/`, `tool/`,
/// `integration_test/` of the package or the app): a root with injected
/// randomness makes every key and nonce predictable. The import rule
/// (`test/crypto_core/crypto_import_rule_test.dart`) fails on such an
/// import, and on the names exported here anywhere in shipped code.
library;

export 'src/crypto/api/api.dart' show RandomSource;
export 'src/crypto/crypto_root.dart'
    show CryptoRoot, overrideCryptoForTesting, resetCryptoForTesting;
