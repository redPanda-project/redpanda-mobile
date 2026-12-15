/// Registry mirror, `SuiteRegistry` and the conformance run over **every**
/// registered row, including the fake suite `0xFF01` that only this test
/// wires in (MS-CA spec §8.2 and acceptance criterion 1, as far as phase 1
/// goes: DH agree + KDF + AEAD round trip per suite row, sign/verify per
/// signature row).
library;

import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/provider/standard_crypto_provider.dart';
import 'package:redpanda_light_client/src/crypto/suite/suite.dart';
import 'package:test/test.dart';

import 'port_contracts.dart';
import 'support/fake_algorithms.dart';
import 'support/hex.dart';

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
  signatureSets: StandardSuites.signatureSets,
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
          await _suiteRoundTrip(suite.dh, suite.aead, suite.kdf);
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
  for (final row in registry.signatureSetRows) {
    final schemes = registry.signatureSet(row.name);
    expect(schemes.map((s) => s.id), row.algorithms);
    for (final scheme in schemes) {
      expect(registry.signatureScheme(scheme.id), same(scheme));
      await _signatureRoundTrip(scheme);
    }
  }
  return covered;
}

void main() {
  final unknownId = throwsA(isA<UnknownCryptoIdError>());

  group('StandardSuites (registry mirror)', () {
    test('suite rows: L-P23, O-C1, E-C1 with today\'s algorithms', () {
      expect(StandardSuites.suites.map((r) => r.toJson()), [
        {
          'id': 0x0100,
          'name': 'L-P23',
          'layer': 'link',
          'keyAgreement': 0x0181,
          'aead': 0x0301,
          'kdf': 0x0401,
        },
        {
          'id': 0x0201,
          'name': 'O-C1',
          'layer': 'onion',
          'keyAgreement': 0x0181,
          'aead': 0x0301,
          'kdf': 0x0401,
          'cellSize': 2048,
        },
        {
          'id': 0x0301,
          'name': 'E-C1',
          'layer': 'e2e',
          'keyAgreement': 0x0181,
          'aead': 0x0301,
          'kdf': 0x0401,
        },
      ]);
    });

    test('algorithm rows: raw X25519, Ed25519, AES-256-GCM, HKDF-SHA-256 '
        'with their sizes', () {
      expect(StandardSuites.algorithms.map((r) => r.toJson()), [
        {
          'id': 0x0181,
          'name': 'X25519 Diffie-Hellman (raw)',
          'role': 'dh',
          'publicKeyLength': 32,
          'privateKeyLength': 32,
          'sharedSecretLength': 32,
        },
        {
          'id': 0x0201,
          'name': 'Ed25519',
          'role': 'sig',
          'publicKeyLength': 32,
          'privateKeyLength': 32,
          'signatureLength': 64,
        },
        {
          'id': 0x0301,
          'name': 'AES-256-GCM',
          'role': 'aead',
          'keyLength': 32,
          'nonceLength': 12,
          'tagLength': 16,
        },
        {'id': 0x0401, 'name': 'HKDF-SHA-256', 'role': 'kdf', 'hashLength': 32},
      ]);
    });

    test('signature sets: S-C = [Ed25519]', () {
      expect(StandardSuites.signatureSets.map((r) => r.toJson()), [
        {
          'name': 'S-C',
          'algorithms': [0x0201],
        },
      ]);
    });

    test('every suite id carries its row\'s layer in the high byte', () {
      for (final row in StandardSuites.suites) {
        expect(row.id.layer, row.layer, reason: row.name);
        expect(row.id.isTestOnly, isFalse, reason: row.name);
      }
    });

    test('the sizes in the algorithm rows are the lengths the adapters '
        'declare', () {
      final provider = StandardCryptoProvider();
      for (final row in StandardSuites.algorithms) {
        final Map<String, Object> declared;
        switch (row.role) {
          case AlgorithmRole.dh:
            final dh = provider.diffieHellman(row.id);
            declared = {
              'publicKeyLength': dh.publicKeyLength,
              'privateKeyLength': dh.privateKeyLength,
              'sharedSecretLength': dh.sharedSecretLength,
            };
          case AlgorithmRole.sig:
            final signer = provider.signer(row.id);
            final verifier = provider.verifier(row.id);
            expect(verifier.publicKeyLength, signer.publicKeyLength);
            expect(verifier.signatureLength, signer.signatureLength);
            declared = {
              'publicKeyLength': signer.publicKeyLength,
              'privateKeyLength': signer.privateKeyLength,
              'signatureLength': signer.signatureLength,
            };
          case AlgorithmRole.aead:
            final aead = provider.aead(row.id);
            declared = {
              'keyLength': aead.keyLength,
              'nonceLength': aead.nonceLength,
              'tagLength': aead.tagLength,
            };
          case AlgorithmRole.kdf:
            final kdf = provider.kdf(row.id);
            expect(provider.digest(row.id).length, kdf.hashLength);
            declared = {'hashLength': kdf.hashLength};
        }
        final json = row.toJson()
          ..remove('id')
          ..remove('name')
          ..remove('role');
        expect(json, declared, reason: row.name);
      }
    });
  });

  group('SuiteRegistry.standard', () {
    final registry = SuiteRegistry.standard(StandardCryptoProvider());

    test('ships exactly one suite per layer', () {
      expect(registry.shipped(Layer.link), [const SuiteId(0x0100)]);
      expect(registry.shipped(Layer.onion), [const SuiteId(0x0201)]);
      expect(registry.shipped(Layer.e2e), [const SuiteId(0x0301)]);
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

    test('signature scheme and set lookup', () {
      final scheme = registry.signatureScheme(const AlgId(0x0201));
      expect(scheme.id, const AlgId(0x0201));
      expect(scheme.publicKeyLength, 32);
      expect(scheme.privateKeyLength, 32);
      expect(scheme.signatureLength, 64);
      expect(registry.signatureSet('S-C'), [same(scheme)]);
    });

    test('an unknown id, and an id of another layer, is a clear error', () {
      expect(() => registry.link(const SuiteId(0x0102)), unknownId);
      expect(() => registry.link(const SuiteId(0x0201)), unknownId);
      expect(() => registry.onion(const SuiteId(0x0100)), unknownId);
      expect(() => registry.e2e(const SuiteId(0x0201)), unknownId);
      expect(() => registry.link(fakeLinkSuiteId), unknownId);
      expect(() => registry.signatureScheme(const AlgId(0x0203)), unknownId);
      expect(() => registry.signatureScheme(const AlgId(0x0181)), unknownId);
      expect(() => registry.signatureSet('S-H'), unknownId);
      expect(
        () => registry.link(const SuiteId(0x0102)),
        throwsA(
          isA<UnknownCryptoIdError>().having(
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
      expect(registry.shipped(Layer.link), hasLength(1));
    });
  });

  group('SuiteRegistry construction rejects', () {
    final provider = StandardCryptoProvider();

    SuiteRegistry build({
      List<AlgorithmRow>? algorithms,
      List<SuiteRow>? suites,
      List<SignatureSetRow>? signatureSets,
      CryptoProvider? withProvider,
    }) => SuiteRegistry(
      provider: withProvider ?? provider,
      algorithms: algorithms ?? StandardSuites.algorithms,
      suites: suites ?? StandardSuites.suites,
      signatureSets: signatureSets ?? StandardSuites.signatureSets,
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

    test('a duplicate suite id, algorithm id or signature set name', () {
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
          signatureSets: [
            ...StandardSuites.signatureSets,
            ...StandardSuites.signatureSets,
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
        throwsA(anyOf(isArgumentError, isA<UnknownCryptoIdError>())),
      );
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

    test('a row naming an algorithm without a row, of another role, or '
        'missing in the provider', () {
      expect(
        () => build(suites: [row(0x0102, Layer.link, aead: 0x0302)]),
        unknownId,
      );
      expect(
        () => build(suites: [row(0x0102, Layer.link, keyAgreement: 0x0201)]),
        unknownId,
      );
      expect(
        () => build(suites: [row(0x0102, Layer.link, kdf: 0x0301)]),
        unknownId,
      );
      expect(
        () => build(
          signatureSets: const [
            SignatureSetRow(name: 'S-X', algorithms: [AlgId(0x0181)]),
          ],
        ),
        unknownId,
      );
      // The fake rows are consistent, but the standard provider has no
      // adapter for them: fails at construction, not at first use.
      expect(
        () => SuiteRegistry.withTestSuites(
          provider: provider,
          algorithms: [...StandardSuites.algorithms, ..._fakeAlgorithmRows],
          suites: [_fakeSuiteRow],
          signatureSets: StandardSuites.signatureSets,
        ),
        unknownId,
      );
    });
  });

  group('conformance over every registry row', () {
    test('standard registry: every suite and signature row', () async {
      final registry = SuiteRegistry.standard(StandardCryptoProvider());
      final covered = await _conformanceRun(registry);
      expect(covered, {for (final row in registry.suiteRows) row.id});
      expect(covered, hasLength(3));
    });

    test('with the fake suite 0xFF01 registered from test wiring', () async {
      final registry = _registryWithFakeSuite();
      expect(registry.shipped(Layer.link), [
        const SuiteId(0x0100),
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
      expect(covered, hasLength(4));
    });
  });

  // The fake algorithms pass the same port contracts as the real adapters
  // (spec §8.3 "Liskov"): the contracts assume no particular length.
  final fakes = FakeAlgorithmsProvider(StandardCryptoProvider());
  diffieHellmanContract('fake DH', () => fakes.diffieHellman(fakeDhId));
  aeadContract('fake AEAD', () => fakes.aead(fakeAeadId));
  kdfContract('fake KDF', () => fakes.kdf(fakeKdfId));
}
