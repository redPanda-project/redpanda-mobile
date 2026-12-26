/// A [CryptoRoot] whose LINK, ONION and E2E suites and whose signature
/// scheme are distinguishable (T189 / MS-CA phase 1).
///
/// `CryptoRoot.standard` resolves L-P23, O-C1 and E-C1 against the same three
/// adapter instances, so code that reaches for the wrong layer's suite
/// passes every byte-level test. Here each layer gets adapters of its own:
/// the registry rows of the three standard suite ids name test-only
/// algorithm ids, one set per layer, and the provider answers each of them
/// with a wrapper around the real algorithm that records every use under the
/// layer's name. Bytes, lengths and random draws are those of the standard
/// root.
///
/// No production code is involved beyond the public constructors of
/// `SuiteRegistry` and `CryptoRoot.fromRegistry`.
library;

import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/provider/standard_crypto_provider.dart';
import 'package:redpanda_light_client/src/crypto/suite/registry_rows.dart';
import 'package:redpanda_light_client/src/crypto/suite/standard_suites.dart';
import 'package:redpanda_light_client/src/crypto/suite/suite_registry.dart';

/// Name under which uses of the signature scheme are recorded.
const String signaturesLayer = 'signatures';

/// Names of the three suite layers as they appear in [LayerRecorder.uses].
const String linkLayer = 'link';
const String onionLayer = 'onion';
const String e2eLayer = 'e2e';

/// Test-only algorithm ids: `0xFE` + layer (1 link, 2 onion, 3 e2e) + role
/// (1 dh, 2 aead, 3 kdf).
AlgId _dhId(Layer layer) => AlgId(0xFE00 | (layer.code << 4) | 1);
AlgId _aeadId(Layer layer) => AlgId(0xFE00 | (layer.code << 4) | 2);
AlgId _kdfId(Layer layer) => AlgId(0xFE00 | (layer.code << 4) | 3);

/// The recorded uses, in call order, as `layer.port.member` — for example
/// `link.dh.agree`, `onion.aead.nonceLength`, `signatures.signer.sign`.
final class LayerRecorder {
  final List<String> uses = [];

  void clear() => uses.clear();

  /// The layers whose ports ran an **operation** (key generation, agreement,
  /// sealing, signing, …; everything but a length getter or a `…FromBytes`
  /// wrap).
  Set<String> get operatingLayers => {
    for (final use in uses)
      if (!_isLengthOrWrap(use)) use.split('.').first,
  };

  /// The layers any member was used of, length getters included.
  Set<String> get touchedLayers => {
    for (final use in uses) use.split('.').first,
  };

  /// The distinct uses of [layer], without the layer prefix
  /// (`dh.generateKeyPair`).
  Set<String> usesOf(String layer) => {
    for (final use in uses)
      if (use.startsWith('$layer.')) use.substring(layer.length + 1),
  };

  static bool _isLengthOrWrap(String use) =>
      use.endsWith('Length') || use.endsWith('FromBytes');
}

/// Builds the root described in the library doc. [random] replaces the
/// secure source; uses are recorded into [recorder].
CryptoRoot layerRecordingRoot(LayerRecorder recorder, {RandomSource? random}) {
  final provider = _LayerRecordingProvider(
    StandardCryptoProvider(random: random),
    recorder,
  );
  AlgorithmRow standardRow(AlgId id) =>
      StandardSuites.algorithms.singleWhere((row) => row.id == id);
  final dhRow = standardRow(StandardSuites.x25519Raw);
  final aeadRow = standardRow(StandardSuites.aes256Gcm);
  final kdfRow = standardRow(StandardSuites.hkdfSha256);
  final root = CryptoRoot.fromRegistry(
    SuiteRegistry(
      provider: provider,
      algorithms: [
        // No hash row: CryptoRoot asks the provider for its digest directly.
        standardRow(StandardSuites.ed25519),
        for (final layer in Layer.values) ...[
          AlgorithmRow(
            id: _dhId(layer),
            name: '${dhRow.name} (${layer.name})',
            role: AlgorithmRole.dh,
            publicKeyLength: dhRow.publicKeyLength,
            privateKeyLength: dhRow.privateKeyLength,
            sharedSecretLength: dhRow.sharedSecretLength,
          ),
          AlgorithmRow(
            id: _aeadId(layer),
            name: '${aeadRow.name} (${layer.name})',
            role: AlgorithmRole.aead,
            keyLength: aeadRow.keyLength,
            nonceLength: aeadRow.nonceLength,
            tagLength: aeadRow.tagLength,
          ),
          AlgorithmRow(
            id: _kdfId(layer),
            name: '${kdfRow.name} (${layer.name})',
            role: AlgorithmRole.kdf,
            hashLength: kdfRow.hashLength,
          ),
        ],
      ],
      suites: [
        for (final row in StandardSuites.suites)
          SuiteRow(
            id: row.id,
            name: row.name,
            layer: row.layer,
            keyAgreement: _dhId(row.layer),
            aead: _aeadId(row.layer),
            kdf: _kdfId(row.layer),
            cellSize: row.cellSize,
          ),
      ],
      signatureSchemes: StandardSuites.signatureSchemes,
    ),
  );
  // Wiring reads the signature lengths to compare both halves of a scheme.
  // The record starts with the first use of the finished root.
  recorder.clear();
  return root;
}

final class _LayerRecordingProvider implements CryptoProvider {
  _LayerRecordingProvider(this._inner, this._recorder);

  final CryptoProvider _inner;
  final LayerRecorder _recorder;

  void Function(String) _log(String prefix) =>
      (member) => _recorder.uses.add('$prefix.$member');

  @override
  RandomSource get random => _inner.random;

  @override
  DiffieHellman diffieHellman(AlgId id) {
    for (final layer in Layer.values) {
      if (id == _dhId(layer)) {
        return _RecordingDh(
          _inner.diffieHellman(StandardSuites.x25519Raw),
          _log('${layer.name}.dh'),
        );
      }
    }
    throw UnknownCryptoIdException('no per-layer DH for $id');
  }

  @override
  Aead aead(AlgId id) {
    for (final layer in Layer.values) {
      if (id == _aeadId(layer)) {
        return _RecordingAead(
          _inner.aead(StandardSuites.aes256Gcm),
          _log('${layer.name}.aead'),
        );
      }
    }
    throw UnknownCryptoIdException('no per-layer AEAD for $id');
  }

  @override
  Kdf kdf(AlgId id) {
    for (final layer in Layer.values) {
      if (id == _kdfId(layer)) {
        return _RecordingKdf(
          _inner.kdf(StandardSuites.hkdfSha256),
          _log('${layer.name}.kdf'),
        );
      }
    }
    throw UnknownCryptoIdException('no per-layer KDF for $id');
  }

  @override
  Signer signer(AlgId id) =>
      _RecordingSigner(_inner.signer(id), _log('$signaturesLayer.signer'));

  @override
  Verifier verifier(AlgId id) => _RecordingVerifier(
    _inner.verifier(id),
    _log('$signaturesLayer.verifier'),
  );

  @override
  Digest digest(AlgId id) => _inner.digest(id);

  // No layer has a KEM suite, so there is nothing to record.
  @override
  Kem kem(AlgId id) => _inner.kem(id);
}

final class _RecordingDh implements DiffieHellman {
  _RecordingDh(this._inner, this._log);

  final DiffieHellman _inner;
  final void Function(String) _log;

  @override
  AlgId get id => _inner.id;

  @override
  int get publicKeyLength {
    _log('publicKeyLength');
    return _inner.publicKeyLength;
  }

  @override
  int get privateKeyLength {
    _log('privateKeyLength');
    return _inner.privateKeyLength;
  }

  @override
  int get sharedSecretLength {
    _log('sharedSecretLength');
    return _inner.sharedSecretLength;
  }

  @override
  PublicKey publicKeyFromBytes(List<int> bytes) {
    _log('publicKeyFromBytes');
    return _inner.publicKeyFromBytes(bytes);
  }

  @override
  PrivateKey privateKeyFromBytes(List<int> bytes) {
    _log('privateKeyFromBytes');
    return _inner.privateKeyFromBytes(bytes);
  }

  @override
  Future<CryptoKeyPair> generateKeyPair() {
    _log('generateKeyPair');
    return _inner.generateKeyPair();
  }

  @override
  Future<CryptoKeyPair> deriveKeyPair(List<int> seed, String label) {
    _log('deriveKeyPair');
    return _inner.deriveKeyPair(seed, label);
  }

  @override
  Future<Uint8List> agree(PrivateKey privateKey, PublicKey peerPublicKey) {
    _log('agree');
    return _inner.agree(privateKey, peerPublicKey);
  }
}

final class _RecordingAead implements Aead {
  _RecordingAead(this._inner, this._log);

  final Aead _inner;
  final void Function(String) _log;

  @override
  AlgId get id => _inner.id;

  @override
  int get keyLength {
    _log('keyLength');
    return _inner.keyLength;
  }

  @override
  int get nonceLength {
    _log('nonceLength');
    return _inner.nonceLength;
  }

  @override
  int get tagLength {
    _log('tagLength');
    return _inner.tagLength;
  }

  @override
  Future<Uint8List> seal(
    List<int> key,
    List<int> nonce,
    List<int> plaintext,
    List<int> aad,
  ) {
    _log('seal');
    return _inner.seal(key, nonce, plaintext, aad);
  }

  @override
  Future<Uint8List> open(
    List<int> key,
    List<int> nonce,
    List<int> ciphertextWithTag,
    List<int> aad,
  ) {
    _log('open');
    return _inner.open(key, nonce, ciphertextWithTag, aad);
  }
}

final class _RecordingKdf implements Kdf {
  _RecordingKdf(this._inner, this._log);

  final Kdf _inner;
  final void Function(String) _log;

  @override
  AlgId get id => _inner.id;

  @override
  int get hashLength {
    _log('hashLength');
    return _inner.hashLength;
  }

  @override
  Future<Uint8List> extract(List<int> salt, List<int> ikm) {
    _log('extract');
    return _inner.extract(salt, ikm);
  }

  @override
  Future<Uint8List> expand(List<int> prk, List<int> info, int length) {
    _log('expand');
    return _inner.expand(prk, info, length);
  }

  @override
  Future<Uint8List> hash(List<int> data) {
    _log('hash');
    return _inner.hash(data);
  }
}

final class _RecordingSigner implements Signer {
  _RecordingSigner(this._inner, this._log);

  final Signer _inner;
  final void Function(String) _log;

  @override
  AlgId get id => _inner.id;

  @override
  int get publicKeyLength {
    _log('publicKeyLength');
    return _inner.publicKeyLength;
  }

  @override
  int get privateKeyLength {
    _log('privateKeyLength');
    return _inner.privateKeyLength;
  }

  @override
  int get signatureLength {
    _log('signatureLength');
    return _inner.signatureLength;
  }

  @override
  PrivateKey privateKeyFromBytes(List<int> bytes) {
    _log('privateKeyFromBytes');
    return _inner.privateKeyFromBytes(bytes);
  }

  @override
  Future<CryptoKeyPair> generateKeyPair() {
    _log('generateKeyPair');
    return _inner.generateKeyPair();
  }

  @override
  Future<CryptoKeyPair> deriveKeyPair(List<int> seed, String label) {
    _log('deriveKeyPair');
    return _inner.deriveKeyPair(seed, label);
  }

  @override
  Future<Uint8List> sign(PrivateKey privateKey, List<int> message) {
    _log('sign');
    return _inner.sign(privateKey, message);
  }
}

final class _RecordingVerifier implements Verifier {
  _RecordingVerifier(this._inner, this._log);

  final Verifier _inner;
  final void Function(String) _log;

  @override
  AlgId get id => _inner.id;

  @override
  int get publicKeyLength {
    _log('publicKeyLength');
    return _inner.publicKeyLength;
  }

  @override
  int get signatureLength {
    _log('signatureLength');
    return _inner.signatureLength;
  }

  @override
  PublicKey publicKeyFromBytes(List<int> bytes) {
    _log('publicKeyFromBytes');
    return _inner.publicKeyFromBytes(bytes);
  }

  @override
  bool isValidPublicKey(List<int> bytes) {
    _log('isValidPublicKey');
    return _inner.isValidPublicKey(bytes);
  }

  @override
  Future<bool> verify(
    PublicKey publicKey,
    List<int> message,
    List<int> signature,
  ) {
    _log('verify');
    return _inner.verify(publicKey, message, signature);
  }
}
