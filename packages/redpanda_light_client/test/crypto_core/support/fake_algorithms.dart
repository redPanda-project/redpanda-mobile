/// Test-only algorithms behind the fake suite `0xFF01` (MS-CA spec §8.2).
///
/// They are **not secure**. Their purpose is to differ from today's
/// algorithms in every declared length, so that the conformance run proves
/// that a new registry row and new adapters need no change outside test
/// wiring, and that nothing assumes 32-byte keys, 12-byte nonces or 16-byte
/// tags.
library;

import 'dart:typed_data';

import 'package:crypto/crypto.dart' as pc;
import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/suite/suite.dart';

/// Ids in the test-only range.
const AlgId fakeDhId = AlgId(0xFF81);
const AlgId fakeAeadId = AlgId(0xFF31);
const AlgId fakeKdfId = AlgId(0xFF41);
const AlgId fakeKemId = AlgId(0xFF91);
const SuiteId fakeLinkSuiteId = SuiteId(0xFF01);
const SuiteId fakeKemLinkSuiteId = SuiteId(0xFF02);

Uint8List _encode(BigInt value, int length) {
  final out = Uint8List(length);
  var v = value;
  for (var i = length - 1; i >= 0; i--) {
    out[i] = (v & BigInt.from(0xff)).toInt();
    v >>= 8;
  }
  return out;
}

BigInt _decode(List<int> bytes) {
  var v = BigInt.zero;
  for (final b in bytes) {
    v = (v << 8) | BigInt.from(b & 0xff);
  }
  return v;
}

/// Finite-field Diffie-Hellman modulo the Mersenne prime 2^127 − 1 with
/// 16-byte keys and secrets.
final class FakeDiffieHellman implements DiffieHellman {
  FakeDiffieHellman(this._random);

  final RandomSource _random;
  static final BigInt _p = (BigInt.one << 127) - BigInt.one;
  static final BigInt _g = BigInt.from(3);

  @override
  AlgId get id => fakeDhId;

  @override
  int get publicKeyLength => 16;

  @override
  int get privateKeyLength => 16;

  @override
  int get sharedSecretLength => 16;

  @override
  PublicKey publicKeyFromBytes(List<int> bytes) {
    if (bytes.length != publicKeyLength) throw ArgumentError('public key');
    return PublicKey(id, Uint8List.fromList(bytes));
  }

  @override
  PrivateKey privateKeyFromBytes(List<int> bytes) {
    if (bytes.length != privateKeyLength) throw ArgumentError('private key');
    return PrivateKey(id, Uint8List.fromList(bytes));
  }

  @override
  Future<CryptoKeyPair> generateKeyPair() =>
      deriveKeyPair(_random.bytes(privateKeyLength), '');

  @override
  Future<CryptoKeyPair> deriveKeyPair(List<int> seed, String label) async {
    if (label.isNotEmpty) throw ArgumentError.value(label, 'label');
    final privateKey = privateKeyFromBytes(seed);
    final public = _g.modPow(_decode(seed), _p);
    return CryptoKeyPair(
      privateKey: privateKey,
      publicKey: PublicKey(id, _encode(public, publicKeyLength)),
    );
  }

  @override
  Future<Uint8List> agree(
    PrivateKey privateKey,
    PublicKey peerPublicKey,
  ) async {
    if (privateKey.alg != id || peerPublicKey.alg != id) {
      throw ArgumentError('key of another algorithm');
    }
    final shared = _decode(
      peerPublicKey.bytes,
    ).modPow(_decode(privateKey.bytes), _p);
    return _encode(shared, sharedSecretLength);
  }
}

/// A hash-based stream cipher with an 8-byte tag: 24-byte key, 8-byte
/// nonce.
final class FakeAead implements Aead {
  @override
  AlgId get id => fakeAeadId;

  @override
  int get keyLength => 24;

  @override
  int get nonceLength => 8;

  @override
  int get tagLength => 8;

  void _check(List<int> key, List<int> nonce) {
    if (key.length != keyLength) throw ArgumentError('key length');
    if (nonce.length != nonceLength) throw ArgumentError('nonce length');
  }

  Uint8List _xor(List<int> key, List<int> nonce, List<int> input) {
    final out = Uint8List(input.length);
    for (var block = 0; block * 32 < input.length; block++) {
      final stream = pc.sha256.convert([
        ...key,
        ...nonce,
        block >> 8,
        block & 0xff,
      ]).bytes;
      for (var i = 0; i < 32 && block * 32 + i < input.length; i++) {
        out[block * 32 + i] = input[block * 32 + i] ^ stream[i];
      }
    }
    return out;
  }

  List<int> _tag(
    List<int> key,
    List<int> nonce,
    List<int> ciphertext,
    List<int> aad,
  ) => pc.Hmac(pc.sha256, key)
      .convert([
        ...nonce,
        aad.length >> 8,
        aad.length & 0xff,
        ...aad,
        ...ciphertext,
      ])
      .bytes
      .sublist(0, tagLength);

  @override
  Future<Uint8List> seal(
    List<int> key,
    List<int> nonce,
    List<int> plaintext,
    List<int> aad,
  ) async {
    _check(key, nonce);
    final ciphertext = _xor(key, nonce, plaintext);
    return Uint8List.fromList([
      ...ciphertext,
      ..._tag(key, nonce, ciphertext, aad),
    ]);
  }

  @override
  Future<Uint8List> open(
    List<int> key,
    List<int> nonce,
    List<int> ciphertextWithTag,
    List<int> aad,
  ) async {
    _check(key, nonce);
    if (ciphertextWithTag.length < tagLength) {
      throw AeadAuthenticationException('too short');
    }
    final split = ciphertextWithTag.length - tagLength;
    final ciphertext = ciphertextWithTag.sublist(0, split);
    final expected = _tag(key, nonce, ciphertext, aad);
    if (!constantTimeEquals(expected, ciphertextWithTag.sublist(split))) {
      throw AeadAuthenticationException('tag mismatch');
    }
    return _xor(key, nonce, ciphertext);
  }
}

/// HKDF-SHA-512 over `package:crypto` (64-byte hash).
final class FakeKdf implements Kdf {
  @override
  AlgId get id => fakeKdfId;

  @override
  int get hashLength => 64;

  @override
  Future<Uint8List> extract(List<int> salt, List<int> ikm) async =>
      Uint8List.fromList(pc.Hmac(pc.sha512, salt).convert(ikm).bytes);

  @override
  Future<Uint8List> expand(List<int> prk, List<int> info, int length) async {
    if (length < 0 || length > 255 * hashLength) {
      throw ArgumentError.value(length, 'length');
    }
    final hmac = pc.Hmac(pc.sha512, prk);
    final out = BytesBuilder();
    var previous = <int>[];
    for (var counter = 1; out.length < length; counter++) {
      previous = hmac.convert([...previous, ...info, counter]).bytes;
      out.add(previous);
    }
    return Uint8List.sublistView(out.toBytes(), 0, length);
  }

  @override
  Future<Uint8List> hash(List<int> data) async =>
      Uint8List.fromList(pc.sha512.convert(data).bytes);
}

/// A KEM over the group of [FakeDiffieHellman]: the ciphertext is an
/// ephemeral public key, the 24-byte secret is a hash of the DH result, the
/// ciphertext and the recipient key (implicit rejection). Elements 0, 1,
/// p − 1 and above are rejected.
final class FakeKem implements Kem {
  FakeKem(this._random) : _dh = FakeDiffieHellman(_random);

  final RandomSource _random;
  final FakeDiffieHellman _dh;

  @override
  AlgId get id => fakeKemId;

  @override
  int get publicKeyLength => 16;

  @override
  int get privateKeyLength => 16;

  @override
  int get seedLength => 16;

  @override
  int get ciphertextLength => 16;

  @override
  int get sharedSecretLength => 24;

  Uint8List _element(List<int> bytes, String what) {
    if (bytes.length != 16) throw KemException('$what length');
    final value = _decode(bytes);
    if (value <= BigInt.one || value >= FakeDiffieHellman._p - BigInt.one) {
      throw KemException('degenerate $what');
    }
    return Uint8List.fromList(bytes);
  }

  @override
  PublicKey publicKeyFromBytes(List<int> bytes) =>
      PublicKey(id, _element(bytes, 'public key'));

  @override
  PrivateKey privateKeyFromBytes(List<int> bytes) {
    if (bytes.length != privateKeyLength) throw ArgumentError('private key');
    return PrivateKey(id, Uint8List.fromList(bytes));
  }

  @override
  Future<CryptoKeyPair> generateKeyPair() =>
      deriveKeyPair(_random.bytes(seedLength), '');

  @override
  Future<CryptoKeyPair> deriveKeyPair(List<int> seed, String label) async {
    final pair = await _dh.deriveKeyPair(seed, label);
    return CryptoKeyPair(
      privateKey: PrivateKey(id, pair.privateKey.bytes),
      publicKey: PublicKey(id, pair.publicKey.bytes),
    );
  }

  Future<Uint8List> _secret(
    List<int> privateKey,
    List<int> peer,
    List<int> ciphertext,
    List<int> recipient,
  ) async {
    final shared = await _dh.agree(
      PrivateKey(fakeDhId, Uint8List.fromList(privateKey)),
      PublicKey(fakeDhId, Uint8List.fromList(peer)),
    );
    final digest = pc.sha256.convert([...shared, ...ciphertext, ...recipient]);
    return Uint8List.fromList(digest.bytes.sublist(0, sharedSecretLength));
  }

  @override
  Future<Encapsulation> encapsulate(PublicKey publicKey) async {
    if (publicKey.alg != id) throw KemException('key of another algorithm');
    final recipient = _element(publicKey.bytes, 'public key');
    final ephemeral = await generateKeyPair();
    final ciphertext = Uint8List.fromList(ephemeral.publicKey.bytes);
    return Encapsulation(
      ciphertext: ciphertext,
      sharedSecret: await _secret(
        ephemeral.privateKey.bytes,
        recipient,
        ciphertext,
        recipient,
      ),
    );
  }

  @override
  Future<Uint8List> decapsulate(
    PrivateKey privateKey,
    List<int> ciphertext,
  ) async {
    if (privateKey.alg != id) throw ArgumentError('key of another algorithm');
    final peer = _element(ciphertext, 'ciphertext');
    final own = await deriveKeyPair(privateKey.bytes, '');
    return _secret(privateKey.bytes, peer, peer, own.publicKey.bytes);
  }
}

/// A [CryptoProvider] that adds the fake algorithms to [_inner].
final class FakeAlgorithmsProvider implements CryptoProvider {
  FakeAlgorithmsProvider(this._inner)
    : _dh = FakeDiffieHellman(_inner.random),
      _kem = FakeKem(_inner.random);

  final CryptoProvider _inner;
  final FakeDiffieHellman _dh;
  final FakeAead _aead = FakeAead();
  final FakeKdf _kdf = FakeKdf();
  final FakeKem _kem;

  @override
  RandomSource get random => _inner.random;

  @override
  DiffieHellman diffieHellman(AlgId id) =>
      id == fakeDhId ? _dh : _inner.diffieHellman(id);

  @override
  Aead aead(AlgId id) => id == fakeAeadId ? _aead : _inner.aead(id);

  @override
  Kdf kdf(AlgId id) => id == fakeKdfId ? _kdf : _inner.kdf(id);

  @override
  Signer signer(AlgId id) => _inner.signer(id);

  @override
  Verifier verifier(AlgId id) => _inner.verifier(id);

  @override
  Digest digest(AlgId id) =>
      // The fake KDF's id is a hash too, for a registry with both rows.
      _inner.digest(id == fakeKdfId ? const AlgId(0x0501) : id);

  @override
  Kem kem(AlgId id) => id == fakeKemId ? _kem : _inner.kem(id);
}

/// A signature "algorithm" for tests of the signature sets, under any [id]:
/// the signature is a digest over key and message, the public key equals the
/// private key. No security whatsoever.
final class FakeSigner implements Signer, Verifier {
  FakeSigner(this.id);

  @override
  final AlgId id;

  @override
  int get publicKeyLength => 32;
  @override
  int get privateKeyLength => 32;
  @override
  int get signatureLength => 32;

  @override
  PublicKey publicKeyFromBytes(List<int> bytes) =>
      PublicKey(id, Uint8List.fromList(bytes));

  @override
  PrivateKey privateKeyFromBytes(List<int> bytes) =>
      PrivateKey(id, Uint8List.fromList(bytes));

  @override
  Future<CryptoKeyPair> generateKeyPair() =>
      deriveKeyPair(List<int>.filled(32, id.toBytes()[1]), '');

  @override
  Future<CryptoKeyPair> deriveKeyPair(List<int> seed, String label) async =>
      CryptoKeyPair(
        privateKey: privateKeyFromBytes(seed),
        publicKey: publicKeyFromBytes(seed),
      );

  Uint8List _signature(List<int> key, List<int> message) => Uint8List.fromList(
    pc.sha256.convert([...id.toBytes(), ...key, ...message]).bytes,
  );

  @override
  Future<Uint8List> sign(PrivateKey privateKey, List<int> message) async {
    if (privateKey.alg != id) throw ArgumentError('key of another algorithm');
    return _signature(privateKey.bytes, message);
  }

  @override
  bool isValidPublicKey(List<int> bytes) => bytes.length == publicKeyLength;

  @override
  Future<bool> verify(
    PublicKey publicKey,
    List<int> message,
    List<int> signature,
  ) async {
    return publicKey.alg == id &&
        constantTimeEquals(_signature(publicKey.bytes, message), signature);
  }
}

/// [FakeSigner] as the scheme of [id].
SignatureScheme fakeSignatureScheme(AlgId id) {
  final fake = FakeSigner(id);
  return SignatureScheme(id: id, signer: fake, verifier: fake);
}
