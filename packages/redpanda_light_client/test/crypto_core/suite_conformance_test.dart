/// Registry mirror, `SuiteRegistry` and the conformance run over **every**
/// registered row, including the fake suite `0xFF01` that only this test
/// wires in (MS-CA spec §8.2 and acceptance criterion 1, as far as phase 1
/// goes: DH agree or KEM + KDF + AEAD round trip per suite row, sign/verify per
/// signature scheme row, signature set and anchor set).
library;

import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/provider/standard_crypto_provider.dart';
import 'package:redpanda_light_client/src/crypto/suite/suite.dart';
import 'package:test/test.dart';

import 'port_contracts.dart';
import 'support/fake_algorithms.dart';
import 'support/hex.dart';
import 'support/signature_fixtures.dart';

// --- Test wiring of the fake suite: rows only, no change to lib/. ---------

const _fakeAlgorithmRows = [
  AlgorithmRow(
    id: fakeDhId,
    name: 'fake DH',
    role: AlgorithmRole.dh,
    publicKeyLength: 16,
    privateKeyLength: 16,
    sharedSecretLength: 16,
  ),
  AlgorithmRow(
    id: fakeAeadId,
    name: 'fake AEAD',
    role: AlgorithmRole.aead,
    keyLength: 24,
    nonceLength: 8,
    tagLength: 8,
  ),
  AlgorithmRow(
    id: fakeKdfId,
    name: 'fake KDF',
    role: AlgorithmRole.kdf,
    hashLength: 64,
  ),
];

const _fakeKemRow = AlgorithmRow(
  id: fakeKemId,
  name: 'fake KEM',
  role: AlgorithmRole.kem,
  publicKeyLength: 16,
  privateKeyLength: 16,
  seedLength: 16,
  ciphertextLength: 16,
  sharedSecretLength: 24,
);

const _fakeKemSuiteRow = SuiteRow(
  id: fakeKemLinkSuiteId,
  name: 'L-FAKE-KEM',
  layer: Layer.link,
  keyAgreement: fakeKemId,
  keyAgreementRole: AlgorithmRole.kem,
  aead: fakeAeadId,
  kdf: fakeKdfId,
);

const _fakeSuiteRow = SuiteRow(
  id: fakeLinkSuiteId,
  name: 'L-FAKE',
  layer: Layer.link,
  keyAgreement: fakeDhId,
  aead: fakeAeadId,
  kdf: fakeKdfId,
);

SuiteRegistry _registryWithFakeSuite() => SuiteRegistry.withTestSuites(
  provider: FakeAlgorithmsProvider(StandardCryptoProvider()),
  algorithms: [...StandardSuites.algorithms, ..._fakeAlgorithmRows],
  suites: [...StandardSuites.suites, _fakeSuiteRow],
  signatureSchemes: StandardSuites.signatureSchemes,
  signatureSets: StandardSuites.signatureSets,
  anchorSets: StandardSuites.anchorSets,
);

SuiteRegistry _kemRegistry() => SuiteRegistry.withTestSuites(
  provider: FakeAlgorithmsProvider(StandardCryptoProvider()),
  algorithms: [
    ...StandardSuites.algorithms,
    ..._fakeAlgorithmRows,
    _fakeKemRow,
  ],
  suites: [...StandardSuites.suites, _fakeKemSuiteRow],
  signatureSchemes: StandardSuites.signatureSchemes,
  signatureSets: StandardSuites.signatureSets,
  anchorSets: StandardSuites.anchorSets,
);

// --- The conformance run -------------------------------------------------

Uint8List _pattern(int length, int start) =>
    Uint8List.fromList(List<int>.generate(length, (i) => (start + i) & 0xff));

/// Ephemeral–static key agreement, key schedule and one sealed message,
/// with every length read from the ports. [packetLength] (onion: the cell
/// size) fixes the length of `ephemeral public key ‖ ciphertext ‖ tag`.
Future<void> _suiteRoundTrip(
  DiffieHellman dh,
  Aead aead,
  Kdf kdf, {
  int? packetLength,
}) async {
  final recipient = await dh.generateKeyPair();
  final ephemeral = await dh.generateKeyPair();
  final info = latin1Bytes('conformance');
  final salt = _pattern(kdf.hashLength, 9);
  final aad = _pattern(7, 1);

  Future<(Uint8List, Uint8List)> keyAndNonce(Uint8List shared) async {
    expect(shared, hasLength(dh.sharedSecretLength));
    final okm = await kdf.derive(
      ikm: shared,
      salt: salt,
      info: info,
      length: aead.keyLength + aead.nonceLength,
    );
    return (okm.sublist(0, aead.keyLength), okm.sublist(aead.keyLength));
  }

  // Sender.
  final (key, nonce) = await keyAndNonce(
    await dh.agree(ephemeral.privateKey, recipient.publicKey),
  );
  final plaintextLength = packetLength == null
      ? 100
      : packetLength - dh.publicKeyLength - aead.tagLength;
  final plaintext = _pattern(plaintextLength, 3);
  final packet = Uint8List.fromList([
    ...ephemeral.publicKey.bytes,
    ...await aead.seal(key, nonce, plaintext, aad),
  ]);
  expect(
    packet,
    hasLength(dh.publicKeyLength + plaintextLength + aead.tagLength),
  );
  if (packetLength != null) expect(packet, hasLength(packetLength));

  // Recipient, from the wire bytes.
  final peer = dh.publicKeyFromBytes(packet.sublist(0, dh.publicKeyLength));
  final (key2, nonce2) = await keyAndNonce(
    await dh.agree(dh.privateKeyFromBytes(recipient.privateKey.bytes), peer),
  );
  expect(key2, key);
  expect(nonce2, nonce);
  expect(
    await aead.open(key2, nonce2, packet.sublist(dh.publicKeyLength), aad),
    plaintext,
  );

  // A third party derives another key and cannot open the packet.
  final stranger = await dh.generateKeyPair();
  final (key3, nonce3) = await keyAndNonce(
    await dh.agree(stranger.privateKey, peer),
  );
  expect(key3, isNot(key));
  await expectLater(
    aead.open(key3, nonce3, packet.sublist(dh.publicKeyLength), aad),
    throwsA(isA<AeadAuthenticationException>()),
  );

  // A flipped bit anywhere in the sealed part is rejected.
  await expectLater(
    aead.open(
      key2,
      nonce2,
      flipBit(packet.sublist(dh.publicKeyLength), plaintextLength ~/ 2),
      aad,
    ),
    throwsA(isA<AeadAuthenticationException>()),
  );
}

/// Encapsulation to a static key, key schedule and one sealed message.
Future<void> _kemSuiteRoundTrip(Kem kem, Aead aead, Kdf kdf) async {
  final recipient = await kem.generateKeyPair();
  final sent = await kem.encapsulate(
    kem.publicKeyFromBytes(recipient.publicKey.bytes),
  );
  Future<Uint8List> key(Uint8List shared) => kdf.derive(
    ikm: shared,
    salt: _pattern(kdf.hashLength, 9),
    info: latin1Bytes('conformance'),
    length: aead.keyLength,
  );
  final nonce = _pattern(aead.nonceLength, 2);
  final aad = _pattern(7, 1);
  final plaintext = _pattern(100, 3);
  final sealed = await aead.seal(
    await key(sent.sharedSecret),
    nonce,
    plaintext,
    aad,
  );

  Future<Uint8List> open(PrivateKey privateKey, List<int> ciphertext) async =>
      aead.open(
        await key(await kem.decapsulate(privateKey, ciphertext)),
        nonce,
        sealed,
        aad,
      );

  expect(await open(recipient.privateKey, sent.ciphertext), plaintext);

  // Another key or a modified ciphertext: rejected by the KEM, or another
  // secret that does not open the message.
  final rejected = throwsA(
    anyOf(isA<KemException>(), isA<AeadAuthenticationException>()),
  );
  final stranger = await kem.generateKeyPair();
  await expectLater(open(stranger.privateKey, sent.ciphertext), rejected);
  await expectLater(
    open(recipient.privateKey, flipBit(sent.ciphertext, 3)),
    rejected,
  );
}

Future<void> _signatureRoundTrip(SignatureScheme scheme) async {
  final pair = await scheme.signer.generateKeyPair();
  final message = _pattern(200, 5);
  final signature = await scheme.signer.sign(pair.privateKey, message);
  expect(pair.publicKey.bytes, hasLength(scheme.publicKeyLength));
  expect(pair.privateKey.bytes, hasLength(scheme.privateKeyLength));
  expect(signature, hasLength(scheme.signatureLength));
  final publicKey = scheme.verifier.publicKeyFromBytes(pair.publicKey.bytes);
  expect(await scheme.verifier.verify(publicKey, message, signature), isTrue);
  expect(
    await scheme.verifier.verify(publicKey, flipBit(message, 0), signature),
    isFalse,
  );
  expect(
    await scheme.verifier.verify(publicKey, message, flipBit(signature, 0)),
    isFalse,
  );
  final other = await scheme.signer.generateKeyPair();
  expect(
    await scheme.verifier.verify(other.publicKey, message, signature),
    isFalse,
  );
}

/// Signs and verifies with every member of [set]; each member is needed.
Future<void> _signatureSetRoundTrip(SignatureSet set) async {
  final pairs = {
    for (final member in set.members)
      member.id: await member.signer.generateKeyPair(),
  };
  final publicKeys = {
    for (final MapEntry(key: id, value: pair) in pairs.entries)
      id: pair.publicKey,
  };
  final context = latin1Bytes('conformance');
  final message = _pattern(200, 5);
  final block = await set.sign(
    {
      for (final MapEntry(key: id, value: pair) in pairs.entries)
        id: pair.privateKey,
    },
    context,
    message,
  );
  expect(block.algIds, set.algIds);
  expect(await set.verify(publicKeys, context, message, block), isTrue);
  expect(
    await set.verify(publicKeys, context, flipBit(message, 0), block),
    isFalse,
  );
  for (var i = 0; i < block.entries.length; i++) {
    final entries = [...block.entries];
    entries[i] = SignatureBlockEntry(
      entries[i].alg,
      flipBit(entries[i].signature, 0),
    );
    expect(
      await set.verify(publicKeys, context, message, SignatureBlock(entries)),
      isFalse,
      reason: '${set.name}: member ${entries[i].alg}',
    );
  }
}

/// [set] with its SLH-DSA member replaced by a fake of the same id: one
/// SLH-DSA signature takes seconds in Dart. The adapter itself is covered by
/// its own tests.
SignatureSet _withFakeSlhDsa(SignatureSet set) => SignatureSet(
  name: set.name,
  members: [
    for (final member in set.members)
      member.id == StandardSuites.slhDsaSha2256s
          ? fakeSignatureScheme(member.id)
          : member,
  ],
);

/// Runs the round trips over every row of [registry]; returns the suite ids
/// it covered.
Future<Set<SuiteId>> _conformanceRun(SuiteRegistry registry) async {
  final covered = <SuiteId>{};
  for (final layer in Layer.values) {
    for (final id in registry.shipped(layer)) {
      switch (layer) {
        case Layer.link:
          final suite = registry.link(id);
          expect(suite.id, id);
          if (suite.usesKem) {
            await _kemSuiteRoundTrip(suite.kem, suite.aead, suite.kdf);
          } else {
            await _suiteRoundTrip(suite.dh, suite.aead, suite.kdf);
          }
        case Layer.onion:
          final suite = registry.onion(id);
          expect(suite.id, id);
          await _suiteRoundTrip(
            suite.dh,
            suite.aead,
            suite.kdf,
            packetLength: suite.cellSize,
          );
        case Layer.e2e:
          final suite = registry.e2e(id);
          expect(suite.id, id);
          await _suiteRoundTrip(suite.dh, suite.aead, suite.kdf);
      }
      expect(covered.add(id), isTrue, reason: 'suite $id shipped twice');
    }
  }
  for (final row in registry.signatureSchemeRows) {
    for (final id in row.algorithms) {
      await _signatureRoundTrip(registry.signatureScheme(id));
    }
  }
  expect(registry.signatureSetNames, StandardSuites.signatureSets.keys);
  expect(registry.anchorSetNames, StandardSuites.anchorSets.keys);
  for (final set in [
    for (final name in registry.signatureSetNames) registry.signatureSet(name),
    for (final name in registry.anchorSetNames) registry.anchorSet(name),
  ]) {
    expect(
      set.algIds,
      StandardSuites.signatureSets[set.name] ??
          StandardSuites.anchorSets[set.name],
    );
    for (final member in set.members) {
      expect(registry.signatureScheme(member.id), same(member));
    }
    await _signatureSetRoundTrip(_withFakeSlhDsa(set));
  }
  return covered;
}

void main() {
  final unknownId = throwsA(isA<UnknownCryptoIdException>());

  group('StandardSuites (registry mirror)', () {
    // The rows themselves are compared with the vendored
    // `crypto-registry.json` in registry_mirror_test.dart; here only the
    // shape of toJson() that comparison relies on.
    test('toJson() has the shape of a crypto-registry.json row', () {
      expect(StandardSuites.suites[3].toJson(), {
        'id': '0x0201',
        'name': 'O-C1',
        'layer': 'ONION',
        'keyAgreement': {
          'role': 'DH',
          'algorithms': ['0x0181'],
        },
        'aead': '0x0301',
        'kdf': '0x0401',
        'sizes': {'cellSize': 2048},
      });
      expect(StandardSuites.suites[0].toJson()['sizes'], isEmpty);
      expect(StandardSuites.algorithms[1].toJson(), {
        'id': '0x0181',
        'name': 'X25519 Diffie-Hellman (raw, RFC 7748)',
        'role': 'DH',
        'lengths': {
          'publicKey': 32,
          'privateKey': 32,
          'seed': 32,
          'sharedSecret': 32,
        },
      });
      expect(StandardSuites.signatureSchemes.single.toJson(), {
        'name': 'S-C',
        'algorithms': ['0x0201'],
        'signatureEncoding': 'raw',
      });
      // Ids are written with four upper-case hex digits.
      expect(
        const SuiteRow(
          id: SuiteId(0xff0a),
          name: 'x',
          layer: Layer.link,
          keyAgreement: AlgId(0x00ab),
          aead: AlgId(0),
          kdf: AlgId(0xffff),
        ).toJson(),
        containsPair('id', '0xFF0A'),
      );
    });

    test('every suite id carries its row\'s layer in the high byte', () {
      for (final row in StandardSuites.suites) {
        expect(row.id.layer, row.layer, reason: row.name);
        expect(row.id.isTestOnly, isFalse, reason: row.name);
      }
    });

    test('the sizes in the algorithm rows are the lengths the adapters '
        'declare', () {
      // The fake KEM row too, next to the shipped ones.
      final provider = FakeAlgorithmsProvider(StandardCryptoProvider());
      for (final row in [...StandardSuites.algorithms, _fakeKemRow]) {
        final Map<String, Object> declared;
        switch (row.role) {
          case AlgorithmRole.dh:
            final dh = provider.diffieHellman(row.id);
            declared = {
              'publicKey': dh.publicKeyLength,
              'privateKey': dh.privateKeyLength,
              'sharedSecret': dh.sharedSecretLength,
            };
          case AlgorithmRole.sig:
            final signer = provider.signer(row.id);
            final verifier = provider.verifier(row.id);
            expect(verifier.publicKeyLength, signer.publicKeyLength);
            expect(verifier.signatureLength, signer.signatureLength);
            declared = {
              'publicKey': signer.publicKeyLength,
              'privateKey': signer.privateKeyLength,
              'signature': signer.signatureLength,
            };
          case AlgorithmRole.aead:
            final aead = provider.aead(row.id);
            declared = {
              'key': aead.keyLength,
              'nonce': aead.nonceLength,
              'tag': aead.tagLength,
            };
          case AlgorithmRole.kdf:
            final kdf = provider.kdf(row.id);
            declared = {'hash': kdf.hashLength};
          case AlgorithmRole.kem:
            final kem = provider.kem(row.id);
            declared = {
              'publicKey': kem.publicKeyLength,
              'privateKey': kem.privateKeyLength,
              'ciphertext': kem.ciphertextLength,
              'sharedSecret': kem.sharedSecretLength,
              'seed': kem.seedLength,
            };
          case AlgorithmRole.hash:
            declared = {'hash': provider.digest(row.id).length};
        }
        // `maxExpand` and, outside KEM, `seed` have no getter on the ports;
        // the mirror test checks them against what the adapters do.
        final lengths = {...row.toJson()['lengths'] as Map<String, int>}
          ..remove('maxExpand');
        if (row.role != AlgorithmRole.kem) lengths.remove('seed');
        expect(lengths, declared, reason: row.name);
      }
    });
  });

  group('SuiteRegistry.standard', () {
    final registry = SuiteRegistry.standard(StandardCryptoProvider());

    test('ships exactly these suites per layer', () {
      expect(registry.shipped(Layer.link), const [
        SuiteId(0x0100),
        SuiteId(0x0111),
        SuiteId(0x0112),
      ]);
      expect(registry.shipped(Layer.onion), const [
        SuiteId(0x0201),
        SuiteId(0x0202),
      ]);
      expect(registry.shipped(Layer.e2e), const [SuiteId(0x0301)]);
    });

    test('resolves the protocol-24 suites to their ports', () {
      for (final (id, aeadId) in const [(0x0111, 0x0301), (0x0112, 0x0302)]) {
        final link = registry.linkWithKem(SuiteId(id));
        expect(link.kem.id, const AlgId(0x0120));
        expect(link.aead.id, AlgId(aeadId));
        expect(link.kdf.id, const AlgId(0x0402));
      }
      final onion = registry.onion(const SuiteId(0x0202));
      expect(onion.dh.id, const AlgId(0x0181));
      expect(onion.aead.id, const AlgId(0x0302));
      expect(onion.kdf.id, const AlgId(0x0402));
      expect(onion.cellSize, 2048);
    });

    test('the hash of each KDF is one of the hash rows', () async {
      final data = _pattern(100, 1);
      for (final (kdf, hash) in const [(0x0401, 0x0501), (0x0402, 0x0502)]) {
        expect(
          await registry.provider.kdf(AlgId(kdf)).hash(data),
          registry.provider.digest(AlgId(hash)).hash(data),
        );
      }
    });

    test('a fixed purpose needs a hash row, and a registry without the '
        'purpose answers with the exception for unknown ids', () {
      SuiteRegistry build(Map<FixedPurpose, AlgId> fixedPurpose) =>
          SuiteRegistry(
            provider: StandardCryptoProvider(),
            algorithms: StandardSuites.algorithms,
            suites: StandardSuites.suites,
            signatureSchemes: StandardSuites.signatureSchemes,
            fixedPurpose: fixedPurpose,
          );
      for (final id in const [AlgId(0x0401), AlgId(0x0503)]) {
        expect(
          () => build({FixedPurpose.fingerprint: id}),
          throwsA(
            isA<ArgumentError>().having(
              (e) => e.toString(),
              'text',
              contains('fixed purpose fingerprint'),
            ),
          ),
        );
      }
      expect(
        () => build(const {}).fixedPurposeDigest(FixedPurpose.fingerprint),
        unknownId,
      );
    });

    test('resolves each suite to ports with the registered ids', () {
      final link = registry.link(const SuiteId(0x0100));
      final onion = registry.onion(const SuiteId(0x0201));
      final e2e = registry.e2e(const SuiteId(0x0301));
      for (final (dh, aead, kdf) in [
        (link.dh, link.aead, link.kdf),
        (onion.dh, onion.aead, onion.kdf),
        (e2e.dh, e2e.aead, e2e.kdf),
      ]) {
        expect(dh.id, const AlgId(0x0181));
        expect(aead.id, const AlgId(0x0301));
        expect(kdf.id, const AlgId(0x0401));
      }
      expect(onion.cellSize, 2048);
    });

    test('sign and verify for every signature algorithm row', () async {
      for (final row in registry.algorithmRows) {
        if (row.role != AlgorithmRole.sig) continue;
        final scheme = registry.signatureScheme(row.id);
        // One SLH-DSA signature takes seconds in Dart: this row alone is
        // checked on a committed BouncyCastle key and signature.
        if (row.id == StandardSuites.slhDsaSha2256s) {
          expect(
            await fixtureRoundTrip(
              scheme.signer,
              scheme.verifier,
              bcSignatures('SLH-DSA-SHA2-256s').single,
            ),
            isTrue,
          );
        } else {
          await _signatureRoundTrip(scheme);
        }
      }
    });

    test('signature scheme, signature set and anchor set lookup', () {
      final scheme = registry.signatureScheme(const AlgId(0x0201));
      expect(scheme.id, const AlgId(0x0201));
      expect(scheme.publicKeyLength, 32);
      expect(scheme.privateKeyLength, 32);
      expect(scheme.signatureLength, 64);
      expect(registry.signatureSet('S-C').members, [same(scheme)]);
      expect(registry.signatureSet('S-H').algIds, const [
        AlgId(0x0201),
        AlgId(0x0203),
      ]);
      expect(registry.anchorSet('anchor-node-v1').algIds, const [
        AlgId(0x0201),
        AlgId(0x0203),
        AlgId(0x0210),
      ]);
    });

    test('an unknown id, and an id of another layer, is a clear error', () {
      expect(() => registry.link(const SuiteId(0x0102)), unknownId);
      expect(() => registry.link(const SuiteId(0x0201)), unknownId);
      expect(() => registry.onion(const SuiteId(0x0100)), unknownId);
      expect(() => registry.e2e(const SuiteId(0x0201)), unknownId);
      expect(() => registry.link(fakeLinkSuiteId), unknownId);
      expect(() => registry.signatureScheme(const AlgId(0x0204)), unknownId);
      expect(() => registry.signatureScheme(const AlgId(0x0181)), unknownId);
      // Signature sets and anchor sets are separate lookups.
      for (final name in const ['S-X', 'anchor-node-v1']) {
        expect(() => registry.signatureSet(name), unknownId, reason: name);
      }
      for (final name in const ['anchor-node-v2', 'S-H']) {
        expect(() => registry.anchorSet(name), unknownId, reason: name);
      }
      expect(
        () => registry.link(const SuiteId(0x0102)),
        throwsA(
          isA<UnknownCryptoIdException>().having(
            (e) => e.toString(),
            'text',
            allOf(contains('0x0102'), contains('LINK')),
          ),
        ),
      );
    });

    test('the row lists cannot be modified', () {
      expect(
        () => registry.suiteRows.add(_fakeSuiteRow),
        throwsUnsupportedError,
      );
      expect(
        () => registry.shipped(Layer.link).add(fakeLinkSuiteId),
        returnsNormally,
        reason: 'shipped() returns a copy',
      );
      expect(registry.shipped(Layer.link), hasLength(3));
    });
  });

  group('SuiteRegistry construction rejects', () {
    final provider = StandardCryptoProvider();

    SuiteRegistry build({
      List<AlgorithmRow>? algorithms,
      List<SuiteRow>? suites,
      List<SignatureSchemeRow>? signatureSchemes,
      Map<String, List<AlgId>>? signatureSets,
      Map<String, List<AlgId>>? anchorSets,
      CryptoProvider? withProvider,
    }) => SuiteRegistry(
      provider: withProvider ?? provider,
      algorithms: algorithms ?? StandardSuites.algorithms,
      suites: suites ?? StandardSuites.suites,
      signatureSchemes: signatureSchemes ?? StandardSuites.signatureSchemes,
      signatureSets: signatureSets ?? StandardSuites.signatureSets,
      anchorSets: anchorSets ?? StandardSuites.anchorSets,
    );

    SuiteRow row(
      int id,
      Layer layer, {
      int keyAgreement = 0x0181,
      int aead = 0x0301,
      int kdf = 0x0401,
      int? cellSize,
    }) => SuiteRow(
      id: SuiteId(id),
      name: 'T',
      layer: layer,
      keyAgreement: AlgId(keyAgreement),
      aead: AlgId(aead),
      kdf: AlgId(kdf),
      cellSize: cellSize,
    );

    test('a test-only suite id in a production registry: the default '
        'constructor has no switch for it', () {
      expect(
        () => build(
          withProvider: FakeAlgorithmsProvider(provider),
          algorithms: [...StandardSuites.algorithms, ..._fakeAlgorithmRows],
          suites: [...StandardSuites.suites, _fakeSuiteRow],
        ),
        throwsArgumentError,
      );
      expect(
        () => build(suites: [row(0xFF02, Layer.e2e)]),
        throwsArgumentError,
      );
    });

    test('a duplicate suite id, algorithm id, scheme name or set name', () {
      expect(
        () =>
            build(suites: [...StandardSuites.suites, row(0x0100, Layer.link)]),
        throwsArgumentError,
      );
      expect(
        () => build(
          algorithms: [
            ...StandardSuites.algorithms,
            StandardSuites.algorithms.first,
          ],
        ),
        throwsArgumentError,
      );
      expect(
        () => build(
          signatureSchemes: [
            ...StandardSuites.signatureSchemes,
            ...StandardSuites.signatureSchemes,
          ],
        ),
        throwsArgumentError,
      );
      // One name space for signature and anchor sets.
      expect(
        () => build(
          anchorSets: {
            'S-H': [StandardSuites.ed25519],
          },
        ),
        throwsArgumentError,
      );
    });

    SuiteRegistry buildFake(
      List<SuiteRow> suites, {
      List<AlgorithmRow> extra = const [],
    }) => SuiteRegistry.withTestSuites(
      provider: FakeAlgorithmsProvider(provider),
      algorithms: [
        ...StandardSuites.algorithms,
        ..._fakeAlgorithmRows,
        ...extra,
      ],
      suites: suites,
      signatureSchemes: StandardSuites.signatureSchemes,
    );

    test('one id in two roles is two rows, not a duplicate', () {
      final registry = buildFake(
        const [_fakeSuiteRow],
        extra: const [
          AlgorithmRow(id: fakeKdfId, name: 'x', role: AlgorithmRole.hash),
        ],
      );
      expect(registry.link(fakeLinkSuiteId).kdf.id, fakeKdfId);
    });

    test('a KEM row on an onion or e2e suite, or a key agreement role that '
        'is neither DH nor KEM', () {
      for (final layer in [Layer.onion, Layer.e2e]) {
        expect(
          () => buildFake(
            [
              SuiteRow(
                id: const SuiteId(0xFF03),
                name: 'T',
                layer: layer,
                keyAgreement: fakeKemId,
                keyAgreementRole: AlgorithmRole.kem,
                aead: fakeAeadId,
                kdf: fakeKdfId,
                cellSize: 1024,
              ),
            ],
            extra: [_fakeKemRow],
          ),
          throwsA(
            isA<ArgumentError>().having(
              (e) => e.toString(),
              'text',
              contains('only a LINK suite takes a KEM'),
            ),
          ),
          reason: layer.name,
        );
      }
      expect(
        () => build(
          suites: const [
            SuiteRow(
              id: SuiteId(0x0102),
              name: 'T',
              layer: Layer.link,
              keyAgreement: StandardSuites.aes256Gcm,
              keyAgreementRole: AlgorithmRole.aead,
              aead: StandardSuites.aes256Gcm,
              kdf: StandardSuites.hkdfSha256,
            ),
          ],
        ),
        throwsArgumentError,
      );
    });

    test('a key agreement role without a row of that role', () {
      // The KEM row is missing.
      expect(() => buildFake([_fakeKemSuiteRow]), throwsArgumentError);
      // A KEM id named as a Diffie-Hellman.
      expect(
        () => buildFake(
          [
            const SuiteRow(
              id: fakeKemLinkSuiteId,
              name: 'T',
              layer: Layer.link,
              keyAgreement: fakeKemId,
              aead: fakeAeadId,
              kdf: fakeKdfId,
            ),
          ],
          extra: [_fakeKemRow],
        ),
        throwsArgumentError,
      );
    });

    test('a row without an adapter, even if no suite names it', () {
      for (final role in AlgorithmRole.values) {
        expect(
          () => build(
            algorithms: [
              ...StandardSuites.algorithms,
              AlgorithmRow(id: const AlgId(0xFF52), name: 'x', role: role),
            ],
          ),
          throwsArgumentError,
          reason: role.name,
        );
      }
      expect(
        () => build(algorithms: [...StandardSuites.algorithms, _fakeKemRow]),
        throwsArgumentError,
      );
      expect(
        () => build(
          algorithms: [
            ...StandardSuites.algorithms,
            const AlgorithmRow(
              id: AlgId(0xFF51),
              name: 'x',
              role: AlgorithmRole.hash,
              hashLength: 32,
            ),
          ],
        ),
        throwsArgumentError,
      );
    });

    test('a suite id whose high byte contradicts the row\'s layer', () {
      expect(
        () => build(suites: [row(0x0102, Layer.e2e)]),
        throwsArgumentError,
      );
      expect(
        () => build(suites: [row(0x0402, Layer.link)]),
        throwsArgumentError,
      );
    });

    test('a signature scheme that is empty or names an algorithm twice', () {
      for (final algorithms in [
        <AlgId>[],
        [StandardSuites.ed25519, StandardSuites.ed25519],
      ]) {
        expect(
          () => build(
            signatureSchemes: [
              SignatureSchemeRow(name: 'S-T', algorithms: algorithms),
            ],
          ),
          throwsArgumentError,
          reason: '$algorithms',
        );
      }
    });

    test('a signature or anchor set that is empty, names an algorithm twice '
        'or out of order, or names no signature algorithm', () {
      for (final algorithms in [
        <AlgId>[],
        [StandardSuites.ed25519, StandardSuites.ed25519],
        [StandardSuites.mlDsa87, StandardSuites.ed25519],
        [const AlgId(0x0204)],
        [StandardSuites.x25519Raw],
      ]) {
        final rows = {'S-T': algorithms};
        for (final construct in [
          () => build(signatureSets: rows),
          () => build(anchorSets: rows),
        ]) {
          expect(construct, throwsArgumentError, reason: '$algorithms');
        }
      }
    });

    test('an onion row without cell size', () {
      expect(
        () => build(suites: [row(0x0202, Layer.onion)]),
        throwsArgumentError,
      );
      expect(
        build(
          suites: [row(0x0202, Layer.onion, cellSize: 1024)],
        ).onion(const SuiteId(0x0202)).cellSize,
        1024,
      );
    });

    test('an AEAD or KDF that has an adapter but no algorithm row', () {
      final withAdapters = FakeAlgorithmsProvider(provider);
      for (final (suite, message) in [
        (row(0x0102, Layer.link, aead: 0xFF31), 'is no aead algorithm row'),
        (row(0x0102, Layer.link, kdf: 0xFF41), 'is no kdf algorithm row'),
      ]) {
        expect(
          () => build(withProvider: withAdapters, suites: [suite]),
          throwsA(
            isA<ArgumentError>().having(
              (e) => e.message,
              'message',
              contains(message),
            ),
          ),
        );
      }
    });

    test('a row naming an algorithm without a row, of another role, or '
        'missing in the provider', () {
      expect(
        () => build(suites: [row(0x0102, Layer.link, aead: 0x0303)]),
        throwsArgumentError,
      );
      expect(
        () => build(suites: [row(0x0102, Layer.link, keyAgreement: 0x0201)]),
        throwsArgumentError,
      );
      expect(
        () => build(suites: [row(0x0102, Layer.link, kdf: 0x0301)]),
        throwsArgumentError,
      );
      expect(
        () => build(
          signatureSchemes: const [
            SignatureSchemeRow(name: 'S-X', algorithms: [AlgId(0x0181)]),
          ],
        ),
        throwsArgumentError,
      );
      // The fake rows are consistent, but the standard provider has no
      // adapter for them: fails at construction, not at first use.
      expect(
        () => SuiteRegistry.withTestSuites(
          provider: provider,
          algorithms: [...StandardSuites.algorithms, ..._fakeAlgorithmRows],
          suites: [_fakeSuiteRow],
          signatureSchemes: StandardSuites.signatureSchemes,
        ),
        throwsArgumentError,
      );
    });
  });

  group('conformance over every registry row', () {
    test('standard registry: every suite, scheme row, signature set and anchor '
        'set', () async {
      final registry = SuiteRegistry.standard(StandardCryptoProvider());
      final covered = await _conformanceRun(registry);
      expect(covered, {for (final row in registry.suiteRows) row.id});
      expect(covered, hasLength(6));
      expect(
        covered,
        containsAll(const [SuiteId(0x0111), SuiteId(0x0112), SuiteId(0x0202)]),
      );
    });

    test('with the fake suite 0xFF01 registered from test wiring', () async {
      final registry = _registryWithFakeSuite();
      expect(registry.shipped(Layer.link), [
        const SuiteId(0x0100),
        const SuiteId(0x0111),
        const SuiteId(0x0112),
        fakeLinkSuiteId,
      ]);
      final fake = registry.link(fakeLinkSuiteId);
      expect(fake.dh.publicKeyLength, 16);
      expect(fake.aead.keyLength, 24);
      expect(fake.aead.nonceLength, 8);
      expect(fake.aead.tagLength, 8);
      expect(fake.kdf.hashLength, 64);

      final covered = await _conformanceRun(registry);
      expect(covered, {for (final row in registry.suiteRows) row.id});
      expect(covered, contains(fakeLinkSuiteId));
      expect(covered, hasLength(7));
    });
  });

  group('LinkSuite key agreement', () {
    final registry = _kemRegistry();

    test('a DH suite has no KEM, a KEM suite has no DiffieHellman', () {
      final dh = registry.link(const SuiteId(0x0100));
      expect(dh.usesKem, isFalse);
      expect(dh.dh.id, StandardSuites.x25519Raw);
      expect(
        () => dh.kem,
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('not a KEM'),
          ),
        ),
      );
      final kem = registry.link(fakeKemLinkSuiteId);
      expect(kem.usesKem, isTrue);
      expect(kem.kem.id, fakeKemId);
      expect(
        () => kem.dh,
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('not a DiffieHellman'),
          ),
        ),
      );
    });

    test('linkWithKem answers every other id with the exception for '
        'unknown ids', () {
      expect(
        registry.linkWithKem(fakeKemLinkSuiteId),
        same(registry.link(fakeKemLinkSuiteId)),
      );
      for (final id in [
        StandardSuites.linkP23, // known, but over a DiffieHellman
        StandardSuites.onionC1, // another layer
        const SuiteId(0x0102), // unknown
      ]) {
        expect(
          () => registry.linkWithKem(id),
          throwsA(isA<UnknownCryptoIdException>()),
          reason: '$id',
        );
      }
    });

    test('the conformance run covers the KEM suite 0xFF02', () async {
      final covered = await _conformanceRun(registry);
      expect(covered, contains(fakeKemLinkSuiteId));
      expect(covered, {for (final row in registry.suiteRows) row.id});
    });
  });

  // The fake algorithms pass the same port contracts as the real adapters
  // (spec §8.3 "Liskov"): the contracts assume no particular length.
  final fakes = FakeAlgorithmsProvider(StandardCryptoProvider());
  diffieHellmanContract('fake DH', () => fakes.diffieHellman(fakeDhId));
  aeadContract('fake AEAD', () => fakes.aead(fakeAeadId));
  kdfContract('fake KDF', () => fakes.kdf(fakeKdfId));
  kemContract(
    'fake KEM',
    () => fakes.kem(fakeKemId),
    invalidPublicKeys: {
      'above the modulus': (valid) =>
          Uint8List(valid.length)..fillRange(0, valid.length, 0xff),
    },
    degeneratePublicKeys: {'zero element': (valid) => Uint8List(valid.length)},
    degenerateCiphertexts: {
      'zero element': (valid) => Uint8List(valid.length),
      'one': (valid) => Uint8List(valid.length)..last = 1,
    },
  );
}
