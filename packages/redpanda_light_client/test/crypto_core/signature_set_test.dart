/// Contract of `SignatureBlock` and `SignatureSet` (MS-CA spec §2.4): every
/// member of the set signs, and every member is required.
library;

import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/provider/standard_crypto_provider.dart';
import 'package:redpanda_light_client/src/crypto/suite/suite.dart';
import 'package:test/test.dart';

import 'support/fake_algorithms.dart';
import 'support/hex.dart';

const _fakeA = AlgId(0xFF21);
const _fakeB = AlgId(0xFF22);
const _fakeC = AlgId(0xFF23);

/// A set the contract runs over.
typedef _Case = ({String name, List<SignatureScheme> members});

/// Counts the calls of a real verifier. [publicKeyExtra] and
/// [signatureExtra] make it declare other lengths than [_inner].
final class _CountingVerifier implements Verifier {
  _CountingVerifier(
    this._inner,
    this._calls, {
    this.publicKeyExtra = 0,
    this.signatureExtra = 0,
  });

  final Verifier _inner;
  final List<AlgId> _calls;
  final int publicKeyExtra;
  final int signatureExtra;

  @override
  AlgId get id => _inner.id;
  @override
  int get publicKeyLength => _inner.publicKeyLength + publicKeyExtra;
  @override
  int get signatureLength => _inner.signatureLength + signatureExtra;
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

SignatureScheme _counting(SignatureScheme scheme, List<AlgId> calls) =>
    SignatureScheme(
      id: scheme.id,
      signer: scheme.signer,
      verifier: _CountingVerifier(scheme.verifier, calls),
    );

Uint8List _bytes(String text) => latin1Bytes(text);

void main() {
  final registry = SuiteRegistry.standard(StandardCryptoProvider());
  final context = _bytes('context');
  final message = _bytes('message');

  group('SignatureBlock', () {
    SignatureBlockEntry entry(int id, [List<int> signature = const [1, 2]]) =>
        SignatureBlockEntry(AlgId(id), signature);

    test('keeps strictly ascending entries, also none', () {
      expect(SignatureBlock([]).entries, isEmpty);
      expect(
        SignatureBlock([entry(0x0201), entry(0x0203), entry(0xFFFF)]).algIds,
        const [AlgId(0x0201), AlgId(0x0203), AlgId(0xFFFF)],
      );
    });

    test('a duplicate or unsorted list is a FormatException', () {
      for (final ids in const [
        [0x0201, 0x0201],
        [0x0203, 0x0201],
        [0x0201, 0x0203, 0x0203],
        [0x0201, 0x0210, 0x0203],
        // Low byte ascending, high byte not.
        [0x0301, 0x0202],
      ]) {
        expect(
          () => SignatureBlock([for (final id in ids) entry(id)]),
          throwsFormatException,
          reason: '$ids',
        );
      }
    });

    test('copies its inputs and cannot be modified', () {
      final signature = [1, 2, 3];
      final list = [entry(0x0201, signature)];
      final block = SignatureBlock(list);
      signature[0] = 9;
      list.add(entry(0x0100));
      expect(block.entries, hasLength(1));
      expect(block.entries.single.signature, [1, 2, 3]);
      expect(
        () => block.entries.single.signature[0] = 9,
        throwsUnsupportedError,
      );
      expect(() => block.entries.add(entry(0x0203)), throwsUnsupportedError);
    });
  });

  final cases = <_Case>[
    (name: 'S-C', members: registry.signatureSet('S-C').members),
    (name: 'S-H', members: registry.signatureSet('S-H').members),
    (
      name: 'fake set',
      members: [
        fakeSignatureScheme(_fakeA),
        fakeSignatureScheme(_fakeB),
        fakeSignatureScheme(_fakeC),
      ],
    ),
  ];

  for (final testCase in cases) {
    group('SignatureSet contract: ${testCase.name}', () {
      final calls = <AlgId>[];
      final set = SignatureSet(
        name: testCase.name,
        members: [for (final m in testCase.members) _counting(m, calls)],
      );
      late Map<AlgId, PrivateKey> privateKeys;
      late Map<AlgId, PublicKey> publicKeys;
      late SignatureBlock block;
      late Map<AlgId, PublicKey> strangers;

      setUpAll(() async {
        final pairs = {
          for (final m in set.members) m.id: await m.signer.generateKeyPair(),
        };
        privateKeys = {
          for (final MapEntry(key: id, value: p) in pairs.entries)
            id: p.privateKey,
        };
        publicKeys = {
          for (final MapEntry(key: id, value: p) in pairs.entries)
            id: p.publicKey,
        };
        strangers = {
          for (final m in set.members)
            m.id: (await m.signer.deriveKeyPair(
              List<int>.filled(32, 0x5a),
              '',
            )).publicKey,
        };
        block = await set.sign(privateKeys, context, message);
      });
      setUp(calls.clear);

      Future<bool> verify(
        SignatureBlock block, {
        Map<AlgId, PublicKey>? keys,
        List<int>? withContext,
        List<int>? withMessage,
      }) => set.verify(
        keys ?? publicKeys,
        withContext ?? context,
        withMessage ?? message,
        block,
      );

      SignatureBlock replaced(int i, List<int> signature) {
        final entries = [...block.entries];
        entries[i] = SignatureBlockEntry(entries[i].alg, signature);
        return SignatureBlock(entries);
      }

      test('one entry per member, verified by every member in order', () async {
        expect(block.algIds, set.algIds);
        expect(await verify(block), isTrue);
        expect(calls, set.algIds);
      });

      test('every component must verify', () async {
        for (var i = 0; i < set.members.length; i++) {
          final good = block.entries[i].signature;
          for (final bad in [
            flipBit(good, 0),
            flipBit(good, good.length - 1),
            good.sublist(1),
            [...good, 0],
            <int>[],
          ]) {
            expect(
              await verify(replaced(i, bad)),
              isFalse,
              reason: 'member ${set.algIds[i]}, ${bad.length} bytes',
            );
          }
        }
      });

      test('a missing, additional or foreign entry: false before any '
          'verifier runs', () async {
        final entries = block.entries;
        final foreign = SignatureBlockEntry(const AlgId(0xFFFE), [0]);
        final earlier = SignatureBlockEntry(const AlgId(0x0001), [0]);
        final wrong = [
          SignatureBlock([]),
          SignatureBlock([...entries, foreign]),
          SignatureBlock([earlier, ...entries]),
          // Same size, the last member replaced by another id.
          SignatureBlock([
            ...entries.take(entries.length - 1),
            SignatureBlockEntry(const AlgId(0xFFFE), entries.last.signature),
          ]),
          for (var i = 0; i < entries.length; i++)
            SignatureBlock([...entries]..removeAt(i)),
        ];
        for (final other in wrong) {
          expect(await verify(other), isFalse, reason: '$other');
        }
        expect(calls, isEmpty);
      });

      test('the key set must be the members\': false before any verifier '
          'runs', () async {
        final last = set.algIds.last;
        final wrong = [
          <AlgId, PublicKey>{},
          {...publicKeys}..remove(last),
          {...publicKeys, const AlgId(0xFFFE): publicKeys[last]!},
          {...publicKeys}
            ..remove(last)
            ..[const AlgId(0xFFFE)] = publicKeys[last]!,
          // The handle of another algorithm under a member's id.
          {
            ...publicKeys,
            last: PublicKey(const AlgId(0xFFFE), publicKeys[last]!.bytes),
          },
        ];
        for (final keys in wrong) {
          expect(await verify(block, keys: keys), isFalse, reason: '$keys');
        }
        expect(calls, isEmpty);
      });

      test(
        'another key, or a key of the wrong length, for one member',
        () async {
          for (final id in set.algIds) {
            for (final key in [
              strangers[id]!,
              PublicKey(id, Uint8List(1)),
              PublicKey(id, Uint8List(0)),
            ]) {
              expect(
                await verify(block, keys: {...publicKeys, id: key}),
                isFalse,
                reason: '$id $key',
              );
            }
          }
        },
      );

      test('swapped context, other message, shifted boundary', () async {
        expect(await verify(block, withContext: _bytes('contexu')), isFalse);
        expect(await verify(block, withContext: const []), isFalse);
        expect(await verify(block, withMessage: _bytes('messagf')), isFalse);
        expect(
          await verify(
            block,
            withContext: _bytes('contex'),
            withMessage: _bytes('tmessage'),
          ),
          isFalse,
        );
      });

      test('a context over 255 bytes is the caller\'s ArgumentError', () async {
        final longest = Uint8List(255);
        final signed = await set.sign(privateKeys, longest, message);
        expect(await verify(signed, withContext: longest), isTrue);
        await expectLater(
          set.sign(privateKeys, Uint8List(256), message),
          throwsArgumentError,
        );
        await expectLater(
          verify(block, withContext: Uint8List(256)),
          throwsArgumentError,
        );
      });

      test('sign needs exactly one key of each member', () async {
        final last = set.algIds.last;
        for (final keys in [
          {...privateKeys}..remove(last),
          {...privateKeys, const AlgId(0xFFFE): privateKeys[last]!},
          {
            ...privateKeys,
            last: PrivateKey(const AlgId(0xFFFE), privateKeys[last]!.bytes),
          },
        ]) {
          await expectLater(
            set.sign(keys, context, message),
            throwsArgumentError,
          );
        }
      });

      test('arguments are taken before the first await', () async {
        final c = Uint8List.fromList(context);
        final m = Uint8List.fromList(message);
        final privates = {...privateKeys};
        final signing = set.sign(privates, c, m);
        c[0] ^= 1;
        m[0] ^= 1;
        privates.clear();
        final signed = await signing;
        final publics = {...publicKeys};
        c[0] ^= 1;
        m[0] ^= 1;
        final verifying = set.verify(publics, c, m, signed);
        c[0] ^= 1;
        m[0] ^= 1;
        publics.clear();
        expect(await verifying, isTrue);
      });
    });
  }

  test('a component signed for another set with the same member does not '
      'verify', () async {
    final classical = registry.signatureSet('S-C');
    final hybrid = registry.signatureSet('S-H');
    final keys = {
      for (final m in hybrid.members) m.id: await m.signer.generateKeyPair(),
    };
    final first = hybrid.algIds.first;
    final small = await classical.sign(
      {first: keys[first]!.privateKey},
      context,
      message,
    );
    final large = await hybrid.sign(
      {for (final id in hybrid.algIds) id: keys[id]!.privateKey},
      context,
      message,
    );
    expect(
      await classical.verify(
        {first: keys[first]!.publicKey},
        context,
        message,
        SignatureBlock([large.entries.first]),
      ),
      isFalse,
    );
    expect(
      await hybrid.verify(
        {for (final id in hybrid.algIds) id: keys[id]!.publicKey},
        context,
        message,
        SignatureBlock([small.entries.single, large.entries.last]),
      ),
      isFalse,
    );
  });

  test('the signed bytes are the rp-sig-v1 layout', () {
    expect(
      hex(registry.signatureSet('S-H').signedBytes([0xaa, 0xbb], [0xcc])),
      '${hex(_bytes('rp-sig-v1'))}02aabb000202010203cc',
    );
  });

  // No SLH-DSA signature is made here (seconds each): the two other members
  // sign for real, the SLH-DSA entry is zeros.
  test('anchor-node-v1 needs its SLH-DSA component', () async {
    final set = registry.anchorSet('anchor-node-v1');
    const slh = StandardSuites.slhDsaSha2256s;
    final calls = <AlgId>[];
    final counted = SignatureSet(
      name: set.name,
      members: [for (final m in set.members) _counting(m, calls)],
    );
    final keys = <AlgId, PublicKey>{};
    final entries = <SignatureBlockEntry>[];
    final signed = counted.signedBytes(context, message);
    for (final m in set.members) {
      final pair = await m.signer.deriveKeyPair(
        List<int>.generate(m.id == slh ? 96 : 32, (i) => i),
        '',
      );
      keys[m.id] = pair.publicKey;
      entries.add(
        SignatureBlockEntry(
          m.id,
          m.id == slh
              ? Uint8List(m.signatureLength)
              : await m.signer.sign(pair.privateKey, signed),
        ),
      );
    }
    expect(
      await counted.verify(keys, context, message, SignatureBlock(entries)),
      isFalse,
    );
    expect(calls, set.algIds);
    calls.clear();
    expect(
      await counted.verify(
        keys,
        context,
        message,
        SignatureBlock(entries.sublist(0, 2)),
      ),
      isFalse,
    );
    expect(calls, isEmpty);
  });

  test('a set needs members in strictly ascending id order', () {
    final a = fakeSignatureScheme(_fakeA);
    final b = fakeSignatureScheme(_fakeB);
    for (final members in [
      <SignatureScheme>[],
      [a, a],
      [b, a],
    ]) {
      expect(
        () => SignatureSet(name: 'S-T', members: members),
        throwsArgumentError,
      );
    }
  });

  test('a set needs a name', () {
    for (final name in ['', ' ']) {
      expect(
        () => SignatureSet(name: name, members: [fakeSignatureScheme(_fakeA)]),
        throwsArgumentError,
        reason: '"$name"',
      );
    }
  });

  test('a scheme needs both halves of its algorithm, with equal lengths', () {
    final a = fakeSignatureScheme(_fakeA);
    final b = fakeSignatureScheme(_fakeB);
    for (final (reason, id, signer, verifier) in [
      ('signer', _fakeA, b.signer, a.verifier),
      ('verifier', _fakeA, a.signer, b.verifier),
      ('id', _fakeB, a.signer, a.verifier),
      (
        'public key length',
        _fakeA,
        a.signer,
        _CountingVerifier(a.verifier, [], publicKeyExtra: 1),
      ),
      (
        'signature length',
        _fakeA,
        a.signer,
        _CountingVerifier(a.verifier, [], signatureExtra: 1),
      ),
    ]) {
      expect(
        () => SignatureScheme(id: id, signer: signer, verifier: verifier),
        throwsArgumentError,
        reason: reason,
      );
    }
  });

  test('the members of a set and the signed bytes cannot be modified', () {
    for (final name in ['S-C', 'S-H']) {
      final set = registry.signatureSet(name);
      expect(() => set.members.removeLast(), throwsUnsupportedError);
      expect(
        () => set.signedBytes(context, message)[0] = 0,
        throwsUnsupportedError,
      );
    }
  });
}
