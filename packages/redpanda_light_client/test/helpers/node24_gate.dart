/// Watches the crypto calls of a client under test and can abort at any of
/// them.
library;

import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/api/api.dart';

final class Gate {
  int count = 0;
  int _at = 0;
  bool _after = false;
  void Function()? _abort;
  bool aborted = false;

  /// The secrets handed out: KEM shared secrets and expanded keys.
  final List<Uint8List> secrets = [];

  /// Key and nonce of every frame sealed.
  final List<String> sealed = [];

  void reset() {
    count = 0;
    secrets.clear();
    sealed.clear();
  }

  void abortAt(int at, void Function() abort, {required bool after}) {
    _at = at;
    _after = after;
    _abort = abort;
  }

  void _fire() {
    aborted = true;
    _abort?.call();
  }

  /// A synchronous call.
  void point() {
    if (++count == _at) _fire();
  }

  /// An asynchronous call: aborts when it starts or when its result is there.
  Future<T> run<T>(Future<T> Function() call) {
    final mine = ++count == _at;
    if (mine && !_after) _fire();
    final result = call();
    if (!mine || !_after) return result;
    return result.then((value) {
      _fire();
      return value;
    });
  }
}

final class GatedProvider implements CryptoProvider {
  GatedProvider(this._inner, this._gate);

  final CryptoProvider _inner;
  final Gate _gate;

  @override
  Aead aead(AlgId id) => _Aead(_inner.aead(id), _gate);
  @override
  Kdf kdf(AlgId id) => _Kdf(_inner.kdf(id), _gate);
  @override
  Kem kem(AlgId id) => _Kem(_inner.kem(id), _gate);
  @override
  Verifier verifier(AlgId id) => _Verifier(_inner.verifier(id), _gate);
  @override
  Signer signer(AlgId id) => _inner.signer(id);
  @override
  DiffieHellman diffieHellman(AlgId id) => _inner.diffieHellman(id);
  @override
  Digest digest(AlgId id) => _inner.digest(id);
  @override
  RandomSource get random => _inner.random;
}

final class _Aead implements Aead {
  _Aead(this._inner, this._gate);

  final Aead _inner;
  final Gate _gate;

  @override
  AlgId get id => _inner.id;
  @override
  int get keyLength => _inner.keyLength;
  @override
  int get nonceLength => _inner.nonceLength;
  @override
  int get tagLength => _inner.tagLength;

  @override
  Future<Uint8List> seal(
    List<int> key,
    List<int> nonce,
    List<int> plaintext,
    List<int> aad,
  ) {
    _gate.sealed.add('$key $nonce');
    return _gate.run(() => _inner.seal(key, nonce, plaintext, aad));
  }

  @override
  Future<Uint8List> open(
    List<int> key,
    List<int> nonce,
    List<int> ciphertextWithTag,
    List<int> aad,
  ) => _gate.run(() => _inner.open(key, nonce, ciphertextWithTag, aad));
}

final class _Kdf implements Kdf {
  _Kdf(this._inner, this._gate);

  final Kdf _inner;
  final Gate _gate;

  @override
  AlgId get id => _inner.id;
  @override
  int get hashLength => _inner.hashLength;
  @override
  Future<Uint8List> extract(List<int> salt, List<int> ikm) =>
      _gate.run(() => _inner.extract(salt, ikm));
  @override
  Future<Uint8List> expand(List<int> prk, List<int> info, int length) =>
      _gate.run(() async {
        final out = await _inner.expand(prk, info, length);
        _gate.secrets.add(out);
        return out;
      });
  @override
  Future<Uint8List> hash(List<int> data) => _gate.run(() => _inner.hash(data));
}

final class _Kem implements Kem {
  _Kem(this._inner, this._gate);

  final Kem _inner;
  final Gate _gate;

  @override
  AlgId get id => _inner.id;
  @override
  int get publicKeyLength => _inner.publicKeyLength;
  @override
  int get privateKeyLength => _inner.privateKeyLength;
  @override
  int get seedLength => _inner.seedLength;
  @override
  int get ciphertextLength => _inner.ciphertextLength;
  @override
  int get sharedSecretLength => _inner.sharedSecretLength;
  @override
  PublicKey publicKeyFromBytes(List<int> bytes) =>
      _inner.publicKeyFromBytes(bytes);
  @override
  PrivateKey privateKeyFromBytes(List<int> bytes) =>
      _inner.privateKeyFromBytes(bytes);
  @override
  Future<CryptoKeyPair> generateKeyPair() => _gate.run(_inner.generateKeyPair);
  @override
  Future<CryptoKeyPair> deriveKeyPair(List<int> seed, String label) =>
      _inner.deriveKeyPair(seed, label);
  @override
  Future<Encapsulation> encapsulate(PublicKey publicKey) =>
      _inner.encapsulate(publicKey);
  @override
  Future<Uint8List> decapsulate(PrivateKey privateKey, List<int> ciphertext) =>
      _gate.run(() async {
        final secret = await _inner.decapsulate(privateKey, ciphertext);
        _gate.secrets.add(secret);
        return secret;
      });
}

final class _Verifier implements Verifier {
  _Verifier(this._inner, this._gate);

  final Verifier _inner;
  final Gate _gate;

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
  ) => _gate.run(() => _inner.verify(publicKey, message, signature));
}
