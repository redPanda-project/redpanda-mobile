/// The registry values of protocol 24 beyond the rows: limits, root profiles
/// and the nullable lookups for what a peer names.
library;

import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/provider/standard_crypto_provider.dart';
import 'package:redpanda_light_client/src/crypto/suite/suite.dart';
import 'package:test/test.dart';

import 'support/hex.dart';
import 'support/signature_fixtures.dart';

/// [_inner], recording each [verify] in [_calls].
final class _CountingVerifier implements Verifier {
  _CountingVerifier(this._inner, this._calls);

  final Verifier _inner;
  final List<AlgId> _calls;

  @override
  AlgId get id => _inner.id;

  @override
  int get publicKeyLength => _inner.publicKeyLength;

  @override
  int get signatureLength => _inner.signatureLength;

  @override
  PublicKey publicKeyFromBytes(List<int> bytes) =>
      _inner.publicKeyFromBytes(bytes);

  @override
  bool isValidPublicKey(List<int> bytes) => _inner.isValidPublicKey(bytes);

  @override
  Future<bool> verify(
    PublicKey publicKey,
    List<int> message,
    List<int> signature,
  ) {
    _calls.add(id);
    return _inner.verify(publicKey, message, signature);
  }
}

void main() {
  final provider = StandardCryptoProvider();
  final registry = SuiteRegistry.standard(provider);
  final message = latin1Bytes('message');
  final argumentError = throwsA(isA<ArgumentError>());

  SignatureScheme scheme(AlgId id) => registry.signatureScheme(id);

  Future<Map<AlgId, CryptoKeyPair>> keys(RootSignatureSet profile) async => {
    for (final id in profile.algIds)
      id: await scheme(id).signer.deriveKeyPair(
        id == StandardSuites.slhDsaSha2256s
            ? bcSignatures('SLH-DSA-SHA2-256s').single.seed
            : Uint8List(32),
        '',
      ),
  };

  group('root profile', () {
    // Two fast algorithms: one SLH-DSA signature takes seconds.
    final fast = RootSignatureSet(
      const RootProfileRow(
        id: 0x0007,
        name: 'root-fast',
        algorithms: [StandardSuites.ed25519, StandardSuites.mlDsa87],
      ),
      [scheme(StandardSuites.ed25519), scheme(StandardSuites.mlDsa87)],
    );

    late Map<AlgId, PrivateKey> private;
    late Map<AlgId, PublicKey> public;
    late SignatureBlock block;

    setUpAll(() async {
      final pairs = await keys(fast);
      private = {for (final e in pairs.entries) e.key: e.value.privateKey};
      public = fast.publicKeys([
        for (final id in fast.algIds) pairs[id]!.publicKey.bytes,
      ]);
      block = await fast.sign(private, RootPurpose.policy, message);
    });

    test(
      'signs "rp-policy-v1" followed by the message, nothing else',
      () async {
        final signed = latin1Bytes('rp-policy-v1message');
        for (var i = 0; i < fast.algIds.length; i++) {
          final id = fast.algIds[i];
          expect(
            await scheme(
              id,
            ).verifier.verify(public[id]!, signed, block.entries[i].signature),
            isTrue,
          );
        }
        expect(
          await fast.verify(public, RootPurpose.policy, message, block),
          isTrue,
        );
      },
    );

    test('the lowest id is verified first, a failure ends the check, a '
        'refused block reaches no verifier', () async {
      final calls = <AlgId>[];
      final counting = RootSignatureSet(
        const RootProfileRow(
          id: 0x0007,
          name: 'root-fast',
          algorithms: [StandardSuites.ed25519, StandardSuites.mlDsa87],
        ),
        [
          for (final id in fast.algIds)
            SignatureScheme(
              id: id,
              signer: scheme(id).signer,
              verifier: _CountingVerifier(scheme(id).verifier, calls),
            ),
        ],
      );
      Future<List<AlgId>> verified(
        SignatureBlock checked, [
        Map<AlgId, PublicKey>? keys,
      ]) async {
        calls.clear();
        await counting.verify(
          keys ?? public,
          RootPurpose.policy,
          message,
          checked,
        );
        return [...calls];
      }

      final firstDamaged = SignatureBlock([
        SignatureBlockEntry(
          block.entries[0].alg,
          flipBit(block.entries[0].signature, 0),
        ),
        block.entries[1],
      ]);
      expect(await verified(block), [
        StandardSuites.ed25519,
        StandardSuites.mlDsa87,
      ]);
      expect(await verified(firstDamaged), [StandardSuites.ed25519]);
      expect(await verified(SignatureBlock([block.entries[0]])), isEmpty);
      expect(
        await verified(block, {
          StandardSuites.ed25519: public[StandardSuites.ed25519]!,
        }),
        isEmpty,
      );
    });

    test('every member is required, the cheapest check runs the first '
        'only', () async {
      final damaged = SignatureBlock([
        block.entries[0],
        SignatureBlockEntry(
          block.entries[1].alg,
          flipBit(block.entries[1].signature, 0),
        ),
      ]);
      expect(fast.hasShape(damaged), isTrue);
      expect(
        await fast.verify(public, RootPurpose.policy, message, damaged),
        isFalse,
      );
      expect(
        await fast.verifyCheapest(public, RootPurpose.policy, message, damaged),
        isTrue,
      );
    });

    test('a block of another shape or a wrong key set is false', () async {
      final missing = SignatureBlock([block.entries[0]]);
      final longer = SignatureBlock([
        SignatureBlockEntry(block.entries[0].alg, [
          ...block.entries[0].signature,
          0,
        ]),
        block.entries[1],
      ]);
      for (final other in [missing, longer]) {
        expect(fast.hasShape(other), isFalse);
        expect(
          await fast.verifyCheapest(public, RootPurpose.policy, message, other),
          isFalse,
        );
      }
      expect(
        await fast.verify(
          {StandardSuites.ed25519: public[StandardSuites.ed25519]!},
          RootPurpose.policy,
          message,
          block,
        ),
        isFalse,
      );
    });

    test('keys of another number or length are refused', () {
      final ed = public[StandardSuites.ed25519]!.bytes;
      expect(() => fast.publicKeys([ed]), argumentError);
      expect(() => fast.publicKeys([ed, ed]), argumentError);
      final mlDsa = public[StandardSuites.mlDsa87]!.bytes;
      // the neutral point: the right length, but of small order
      final smallOrder = Uint8List(32)..[0] = 1;
      expect(() => fast.publicKeys([smallOrder, mlDsa]), argumentError);
      expect(
        fast.sign(
          {StandardSuites.ed25519: private[StandardSuites.ed25519]!},
          RootPurpose.policy,
          message,
        ),
        argumentError,
      );
    });

    test('the standard profiles sign with Ed25519 and SLH-DSA', () async {
      final profile = registry.rootProfile(0x8001)!;
      expect(profile.testnet, isTrue);
      expect(registry.rootProfile(0x0001)!.testnet, isFalse);
      final pairs = await keys(profile);
      final signed = await profile.sign(
        {for (final e in pairs.entries) e.key: e.value.privateKey},
        RootPurpose.policy,
        message,
      );
      expect(profile.hasShape(signed), isTrue);
      expect(
        await profile.verify(
          {for (final e in pairs.entries) e.key: e.value.publicKey},
          RootPurpose.policy,
          message,
          signed,
        ),
        isTrue,
      );
    });

    test('a registry refuses a doubled or unresolvable profile', () {
      SuiteRegistry build(List<RootProfileRow> profiles) => SuiteRegistry(
        provider: provider,
        algorithms: StandardSuites.algorithms,
        suites: const [],
        signatureSchemes: const [],
        rootProfiles: profiles,
      );
      const row = RootProfileRow(
        id: 1,
        name: 'a',
        algorithms: [StandardSuites.ed25519],
      );
      expect(
        () => build([
          row,
          const RootProfileRow(
            id: 1,
            name: 'b',
            algorithms: [StandardSuites.ed25519],
          ),
        ]),
        argumentError,
      );
      expect(
        () => build([
          const RootProfileRow(
            id: 1,
            name: 'a',
            algorithms: [StandardSuites.sha256],
          ),
        ]),
        argumentError,
      );
      expect(() => build([]).bundleLimits, throwsStateError);
      expect(() => build([]).policyLimits, throwsStateError);
    });
  });

  group('limits', () {
    test('are positive and can be met', () {
      BundleLimits limits({
        int renew = 1,
        int nonce = 8,
        int bits = 8,
        int suites = 1,
      }) => BundleLimits(
        fetchesPerConnectionAndDay: 256,
        maxSignedBundleBytes: 1,
        maxLifetimeSeconds: 2,
        notAfterToleranceSeconds: 1,
        renewAfterSeconds: renew,
        powNonceLength: nonce,
        powLeadingZeroBits: bits,
        maxKemKeys: 1,
        maxSigKeys: 1,
        maxAnchorSigs: 1,
        maxSuites: suites,
        bundleCacheEntries: 1,
        tombstoneEntries: 1,
        negativeCacheEntries: 1,
        negativeCacheSeconds: 1,
      );
      expect(limits().maxSuites, 1);
      expect(() => limits(suites: 0), argumentError);
      expect(() => limits(renew: 2), argumentError);
      expect(() => limits(nonce: 7), argumentError);
      expect(() => limits(bits: 257), argumentError);
      expect(
        () => PolicyLimits(
          maxSignedPolicyBytes: 1,
          maxRules: 0,
          maxSigSets: 1,
          maxSigSetAlgorithms: 1,
        ),
        argumentError,
      );
    });
  });

  group('lookups for what a peer names', () {
    test('answer null for what this build lacks', () {
      const unknown = AlgId(0x7F01);
      const suite = SuiteId(0x7F02);
      expect(registry.findVerifier(unknown), isNull);
      expect(registry.findOnionKeyAgreement(unknown), isNull);
      expect(registry.findOnionKeyAgreement(StandardSuites.ed25519), isNull);
      expect(registry.findVerifier(StandardSuites.x25519Raw), isNull);
      expect(registry.findLink(suite), isNull);
      expect(registry.findOnion(suite), isNull);
      expect(registry.findE2e(suite), isNull);
      expect(registry.findOnion(StandardSuites.linkH1), isNull);
    });

    test('find the ports and sets', () {
      expect(
        registry.findVerifier(StandardSuites.slhDsaSha2256s)!.id,
        StandardSuites.slhDsaSha2256s,
      );
      expect(
        registry.findOnionKeyAgreement(StandardSuites.x25519Raw)!.id,
        StandardSuites.x25519Raw,
      );
      expect(registry.findLink(StandardSuites.linkH1)!.usesKem, isTrue);
      expect(registry.findOnion(StandardSuites.onionC2)!.cellSize, 2048);
      expect(registry.findE2e(StandardSuites.e2eC1), isNotNull);
      const sh = [StandardSuites.ed25519, StandardSuites.mlDsa87];
      expect(registry.signatureSetOf(sh)!.name, 'S-H');
      expect(registry.anchorSetOf(sh), isNull);
      expect(
        registry.anchorSetOf([...sh, StandardSuites.slhDsaSha2256s])!.name,
        'anchor-node-v1',
      );
      expect(registry.signatureSetOf(sh.reversed.toList()), isNull);
      expect(registry.signatureSetOf(const []), isNull);
    });
  });
}
