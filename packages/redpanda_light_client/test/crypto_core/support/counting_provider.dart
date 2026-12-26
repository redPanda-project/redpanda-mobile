/// A [CryptoProvider] whose verifiers count their signature verifications and
/// can be held back, for the tests of the bundle and policy verification.
library;

import 'dart:async';

import 'package:redpanda_light_client/src/crypto/api/api.dart';

final class CountingProvider implements CryptoProvider {
  CountingProvider(this._inner, {this.fake});

  final CryptoProvider _inner;

  /// Replaces the signature algorithms of [_inner] for which it answers.
  final (Signer, Verifier)? Function(AlgId id)? fake;

  /// The algorithms of the signatures verified so far.
  final List<AlgId> verified = [];

  /// While set, a verification that starts now answers only after it.
  Completer<void>? gate;

  /// Called when a verification starts.
  void Function()? onVerify;

  @override
  Signer signer(AlgId id) => fake?.call(id)?.$1 ?? _inner.signer(id);

  @override
  Verifier verifier(AlgId id) =>
      _CountingVerifier(this, fake?.call(id)?.$2 ?? _inner.verifier(id));

  @override
  RandomSource get random => _inner.random;

  @override
  DiffieHellman diffieHellman(AlgId id) => _inner.diffieHellman(id);

  @override
  Aead aead(AlgId id) => _inner.aead(id);

  @override
  Kdf kdf(AlgId id) => _inner.kdf(id);

  @override
  Digest digest(AlgId id) => _inner.digest(id);

  @override
  Kem kem(AlgId id) => _inner.kem(id);
}

final class _CountingVerifier implements Verifier {
  _CountingVerifier(this._provider, this._inner);

  final CountingProvider _provider;
  final Verifier _inner;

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
  ) async {
    _provider.verified.add(id);
    _provider.onVerify?.call();
    final gate = _provider.gate;
    if (gate != null) await gate.future;
    return _inner.verify(publicKey, message, signature);
  }
}
