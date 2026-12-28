/// The rules of `BundleVerifier` (MS-CA spec §3.2) on bundles with fake
/// signatures; the cross-language vectors are in `identity_vectors_test.dart`.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/identity/identity.dart';
import 'package:redpanda_light_client/src/crypto/proto/proto.dart';
import 'package:redpanda_light_client/src/crypto/provider/standard_crypto_provider.dart';
import 'package:redpanda_light_client/src/crypto/suite/suite.dart';
import 'package:test/test.dart';

import 'support/counting_provider.dart';
import 'support/fake_algorithms.dart';
import 'support/hex.dart';

const _now = 1800000000;
const _day = 24 * 60 * 60;

const _ed = 0x0201;
const _mlDsa = 0x0203;

/// Ids no build ships, for a set of eight operational keys.
const _extra = [0x7e01, 0x7e02, 0x7e03, 0x7e04, 0x7e05];

Matcher _rejects(BundleReason reason) =>
    throwsA(isA<BundleException>().having((e) => e.reason, 'reason', reason));

BundleLimits _limits({
  int cache = 256,
  int tombstones = 256,
  int failed = 16,
}) => BundleLimits(
  fetchesPerConnectionAndDay: 256,
  maxSignedBundleBytes: 57344,
  maxLifetimeSeconds: 30 * _day,
  notAfterToleranceSeconds: _day,
  renewAfterSeconds: 15 * _day,
  powNonceLength: 8,
  powLeadingZeroBits: 8,
  maxKemKeys: 8,
  maxSigKeys: 8,
  maxAnchorSigs: 8,
  maxSuites: 16,
  bundleCacheEntries: cache,
  tombstoneEntries: tombstones,
  negativeCacheEntries: failed,
  negativeCacheSeconds: 600,
);

/// A receiver over fake signatures with a clock and a policy of its own, and
/// the bundles it is fed.
final class _Fixture {
  _Fixture({int cache = 256, int tombstones = 256, int failed = 16}) {
    final fakes = <AlgId, FakeSigner>{};
    provider = CountingProvider(
      StandardCryptoProvider(),
      fake: (id) {
        final fake = fakes.putIfAbsent(id, () => FakeSigner(id));
        return (fake, fake);
      },
    );
    registry = SuiteRegistry(
      provider: provider,
      algorithms: [
        ...StandardSuites.algorithms,
        for (final id in _extra)
          AlgorithmRow(id: AlgId(id), name: '$id', role: AlgorithmRole.sig),
      ],
      suites: StandardSuites.suites,
      signatureSchemes: StandardSuites.signatureSchemes,
      signatureSets: {
        ...StandardSuites.signatureSets,
        'eight': [
          for (final id in [_ed, _mlDsa, 0x0210, ..._extra]) AlgId(id),
        ],
      },
      anchorSets: StandardSuites.anchorSets,
      fixedPurpose: StandardSuites.fixedPurpose,
      bundleLimits: _limits(
        cache: cache,
        tombstones: tombstones,
        failed: failed,
      ),
    );
    verifier = receiver();
  }

  late final CountingProvider provider;
  late final SuiteRegistry registry;
  late final BundleVerifier verifier;

  int now = _now;
  bool Function(List<AlgId>) accepts = (_) => true;

  /// What `onChanged` reported so far, applied in order.
  final Map<Fingerprint, BundleCacheEntry> store = {};

  /// While set, `onChanged` throws instead.
  bool storeFails = false;

  BundleVerifier receiver() => BundleVerifier(
    registry: registry,
    unixSeconds: () => now,
    acceptsSigSet: (ids) => accepts(ids),
    onChanged: (changes) {
      if (storeFails) throw StateError('store');
      for (final MapEntry(:key, :value) in changes.entries) {
        if (value == null) {
          store.remove(key);
        } else {
          store[key] = value;
        }
      }
    },
  );

  Uint8List _key(int identity, int alg) => Uint8List(32)
    ..[0] = identity
    ..[1] = identity >> 8
    ..[2] = alg & 0xff;

  Uint8List _tlv(int identity) => Uint8List.fromList([
    for (final id in registry.anchorSet('anchor-node-v1').algIds) ...[
      ...id.toBytes(),
      0,
      32,
      ..._key(identity, algIdValue(id)),
    ],
  ]);

  Fingerprint fingerprint(int identity) =>
      IdentityAnchor.decode(registry, _tlv(identity)).fingerprint;

  /// A signed bundle of [identity]; [signer] other than it makes the anchor
  /// signatures wrong.
  Future<Uint8List> bundle({
    int identity = 1,
    int seq = 1,
    int notAfter = _now + 10 * _day,
    List<int> sigKeys = const [_ed, _mlDsa],
    int? signer,
    bool work = true,
  }) async {
    final print = fingerprint(identity);
    var nonce = Uint8List(8);
    for (
      var i = 0;
      ProofOfWork.satisfies(registry, print, nonce) != work;
      i++
    ) {
      nonce = Uint8List(8)..buffer.asByteData().setUint64(0, i);
    }
    final bytes = WireKeyBundle(
      identityTlv: _tlv(identity),
      powNonce: nonce,
      seq: seq,
      notAfter: notAfter,
      sigKeys: [for (final id in sigKeys) WireTypedKey(id, _key(identity, id))],
      kemKeys: const [],
      suites: const [0x0201],
    ).encode();
    final set = registry.anchorSet('anchor-node-v1');
    final block = await set.sign(
      {
        for (final id in set.algIds)
          id: PrivateKey(id, _key(signer ?? identity, algIdValue(id))),
      },
      latin1Bytes(SignedBundle.signatureContext),
      bytes,
    );
    return WireSignedKeyBundle(
      bundle: bytes,
      anchorSigs: wireSignatures(block),
    ).encode();
  }

  /// [signed] with an unknown field 15 behind it, which nothing signs.
  Uint8List padded(Uint8List signed, int size) {
    // tag, and a length that is written with three bytes
    final rest = size - signed.length - 4;
    return Uint8List.fromList([
      ...signed,
      0x7a,
      rest & 0x7f | 0x80,
      (rest >> 7) & 0x7f | 0x80,
      rest >> 14,
      ...Uint8List(rest),
    ]);
  }

  /// [signed] with one anchor signature too few.
  Uint8List shortened(Uint8List signed) {
    final parts = WireSignedKeyBundle.parse(signed);
    return WireSignedKeyBundle(
      bundle: parts.bundle,
      anchorSigs: parts.anchorSigs.sublist(1),
    ).encode();
  }

  int get signatures => provider.verified.length;
}

String _describe(BundleCacheEntry e) =>
    '${e.fingerprint} ${e.seq} ${e.bundleHash} ${e.keepUntil} '
    '${e.signedBundle}';

/// Lets everything run that does not wait for a gate.
Future<void> _settle() => Future<void>.delayed(Duration.zero);

void main() {
  group('seq', () {
    test('only a higher one replaces the known bundle', () async {
      final f = _Fixture();
      final five = await f.bundle(seq: 5);
      await f.verifier.verify(five);
      final spent = f.signatures;
      for (final seq in [4, 5]) {
        // another not_after, so another signed field
        final other = await f.bundle(seq: seq, notAfter: _now + _day);
        await expectLater(
          f.verifier.verify(other),
          _rejects(BundleReason.seqNotHigher),
        );
      }
      expect(f.signatures, spent);
      final six = await f.verifier.verify(await f.bundle(seq: 6));
      expect(await f.verifier.find(f.fingerprint(1)), same(six));
    });

    test('the same signed field in another envelope is not verified '
        'again', () async {
      final f = _Fixture();
      final signed = await f.bundle();
      final first = await f.verifier.verify(signed);
      final spent = f.signatures;
      final other = await f.bundle(signer: 2);
      for (final envelope in [f.padded(signed, 30000), other]) {
        expect(await f.verifier.verify(envelope), same(first));
      }
      expect(f.signatures, spent);
      expect(first.signedBundle, signed);
    });

    test(
      'the known one survives its bytes until the longest not_after',
      () async {
        final f = _Fixture(cache: 1);
        final long = await f.bundle(seq: 1, notAfter: _now + 20 * _day);
        await f.verifier.verify(long);
        await f.verifier.verify(
          await f.bundle(seq: 2, notAfter: _now + 5 * _day),
        );
        await f.verifier.verify(await f.bundle(identity: 2));
        f.now = _now + 10 * _day;
        await expectLater(
          f.verifier.verify(long),
          _rejects(BundleReason.seqNotHigher),
        );
        f.now = _now + 20 * _day;
        expect(await f.verifier.find(f.fingerprint(1)), isNull);
        expect(f.verifier.sizes.known, 1);
      },
    );
  });

  group('negative cache', () {
    test('remembers failed signatures for their time', () async {
      final f = _Fixture();
      final bad = await f.bundle(signer: 2);
      await expectLater(
        f.verifier.verify(bad),
        _rejects(BundleReason.anchorSignature),
      );
      final spent = f.signatures;
      f.now = _now + 599;
      await expectLater(
        f.verifier.verify(bad),
        _rejects(BundleReason.knownBad),
      );
      expect(f.signatures, spent);
      f.now = _now + 600;
      await expectLater(
        f.verifier.verify(bad),
        _rejects(BundleReason.anchorSignature),
      );
      expect(f.signatures, 2 * spent);
    });

    test('forgets the oldest beyond its size', () async {
      final f = _Fixture(failed: 2);
      final bad = [
        for (var i = 1; i <= 3; i++) await f.bundle(identity: i, signer: 9),
      ];
      for (final bytes in bad) {
        await expectLater(
          f.verifier.verify(bytes),
          _rejects(BundleReason.anchorSignature),
        );
      }
      expect(f.verifier.sizes.negative, 2);
      await expectLater(
        f.verifier.verify(bad[0]),
        _rejects(BundleReason.anchorSignature),
      );
      await expectLater(
        f.verifier.verify(bad[2]),
        _rejects(BundleReason.knownBad),
      );
    });

    test('a hash that failed again counts as the newest', () async {
      final f = _Fixture(failed: 2);
      final bad = [
        for (var i = 1; i <= 3; i++) await f.bundle(identity: i, signer: 9),
      ];
      Future<void> rejects(int i, BundleReason reason) =>
          expectLater(f.verifier.verify(bad[i]), _rejects(reason));
      await rejects(0, BundleReason.anchorSignature);
      await rejects(1, BundleReason.anchorSignature);
      f.now = _now + 600;
      await rejects(0, BundleReason.anchorSignature);
      await rejects(2, BundleReason.anchorSignature);
      await rejects(0, BundleReason.knownBad);
    });

    test('keeps no cheap rejection', () async {
      final f = _Fixture();
      final expired = await f.bundle(notAfter: _now);
      for (var i = 0; i < 2; i++) {
        await expectLater(
          f.verifier.verify(expired),
          _rejects(BundleReason.expired),
        );
      }
      expect(f.verifier.sizes.negative, 0);
    });
  });

  group('rule (c)', () {
    test('a refusal is not remembered and the answer may change', () async {
      final f = _Fixture()..accepts = (_) => false;
      final signed = await f.bundle();
      await expectLater(
        f.verifier.verify(signed),
        _rejects(BundleReason.sigSet),
      );
      expect(f.signatures, 0);
      f.accepts = (_) => true;
      final verified = await f.verifier.verify(signed);
      f.accepts = (_) => false;
      expect(f.verifier.isAcceptable(verified), isFalse);
      expect(await f.verifier.find(f.fingerprint(1)), isNull);
      expect(
        (await f.verifier.resolve(f.fingerprint(1), 1)).state,
        RefState.refused,
      );
      await expectLater(
        f.verifier.verify(signed),
        _rejects(BundleReason.sigSet),
      );
    });

    test('is asked again after the signatures', () async {
      final f = _Fixture();
      final signed = await f.bundle();
      f.provider.gate = Completer<void>();
      final running = expectLater(
        f.verifier.verify(signed),
        _rejects(BundleReason.sigSet),
      );
      await _settle();
      f.accepts = (_) => false;
      f.provider.gate!.complete();
      await running;
      expect(f.verifier.sizes.known, 0);
    });
  });

  group('the bounded stores', () {
    test(
      'a kept value has a buffer of its own, not a view into the input',
      () async {
        final f = _Fixture();
        final content = (await f.verifier.verify(await f.bundle())).content;
        for (final bytes in [
          content.bytes,
          content.powNonce,
          content.anchor.tlv,
          for (final key in [...content.sigKeys, ...content.anchor.keys])
            key.bytes,
        ]) {
          expect(bytes.buffer.lengthInBytes, bytes.length);
        }
      },
    );

    test('an evicted bundle leaves a tombstone and is taken again', () async {
      final f = _Fixture(cache: 2);
      final one = await f.bundle();
      await f.verifier.verify(one);
      await f.verifier.verify(await f.bundle(identity: 2));
      // 1 is used, so 2 is now the least recently used
      await f.verifier.find(f.fingerprint(1));
      await f.verifier.verify(await f.bundle(identity: 3));
      expect(f.verifier.sizes, (
        known: 3,
        cached: 2,
        tombstones: 1,
        negative: 0,
      ));
      expect(f.store[f.fingerprint(2)]!.signedBundle, isNull);
      expect(f.store[f.fingerprint(1)]!.signedBundle, isNotNull);
      expect(
        (await f.verifier.resolve(f.fingerprint(2), 1)).state,
        RefState.needsBundle,
      );
      await f.verifier.verify(await f.bundle(identity: 2));
      expect(
        (await f.verifier.resolve(f.fingerprint(2), 1)).state,
        RefState.found,
      );
      expect(f.verifier.sizes.cached, 2);
    });

    test('tombstones beyond their number leave, earliest end first', () async {
      final f = _Fixture(cache: 1, tombstones: 1);
      for (final (identity, days) in [(1, 9), (2, 3), (3, 6)]) {
        await f.verifier.verify(
          await f.bundle(identity: identity, notAfter: _now + days * _day),
        );
      }
      expect(f.verifier.sizes, (
        known: 2,
        cached: 1,
        tombstones: 1,
        negative: 0,
      ));
      expect(f.store.keys, {f.fingerprint(1), f.fingerprint(3)});
    });

    test('an expired entry is dropped and reported', () async {
      final f = _Fixture();
      await f.verifier.verify(await f.bundle(notAfter: _now + 10));
      f.now = _now + 10;
      expect(
        (await f.verifier.resolve(f.fingerprint(1), 1)).state,
        RefState.needsBundle,
      );
      expect(f.store, isEmpty);
      expect(f.verifier.sizes.known, 0);
    });
  });

  group('two verifications', () {
    test('of the same bytes share one signature verification', () async {
      final f = _Fixture();
      final signed = await f.bundle();
      f.provider.gate = Completer<void>();
      final first = f.verifier.verify(signed);
      final second = f.verifier.verify(signed);
      await _settle();
      expect(f.signatures, 1);
      f.provider.gate!.complete();
      expect(await second, same(await first));
      expect(f.signatures, 3);
    });

    test('of the same bad bytes both fail after one', () async {
      final f = _Fixture();
      final bad = await f.bundle(signer: 2);
      f.provider.gate = Completer<void>();
      final both = Future.wait([
        for (var i = 0; i < 2; i++)
          expectLater(
            f.verifier.verify(bad),
            _rejects(BundleReason.anchorSignature),
          ),
      ]);
      await _settle();
      f.provider.gate!.complete();
      await both;
      expect(f.signatures, 1);
    });

    test('an older one that finishes after a newer one is refused', () async {
      final f = _Fixture();
      final older = await f.bundle(seq: 1);
      final newer = await f.bundle(seq: 2);
      final gate = f.provider.gate = Completer<void>();
      final late = expectLater(
        f.verifier.verify(older),
        _rejects(BundleReason.seqNotHigher),
      );
      await _settle();
      f.provider.gate = null;
      final accepted = await f.verifier.verify(newer);
      gate.complete();
      await late;
      expect(await f.verifier.find(f.fingerprint(1)), same(accepted));
    });

    test('a bundle that expires meanwhile is refused', () async {
      final f = _Fixture();
      final signed = await f.bundle(notAfter: _now + 5);
      f.provider.gate = Completer<void>();
      final running = expectLater(
        f.verifier.verify(signed),
        _rejects(BundleReason.expired),
      );
      await _settle();
      f.now = _now + 5;
      f.provider.gate!.complete();
      await running;
      expect(f.verifier.sizes.known, 0);
    });

    test('the announced ref counts for each caller', () async {
      final f = _Fixture();
      final signed = await f.bundle();
      final signature = SignatureBlock([
        SignatureBlockEntry(const AlgId(_ed), const []),
        SignatureBlockEntry(const AlgId(_mlDsa), const []),
      ]);
      f.provider.gate = Completer<void>();
      final first = f.verifier.verify(signed);
      await expectLater(
        f.verifier.verifyAnnounced(
          signed,
          fingerprint: f.fingerprint(1),
          seq: 2,
          signature: signature,
        ),
        _rejects(BundleReason.unexpectedRef),
      );
      final second = f.verifier.verifyAnnounced(
        signed,
        fingerprint: f.fingerprint(1),
        seq: 1,
        signature: signature,
      );
      f.provider.gate!.complete();
      expect(await second, same(await first));
    });
  });

  group('a ref', () {
    test('that does not fit is refused before any signature', () async {
      final f = _Fixture();
      final signed = await f.bundle(seq: 3);
      final both = SignatureBlock([
        SignatureBlockEntry(const AlgId(_ed), const []),
        SignatureBlockEntry(const AlgId(_mlDsa), const []),
      ]);
      final one = SignatureBlock([both.entries.first]);
      for (final (identity, seq, block, reason) in [
        (2, 3, both, BundleReason.unexpectedRef),
        (1, 4, both, BundleReason.unexpectedRef),
        (1, 3, one, BundleReason.signatureAlgorithms),
      ]) {
        await expectLater(
          f.verifier.verifyAnnounced(
            signed,
            fingerprint: f.fingerprint(identity),
            seq: seq,
            signature: block,
          ),
          _rejects(reason),
        );
      }
      expect(f.signatures, 0);
      expect(f.verifier.sizes.known, 0);
    });

    test('resolves against the highest seq', () async {
      final f = _Fixture();
      final verified = await f.verifier.verify(await f.bundle(seq: 3));
      final print = f.fingerprint(1);
      expect((await f.verifier.resolve(print, 2)).state, RefState.outdated);
      expect((await f.verifier.resolve(print, 4)).state, RefState.needsBundle);
      expect(await f.verifier.resolve(print, 3), (
        state: RefState.found,
        bundle: verified,
      ));
    });

    test('has its signature checked against the operational keys', () async {
      final f = _Fixture();
      final verified = await f.verifier.verify(await f.bundle());
      final set = f.registry.signatureSet('S-H');
      final block = await set.sign(
        {
          for (final id in set.algIds)
            id: PrivateKey(id, f._key(1, algIdValue(id))),
        },
        const [1],
        const [2],
      );
      Future<bool> check(List<int> message, SignatureBlock block) =>
          f.verifier.verifySignature(verified, const [1], message, block);
      expect(await check(const [2], block), isTrue);
      final alone = await f.verifier.verify(
        await f.bundle(identity: 2, sigKeys: const [_mlDsa]),
      );
      expect(
        await f.verifier.verifySignature(
          alone,
          const [1],
          const [2],
          SignatureBlock([block.entries.last]),
        ),
        isFalse,
        reason: 'no registered set',
      );
      expect(await check(const [3], block), isFalse);
      expect(
        await check(const [2], SignatureBlock([block.entries.first])),
        isFalse,
      );
    });
  });

  group('restore', () {
    /// A receiver with the store of [f], as after a restart.
    BundleVerifier restarted(_Fixture f) {
      final entries = f.verifier.snapshot();
      f.store
        ..clear()
        ..addAll({for (final e in entries) Fingerprint(e.fingerprint): e});
      f.provider.verified.clear();
      return f.receiver()..restore(entries);
    }

    BundleCacheEntry changed(
      BundleCacheEntry e, {
      int? seq,
      List<int>? bundleHash,
      int? keepUntil,
      List<int>? signedBundle,
    }) => BundleCacheEntry(
      fingerprint: e.fingerprint,
      seq: seq ?? e.seq,
      bundleHash: bundleHash ?? e.bundleHash,
      keepUntil: keepUntil ?? e.keepUntil,
      signedBundle: signedBundle ?? e.signedBundle,
    );

    test('verifies the signatures at the first use, once', () async {
      final f = _Fixture();
      final signed = await f.bundle();
      await f.verifier.verify(signed);
      final again = restarted(f);
      expect(f.signatures, 0);
      expect(again.snapshot().single.signedBundle, signed);

      f.provider.gate = Completer<void>();
      final found = again.find(f.fingerprint(1));
      final resolved = again.resolve(f.fingerprint(1), 1);
      final verified = again.verify(signed);
      await _settle();
      expect(f.signatures, 1);
      f.provider.gate!.complete();
      expect(await found, isNotNull);
      expect((await resolved).bundle, same(await found));
      expect(await verified, same(await found));
      expect(f.signatures, 3);
      await again.find(f.fingerprint(1));
      expect(f.signatures, 3);
    });

    test('does not verify for a bundle that is not acceptable', () async {
      final f = _Fixture();
      await f.verifier.verify(await f.bundle());
      final again = restarted(f);
      f.accepts = (_) => false;
      expect(await again.find(f.fingerprint(1)), isNull);
      expect(f.signatures, 0);
    });

    test('keeps the tombstone of bytes whose signatures fail', () async {
      final f = _Fixture();
      final signed = await f.bundle();
      await f.verifier.verify(signed);
      final stored = f.verifier.snapshot().single;
      final damaged = changed(
        stored,
        signedBundle: flipBit(signed, signed.length - 1),
      );
      final again = f.receiver()..restore([damaged]);
      expect(await again.find(f.fingerprint(1)), isNull);
      expect(again.sizes, (known: 1, cached: 0, tombstones: 1, negative: 1));
      expect(f.store[f.fingerprint(1)]!.signedBundle, isNull);
      // the good copy is taken again
      expect((await again.verify(signed)).signedBundle, signed);
    });

    test(
      'verify of damaged stored bytes fails after one verification',
      () async {
        final f = _Fixture();
        final signed = await f.bundle();
        await f.verifier.verify(signed);
        final bad = flipBit(signed, signed.length - 1);
        final stored = changed(f.verifier.snapshot().single, signedBundle: bad);
        final again = f.receiver()..restore([stored]);
        f.provider.verified.clear();
        await expectLater(
          again.verify(bad),
          _rejects(BundleReason.anchorSignature),
        );
        expect(f.signatures, 3);
      },
    );

    test('a good envelope replaces damaged stored bytes', () async {
      final f = _Fixture();
      final signed = await f.bundle();
      await f.verifier.verify(signed);
      final stored = changed(
        f.verifier.snapshot().single,
        signedBundle: flipBit(signed, signed.length - 1),
      );
      final again = f.receiver()..restore([stored]);
      expect((await again.verify(signed)).signedBundle, signed);
      expect(f.store[f.fingerprint(1)]!.signedBundle, signed);
    });

    test('strips bytes that do not fit their entry and drops bad '
        'entries', () async {
      final f = _Fixture();
      final signed = await f.bundle(seq: 3);
      await f.verifier.verify(signed);
      final good = f.verifier.snapshot().single;
      for (final entry in [
        changed(good, seq: 4),
        changed(good, bundleHash: Uint8List(32)),
        changed(good, keepUntil: good.keepUntil - 1),
        changed(good, signedBundle: const [0xff]),
        changed(good, signedBundle: f.shortened(signed)),
      ]) {
        f.store[f.fingerprint(1)] = entry;
        final again = f.receiver()..restore([entry]);
        expect(again.sizes, (known: 1, cached: 0, tombstones: 1, negative: 0));
        expect(f.store[f.fingerprint(1)]!.signedBundle, isNull);
      }
      for (final entry in [
        changed(good, seq: 0),
        changed(good, keepUntil: _now),
        changed(good, bundleHash: const [1]),
      ]) {
        f.store[f.fingerprint(1)] = entry;
        final again = f.receiver()..restore([entry]);
        expect(again.sizes.known, 0);
        expect(f.store, isEmpty);
      }
      final other = BundleCacheEntry(
        fingerprint: const [1],
        seq: 1,
        bundleHash: Uint8List(32),
        keepUntil: _now + _day,
      );
      expect((f.receiver()..restore([other])).sizes.known, 0);
    });

    test('a contradicting entry never lowers the known seq', () async {
      final f = _Fixture();
      final signed = await f.bundle(seq: 3);
      await f.verifier.verify(signed);
      // the hash of seq 3 under seq 9
      final entry = changed(f.verifier.snapshot().single, seq: 9);
      final again = f.receiver()..restore([entry]);
      await expectLater(
        again.verify(signed),
        _rejects(BundleReason.seqNotHigher),
      );
      expect(
        (await again.resolve(f.fingerprint(1), 3)).state,
        RefState.outdated,
      );
    });

    test('keeps the higher seq of an identity that is already known', () async {
      final f = _Fixture();
      await f.verifier.verify(await f.bundle(seq: 1));
      final old = f.verifier.snapshot();
      final newer = await f.verifier.verify(await f.bundle(seq: 2));
      f.verifier.restore(old);
      expect(await f.verifier.find(f.fingerprint(1)), same(newer));
      expect(f.store[f.fingerprint(1)]!.seq, 2);
    });

    test('reports again what was reported before it', () async {
      final f = _Fixture();
      final older = await f.bundle(seq: 1);
      await f.verifier.verify(await f.bundle(seq: 2));
      final loaded = f.verifier.snapshot();
      // the old bundle arrives before the restore and overwrites the store
      final again = f.receiver();
      await again.verify(older);
      expect(f.store[f.fingerprint(1)]!.seq, 1);
      again.restore(loaded);
      expect(f.store[f.fingerprint(1)]!.seq, 2);
    });

    test('lengthens a retention and reports it, never shortens it', () async {
      final f = _Fixture();
      await f.verifier.verify(await f.bundle());
      final long = changed(
        f.verifier.snapshot().single,
        keepUntil: _now + 20 * _day,
      );
      final again = f.receiver();
      await again.verify(await f.bundle());
      again.restore([long]);
      expect(f.store[f.fingerprint(1)]!.keepUntil, _now + 20 * _day);
      again.restore([changed(long, keepUntil: _now + 15 * _day)]);
      expect(again.snapshot().single.keepUntil, _now + 20 * _day);
    });

    test('fills a tombstone with the bytes of its bundle', () async {
      final f = _Fixture();
      final signed = await f.bundle();
      await f.verifier.verify(signed);
      final full = f.verifier.snapshot().single;
      final tombstone = BundleCacheEntry(
        fingerprint: full.fingerprint,
        seq: full.seq,
        bundleHash: full.bundleHash,
        keepUntil: full.keepUntil,
      );
      final again = f.receiver()
        ..restore([tombstone])
        ..restore([full]);
      expect(again.sizes, (known: 1, cached: 1, tombstones: 0, negative: 0));
      expect(again.snapshot().single.signedBundle, signed);
    });

    test('checks expiry, fingerprint and proof of work of stored bytes '
        'before the signatures', () async {
      final f = _Fixture();
      final signed = await f.bundle();
      await f.verifier.verify(signed);
      final good = f.verifier.snapshot().single;
      final unworked = await f.bundle(work: false);
      f.provider.verified.clear();

      BundleCacheEntry entry(Uint8List wire, {List<int>? fingerprint}) {
        final bytes = WireSignedKeyBundle.parse(wire).bundle;
        return BundleCacheEntry(
          fingerprint: fingerprint ?? good.fingerprint,
          seq: 1,
          bundleHash: f.registry
              .fixedPurposeDigest(FixedPurpose.negativeCache)
              .hash(bytes),
          keepUntil: good.keepUntil,
          signedBundle: wire,
        );
      }

      for (final (stored, now) in [
        (entry(signed), _now + 10 * _day),
        (entry(signed, fingerprint: f.fingerprint(2).bytes), _now),
        (entry(unworked), _now),
      ]) {
        f.now = now;
        // the retention goes on, so that only the bytes are at fault
        final again = f.receiver()
          ..restore([changed(stored, keepUntil: _now + 20 * _day)]);
        expect(again.sizes, (known: 1, cached: 0, tombstones: 1, negative: 0));
      }

      // the tombstone knows these bytes, which does not spare them the work
      f.now = _now;
      final again = f.receiver()..restore([entry(unworked)]);
      await expectLater(
        again.verify(unworked),
        _rejects(BundleReason.proofOfWork),
      );
      expect(f.signatures, 0);
    });

    test('does not evict what arrived while damaged bytes were '
        'verified', () async {
      final f = _Fixture();
      final signed = await f.bundle();
      await f.verifier.verify(signed);
      final damaged = changed(
        f.verifier.snapshot().single,
        signedBundle: flipBit(signed, signed.length - 1),
      );
      final again = f.receiver()..restore([damaged]);
      final gate = f.provider.gate = Completer<void>();
      final found = again.find(f.fingerprint(1));
      await _settle();
      f.provider.gate = null;
      final newer = await again.verify(await f.bundle(seq: 2));
      gate.complete();
      expect(await found, same(newer));
      expect(again.sizes, (known: 1, cached: 1, tombstones: 0, negative: 1));
    });

    test('remembers stored bytes whose signatures fail', () async {
      final f = _Fixture();
      final signed = await f.bundle();
      await f.verifier.verify(signed);
      final bad = flipBit(signed, signed.length - 1);
      final again = f.receiver()
        ..restore([changed(f.verifier.snapshot().single, signedBundle: bad)]);
      expect(await again.find(f.fingerprint(1)), isNull);
      f.provider.verified.clear();
      await expectLater(again.verify(bad), _rejects(BundleReason.knownBad));
      expect(f.signatures, 0);
    });

    test('takes the most recently used up to the size of the cache', () async {
      final f = _Fixture();
      for (var i = 1; i <= 3; i++) {
        await f.verifier.verify(await f.bundle(identity: i));
      }
      final small = _Fixture(cache: 2);
      final again = small.verifier..restore(f.verifier.snapshot());
      expect(again.sizes, (known: 3, cached: 2, tombstones: 1, negative: 0));
      expect(small.store.keys, [small.fingerprint(1)]);
    });
  });

  test('the cheap checks run in their order', () async {
    final f = _Fixture();
    await f.verifier.verify(await f.bundle(seq: 5));
    f.provider.verified.clear();
    final oldAndExpired = await f.bundle(seq: 4, notAfter: _now);
    final expired = await f.bundle(seq: 6, notAfter: _now);
    final expiredWithoutWork = await f.bundle(
      seq: 6,
      notAfter: _now,
      work: false,
    );
    final withoutWork = f.shortened(await f.bundle(seq: 6, work: false));
    final shortAndWrong = f.shortened(await f.bundle(seq: 6, signer: 2));

    Future<void> rejects(Uint8List signed, BundleReason reason) =>
        expectLater(f.verifier.verify(signed), _rejects(reason));

    f.accepts = (_) => false;
    await rejects(oldAndExpired, BundleReason.seqNotHigher);
    await rejects(expired, BundleReason.sigSet);
    f.accepts = (_) => true;
    await rejects(oldAndExpired, BundleReason.seqNotHigher);
    await rejects(expiredWithoutWork, BundleReason.expired);
    await rejects(withoutWork, BundleReason.proofOfWork);
    await rejects(shortAndWrong, BundleReason.anchorSignatureShape);
    expect(f.signatures, 0);
  });

  test('a failing onChanged changes no result and loses nothing', () async {
    final f = _Fixture()..storeFails = true;
    final verified = await f.verifier.verify(await f.bundle());
    await expectLater(
      f.verifier.verify(await f.bundle(identity: 2, signer: 9)),
      _rejects(BundleReason.anchorSignature),
    );
    expect(f.store, isEmpty);
    f.storeFails = false;
    expect(await f.verifier.find(f.fingerprint(1)), same(verified));
    expect(f.store.keys, [f.fingerprint(1)]);
  });

  // Small stores, a jumping clock, a changing policy and restarts: after every
  // step the stores fit each other and the reports add up to the snapshot.
  test('random deliveries keep the books straight', () async {
    final random = Random(1);
    final f = _Fixture(cache: 2, tombstones: 3, failed: 3);
    var verifier = f.verifier;
    final wires = <(int, int, int, bool), Uint8List>{};
    var accepted = 0;

    Future<void> deliver() async {
      final identity = 1 + random.nextInt(6);
      final seq = 1 + random.nextInt(4) + (f.now - _now) ~/ (2 * _day);
      // few distinct values, so that tombstones share them
      final days = (f.now - _now) ~/ _day + 1 + 3 * random.nextInt(4);
      final good = random.nextInt(8) != 0;
      final wire = wires[(identity, seq, days, good)] ??= await f.bundle(
        identity: identity,
        seq: seq,
        notAfter: _now + days * _day,
        signer: good ? null : 9,
      );
      try {
        await verifier.verify(wire);
        accepted++;
      } on BundleException {
        // rejections are part of the run
      }
    }

    for (var step = 0; step < 1000; step++) {
      final chance = random.nextInt(100);
      if (chance < 4) f.now += (1 + random.nextInt(3)) * _day;
      if (chance >= 4 && chance < 20) f.now += 3600;
      if (chance >= 20 && chance < 22) f.now -= 3600;
      final refuse = random.nextInt(20) == 0;
      f.accepts = (_) => !refuse;
      f.storeFails = random.nextInt(10) == 0;

      switch (random.nextInt(20)) {
        case 0: // a restart, possibly with deliveries before the restore
          f.storeFails = false;
          await verifier.find(f.fingerprint(1));
          final loaded = f.store.values.toList()
            ..sort((a, b) => a.keepUntil.compareTo(b.keepUntil));
          verifier = f.receiver();
          for (var i = random.nextInt(3); i > 0; i--) {
            await deliver();
          }
          verifier.restore(loaded);
        case 1: // what is known already, restored again
          verifier.restore(verifier.snapshot());
        case 2 || 3 || 4:
          await verifier.find(f.fingerprint(1 + random.nextInt(6)));
        default:
          await deliver();
      }

      final sizes = verifier.sizes;
      expect(sizes.known, sizes.cached + sizes.tombstones, reason: '$step');
      expect(sizes.cached, lessThanOrEqualTo(2), reason: '$step');
      expect(sizes.tombstones, lessThanOrEqualTo(3), reason: '$step');
      expect(sizes.negative, lessThanOrEqualTo(3), reason: '$step');
      if (!f.storeFails) {
        // a call that reports what a failing onChanged left over
        await verifier.find(f.fingerprint(1));
        final snapshot = verifier.snapshot();
        expect(
          {for (final e in f.store.values) _describe(e)},
          {for (final e in snapshot) _describe(e)},
          reason: 'step $step',
        );
      }
    }
    expect(accepted, greaterThan(100));
  });

  group('limits', () {
    test('a signed bundle of exactly the largest size', () async {
      final f = _Fixture();
      final signed = await f.bundle();
      expect(
        (await f.verifier.verify(f.padded(signed, 57344))).signedBundle,
        signed,
      );
      await expectLater(
        f.verifier.verify(f.padded(signed, 57345)),
        _rejects(BundleReason.tooLarge),
      );
    });

    test('one to eight operational keys', () async {
      final f = _Fixture();
      final eight = [_ed, _mlDsa, 0x0210, ..._extra];
      for (final (identity, keys) in [
        (1, [_ed]),
        (2, eight),
      ]) {
        final verified = await f.verifier.verify(
          await f.bundle(identity: identity, sigKeys: keys),
        );
        expect(verified.content.sigKeys, hasLength(keys.length));
      }
      for (final keys in [
        <int>[],
        [...eight, 0x7e06],
      ]) {
        await expectLater(
          f.verifier.verify(await f.bundle(identity: 3, sigKeys: keys)),
          _rejects(BundleReason.sigKeyCount),
        );
      }
    });
  });

  // Times on this machine, with the real algorithms:
  // RP_MEASURE=1 flutter test test/crypto_core/bundle_verifier_test.dart
  test(
    'measurement',
    () async {
      final file =
          jsonDecode(
                File(
                  'test/crypto_core/vectors/redpandaj/key-bundle.json',
                ).readAsStringSync(),
              )
              as Map<String, dynamic>;
      final vector = (file['bundles'] as List).first as Map<String, dynamic>;
      final signed = unhex(vector['signedBundle'] as String);
      final registry = SuiteRegistry.standard(StandardCryptoProvider());
      BundleVerifier receiver() => BundleVerifier(
        registry: registry,
        unixSeconds: () => _now,
        acceptsSigSet: (_) => true,
      );
      Future<void> time(String name, Future<void> Function() run) async {
        final times = <int>[];
        for (var i = 0; i < 25; i++) {
          final watch = Stopwatch()..start();
          await run();
          times.add(watch.elapsedMicroseconds);
        }
        times.sort();
        printOnFailure(name);
        stdout.writeln('$name: median ${times[12] / 1000} ms');
      }

      final content = BundleContent.decode(
        registry,
        unhex(vector['bundle'] as String),
      );
      final block = SignedBundle.decode(registry, signed).anchorSigs;
      final set = content.anchor.signatureSet;
      final message = set.signedBytes(
        latin1Bytes(SignedBundle.signatureContext),
        content.bytes,
      );
      for (var i = 0; i < set.members.length; i++) {
        await time('signature ${set.members[i].id}', () async {
          expect(
            await set.members[i].verifier.verify(
              content.anchor.keys[i],
              message,
              block.entries[i].signature,
            ),
            isTrue,
          );
        });
      }
      await time('verify', () => receiver().verify(signed));
      final known = receiver();
      await known.verify(signed);
      await time('known hash', () => known.verify(signed));
      final bad = flipBit(signed, signed.length - 1);
      await expectLater(known.verify(bad), completes);
      final refusing = receiver();
      await expectLater(
        refusing.verify(bad),
        _rejects(BundleReason.anchorSignature),
      );
      await time('negative cache', () async {
        await expectLater(
          refusing.verify(bad),
          _rejects(BundleReason.knownBad),
        );
      });
      await time('restore', () async {
        receiver().restore(known.snapshot());
      });
    },
    skip: Platform.environment['RP_MEASURE'] == null
        ? 'set RP_MEASURE=1 to time the verification'
        : false,
  );
}
