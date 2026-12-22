// The barrel exports only `crypto`, `CryptoRoot` and
// `AeadAuthenticationException` (pinned in crypto_import_rule_test.dart);
// this test needs the ports, ids and the override, so it imports `src/`.
import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/provider/secure_random_source.dart';
import 'package:redpanda_light_client/src/crypto/provider/standard_crypto_provider.dart';
import 'package:redpanda_light_client/src/crypto/suite/standard_suites.dart';
import 'package:redpanda_light_client/src/crypto/suite/suite_registry.dart';
import 'package:redpanda_light_client/src/domain/reverse_garlic_block.dart';
import 'package:redpanda_light_client/src/garlic/garlic_builder.dart';
import 'package:test/test.dart';

import 'support/fake_algorithms.dart';
import 'support/test_random_sources.dart';

void main() {
  tearDown(resetCryptoForTesting);

  test('crypto is built lazily, once per isolate', () {
    final first = crypto;
    expect(crypto, same(first));
    resetCryptoForTesting();
    expect(crypto, isNot(same(first)));
  });

  test('wires today\'s suite per layer, Ed25519, SHA-256 and the registry', () {
    // L-P23, O-C1 and E-C1, whatever else the registry ships.
    expect(crypto.link.id, const SuiteId(0x0100));
    expect(crypto.onion.id, const SuiteId(0x0201));
    expect(crypto.e2e.id, const SuiteId(0x0301));
    expect(crypto.link.usesKem, isFalse);
    expect(crypto.link.id.layer, Layer.link);
    expect(crypto.onion.id.layer, Layer.onion);
    expect(crypto.e2e.id.layer, Layer.e2e);
    expect(crypto.link, same(crypto.registry.link(crypto.link.id)));
    expect(crypto.onion, same(crypto.registry.onion(crypto.onion.id)));
    expect(crypto.e2e, same(crypto.registry.e2e(crypto.e2e.id)));

    // The lengths protocol code reads from the ports.
    for (final (dh, aead, kdf) in [
      (crypto.link.dh, crypto.link.aead, crypto.link.kdf),
      (crypto.onion.dh, crypto.onion.aead, crypto.onion.kdf),
      (crypto.e2e.dh, crypto.e2e.aead, crypto.e2e.kdf),
    ]) {
      expect(dh.publicKeyLength, 32);
      expect(dh.privateKeyLength, 32);
      expect(dh.sharedSecretLength, 32);
      expect(aead.keyLength, 32);
      expect(aead.nonceLength, 12);
      expect(aead.tagLength, 16);
      expect(kdf.hashLength, 32);
    }
    expect(crypto.onion.cellSize, 2048);
    expect(crypto.signatures.publicKeyLength, 32);
    expect(crypto.signatures.privateKeyLength, 32);
    expect(crypto.signatures.signatureLength, 64);
    expect(crypto.signatures.signer.id, crypto.signatures.id);
    expect(crypto.signatures.verifier.id, crypto.signatures.id);
    expect(crypto.digest.length, 32);
    expect(crypto.random.bytes(12), hasLength(12));
  });

  test('digest is SHA-256', () {
    expect(crypto.digest.hash('abc'.codeUnits).sublist(0, 4), [
      0xba,
      0x78,
      0x16,
      0xbf,
    ]);
  });

  test('an end-to-end use through the root only', () async {
    final alice = await crypto.e2e.dh.generateKeyPair();
    final bob = await crypto.e2e.dh.generateKeyPair();
    final shared = await crypto.e2e.dh.agree(alice.privateKey, bob.publicKey);
    final key = await crypto.e2e.kdf.derive(
      ikm: shared,
      salt: const [],
      info: latin1Bytes('root-test'),
      length: crypto.e2e.aead.keyLength,
    );
    final nonce = crypto.random.bytes(crypto.e2e.aead.nonceLength);
    final sealed = await crypto.e2e.aead.seal(key, nonce, [1, 2, 3], const []);
    expect(await crypto.e2e.aead.open(key, nonce, sealed, const []), [1, 2, 3]);

    final identity = await crypto.signatures.signer.generateKeyPair();
    final signature = await crypto.signatures.signer.sign(
      identity.privateKey,
      sealed,
    );
    expect(
      await crypto.signatures.verifier.verify(
        crypto.signatures.verifier.publicKeyFromBytes(identity.publicKey.bytes),
        sealed,
        signature,
      ),
      isTrue,
    );
  });

  test('an override with a seeded random source makes keys and nonces '
      'reproducible', () async {
    Future<List<List<int>>> run() async {
      overrideCryptoForTesting(
        CryptoRoot.standard(random: SeededRandomSource(42)),
      );
      final dh = await crypto.e2e.dh.generateKeyPair();
      final signing = await crypto.signatures.signer.generateKeyPair();
      return [
        dh.privateKey.bytes,
        dh.publicKey.bytes,
        signing.privateKey.bytes,
        signing.publicKey.bytes,
        crypto.random.bytes(12),
      ];
    }

    final first = await run();
    expect(await run(), first);
    expect(first[0], SeededRandomSource(42).bytes(32));
  });

  test('every port of the root draws from the one random source, in call '
      'order', () async {
    final random = RecordingRandomSource(SeededRandomSource(7));
    overrideCryptoForTesting(CryptoRoot.standard(random: random));
    expect(crypto.random, same(random));
    await crypto.link.dh.generateKeyPair();
    crypto.random.bytes(12);
    await crypto.signatures.signer.generateKeyPair();
    await crypto.onion.dh.generateKeyPair();
    crypto.random.bytes(8);
    await crypto.e2e.dh.generateKeyPair();
    expect(random.draws.map((d) => d.length), [32, 12, 32, 32, 8, 32]);
  });

  test('reset drops the override', () {
    final random = SeededRandomSource(1);
    overrideCryptoForTesting(CryptoRoot.standard(random: random));
    expect(crypto.random, same(random));
    resetCryptoForTesting();
    expect(crypto.random, isNot(same(random)));
  });

  test('CryptoRoot.of wires any provider and registry (fakes)', () async {
    final random = SeededRandomSource(1);
    final provider = FakeAlgorithmsProvider(
      StandardCryptoProvider(random: random),
    );
    final root = CryptoRoot.of(provider);
    expect(root.random, same(random));
    expect(root.link.id, crypto.link.id);
    expect(
      root.registry.shipped(Layer.link),
      crypto.registry.shipped(Layer.link),
    );
    final pair = await root.link.dh.generateKeyPair();
    expect(pair.privateKey.bytes, SeededRandomSource(1).bytes(32));
  });

  test(
    'CryptoRoot.fromRegistry takes random and digest from the provider '
    'the registry was built over, so root.random sees every key draw',
    () async {
      final random = RecordingRandomSource(SeededRandomSource(7));
      final provider = StandardCryptoProvider(random: random);
      final registry = SuiteRegistry.standard(provider);
      expect(registry.provider, same(provider));

      final root = CryptoRoot.fromRegistry(registry);
      expect(root.registry, same(registry));
      expect(root.random, same(random));
      expect(root.digest.hash(const [1, 2, 3]), crypto.digest.hash([1, 2, 3]));

      await root.link.dh.generateKeyPair();
      await root.signatures.signer.generateKeyPair();
      root.random.bytes(12);
      expect(random.draws.map((d) => d.length), [32, 32, 12]);

      // There is no way left to pair a registry with another provider's
      // random source: `of` builds the registry itself.
      final viaOf = CryptoRoot.of(provider);
      expect(viaOf.random, same(viaOf.registry.provider.random));
    },
  );

  test('CryptoRoot.fromRegistry: a registry or provider that lacks what the '
      'root wires is an ArgumentError', () {
    final provider = StandardCryptoProvider();
    final withoutLinkSuite = SuiteRegistry(
      provider: provider,
      algorithms: StandardSuites.algorithms,
      suites: [
        for (final row in StandardSuites.suites)
          if (row.id != StandardSuites.linkP23) row,
      ],
      signatureSchemes: StandardSuites.signatureSchemes,
    );
    // Without its hash row the registry builds, and only the root misses it.
    final withoutDigest = SuiteRegistry(
      provider: _NoDigestProvider(provider, StandardSuites.sha256),
      algorithms: [
        for (final row in StandardSuites.algorithms)
          if (row.id != StandardSuites.sha256) row,
      ],
      suites: StandardSuites.suites,
      signatureSchemes: StandardSuites.signatureSchemes,
    );
    for (final (registry, id) in [
      (withoutLinkSuite, StandardSuites.linkP23.toString()),
      (withoutDigest, StandardSuites.sha256.toString()),
    ]) {
      expect(
        () => CryptoRoot.fromRegistry(registry),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message,
            'message',
            contains(id),
          ),
        ),
      );
    }
  });

  test('a root that cannot be built is a StateError from crypto, also '
      'while a reply path of a peer is decoded', () {
    final block = ReverseGarlicBlock(
      version: ReverseGarlicBlock.currentVersion,
      expiryTs: 1,
      sessionTag: Uint8List(ReverseGarlicBlock.sessionTagLength),
      ohId: Uint8List(GarlicHop.nodeIdLength),
      hops: [
        GarlicHop(nodeId: Uint8List(20), encryptionPublicKey: Uint8List(32)),
      ],
    ).serialize();

    final provider = StandardCryptoProvider();
    final builds = <String, CryptoRoot Function()>{
      // From the constructor of the registry.
      StandardSuites.linkP23.toString(): () => CryptoRoot.fromRegistry(
        SuiteRegistry(
          provider: provider,
          algorithms: const [],
          suites: StandardSuites.suites,
          signatureSchemes: StandardSuites.signatureSchemes,
          signatureSets: StandardSuites.signatureSets,
        ),
      ),
      // From wiring the root.
      StandardSuites.sha256.toString(): () => CryptoRoot.fromRegistry(
        SuiteRegistry(
          provider: _NoDigestProvider(provider, StandardSuites.sha256),
          algorithms: [
            for (final row in StandardSuites.algorithms)
              if (row.id != StandardSuites.sha256) row,
          ],
          suites: StandardSuites.suites,
          signatureSchemes: StandardSuites.signatureSchemes,
          signatureSets: StandardSuites.signatureSets,
        ),
      ),
      // From the provider itself.
      'no random source': () => throw UnsupportedError('no random source'),
    };
    for (final MapEntry(key: cause, value: build) in builds.entries) {
      overrideCryptoBuildForTesting(build);
      final broken = throwsA(
        isA<StateError>().having((e) => e.message, 'message', contains(cause)),
      );
      expect(() => crypto, broken);
      expect(() => ReverseGarlicBlock.deserialize(block), broken);
    }

    resetCryptoForTesting();
    expect(ReverseGarlicBlock.deserialize(block).hops, hasLength(1));
  });

  // Review findings 2-2 / 6-4: the production path takes nothing from the
  // caller.
  test('the lazy production root draws from the secure system source', () {
    expect(crypto.random, isA<SecureRandomSource>());
    expect(crypto.registry.provider.random, same(crypto.random));
    resetCryptoForTesting();
    expect(crypto.random, isA<SecureRandomSource>());
    expect(crypto.random.bytes(32), isNot(crypto.random.bytes(32)));
  });

  // Review finding 2-8: key handles own their bytes. The adapters copy on
  // the way in, and `bytes` is unmodifiable on the way out.
  test('key handles from the ports do not alias the caller\'s or the random '
      'source\'s lists', () async {
    final random = RecordingRandomSource(_AliasingRandomSource());
    final root = CryptoRoot.standard(random: random);
    final dh = root.e2e.dh;
    final signer = root.signatures.signer;
    final verifier = root.signatures.verifier;

    final source = Uint8List.fromList(List<int>.generate(32, (i) => i + 1));
    final expected = Uint8List.fromList(source);
    final handles = <Uint8List Function()>[
      () => dh.publicKeyFromBytes(source).bytes,
      () => dh.privateKeyFromBytes(source).bytes,
      () => signer.privateKeyFromBytes(source).bytes,
      () => verifier.publicKeyFromBytes(source).bytes,
    ];
    for (final make in handles) {
      final bytes = make();
      source[0] ^= 0xff;
      expect(bytes, expected);
      source[0] ^= 0xff;
      expect(() => bytes[0] = 0, throwsUnsupportedError);
    }

    final derivedDh = await dh.deriveKeyPair(source, '');
    final derivedSig = await signer.deriveKeyPair(source, '');
    source[0] ^= 0xff;
    expect(derivedDh.privateKey.bytes, expected);
    expect(derivedSig.privateKey.bytes, expected);

    final generated = [
      await dh.generateKeyPair(),
      await signer.generateKeyPair(),
    ];
    final drawn = [for (final draw in random.draws) Uint8List.fromList(draw)];
    _AliasingRandomSource.last!.fillRange(0, 32, 0);
    expect(generated[0].privateKey.bytes, drawn[0]);
    expect(generated[1].privateKey.bytes, drawn[1]);
    for (final pair in generated) {
      expect(() => pair.privateKey.bytes[0] = 0, throwsUnsupportedError);
      expect(() => pair.publicKey.bytes[0] = 0, throwsUnsupportedError);
    }
  });
}

/// Hands out one list and keeps a reference to it, as a hostile or sloppy
/// source would.
final class _AliasingRandomSource implements RandomSource {
  static Uint8List? last;
  int _next = 1;

  @override
  Uint8List bytes(int count) => last = Uint8List.fromList(
    List<int>.generate(count, (i) => (_next++ * 31 + i) & 0xff),
  );
}

/// [_inner] without the digest registered under [_missing].
final class _NoDigestProvider implements CryptoProvider {
  _NoDigestProvider(this._inner, this._missing);

  final CryptoProvider _inner;
  final AlgId _missing;

  @override
  Digest digest(AlgId id) => id == _missing
      ? throw UnknownCryptoIdException('no hash $id')
      : _inner.digest(id);

  @override
  RandomSource get random => _inner.random;

  @override
  DiffieHellman diffieHellman(AlgId id) => _inner.diffieHellman(id);

  @override
  Signer signer(AlgId id) => _inner.signer(id);

  @override
  Verifier verifier(AlgId id) => _inner.verifier(id);

  @override
  Aead aead(AlgId id) => _inner.aead(id);

  @override
  Kdf kdf(AlgId id) => _inner.kdf(id);

  @override
  Kem kem(AlgId id) => _inner.kem(id);
}
