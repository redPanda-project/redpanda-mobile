import 'dart:typed_data';

import 'package:pqcrypto/pqcrypto.dart' as pq;

import '../api/api.dart';
import 'key_checks.dart';

/// ML-KEM-1024 (FIPS 203) over `package:pqcrypto`.
///
/// The private key is the 64-byte seed `d ‖ z` and nothing else: the expanded
/// decapsulation key is derived from it for every decapsulation. All
/// randomness comes from the injected [RandomSource] (64 bytes per key pair,
/// 32 bytes `m` per encapsulation); the library is never left to draw its
/// own.
final class MlKem1024Adapter implements Kem {
  MlKem1024Adapter(this._random);

  static const AlgId algId = AlgId(0x0103);

  final RandomSource _random;

  @override
  AlgId get id => algId;

  @override
  int get publicKeyLength => mlKem1024PublicKeyLength;

  @override
  int get privateKeyLength => mlKem1024SeedLength;

  @override
  int get seedLength => mlKem1024SeedLength;

  @override
  int get ciphertextLength => mlKem1024CiphertextLength;

  @override
  int get sharedSecretLength => 32;

  @override
  PublicKey publicKeyFromBytes(List<int> bytes) {
    mlKem1024CheckPublicKey(bytes, mlKem1024PublicKeyLength, 'ML-KEM-1024');
    return PublicKey(algId, Uint8List.fromList(bytes));
  }

  @override
  PrivateKey privateKeyFromBytes(List<int> bytes) {
    checkLength(bytes, mlKem1024SeedLength, 'ML-KEM-1024 private key');
    return PrivateKey(algId, Uint8List.fromList(bytes));
  }

  @override
  Future<CryptoKeyPair> generateKeyPair() async {
    final seed = drawExactly(_random, mlKem1024SeedLength);
    try {
      return await deriveKeyPair(seed, '');
    } finally {
      wipe(seed);
    }
  }

  @override
  Future<CryptoKeyPair> deriveKeyPair(List<int> seed, String label) async {
    checkDeriveArguments(seed, label, mlKem1024SeedLength, 'ML-KEM-1024 seed');
    final keys = mlKem1024KeyPair(seed);
    wipe(keys.decapsulationKey);
    return CryptoKeyPair(
      privateKey: PrivateKey(algId, Uint8List.fromList(seed)),
      publicKey: PublicKey(algId, keys.encapsulationKey),
    );
  }

  @override
  Future<Encapsulation> encapsulate(PublicKey publicKey) async {
    if (publicKey.alg != algId) {
      throw KemException('not an ML-KEM-1024 public key: ${publicKey.alg}');
    }
    final ek = publicKey.bytes;
    mlKem1024CheckPublicKey(ek, mlKem1024PublicKeyLength, 'ML-KEM-1024');
    return mlKem1024Encapsulate(ek, _random);
  }

  @override
  Future<Uint8List> decapsulate(
    PrivateKey privateKey,
    List<int> ciphertext,
  ) async {
    checkAlg(privateKey.alg, algId, 'private key');
    checkLength(
      privateKey.bytes,
      mlKem1024SeedLength,
      'ML-KEM-1024 private key',
    );
    if (ciphertext.length != mlKem1024CiphertextLength) {
      throw KemException(
        'ML-KEM-1024 ciphertext must be $mlKem1024CiphertextLength bytes, '
        'got ${ciphertext.length}',
      );
    }
    final keys = mlKem1024KeyPair(privateKey.bytes);
    try {
      return mlKem1024Decapsulate(keys.decapsulationKey, ciphertext);
    } finally {
      wipe(keys.decapsulationKey);
    }
  }
}

// The ML-KEM-1024 building blocks, shared with the hybrid adapter.

const int mlKem1024PublicKeyLength = 1568;
const int mlKem1024SeedLength = 64;
const int mlKem1024CiphertextLength = 1568;
const int _messageLength = 32;

/// The four polynomials of `ek`, 12 bits per coefficient; `rho` follows.
const int _encodedPolynomialsLength = 1536;
const int _q = 3329;

/// Overwrites a secret intermediate (best effort: the VM may hold copies).
void wipe(Uint8List secret) => secret.fillRange(0, secret.length, 0);

/// [count] bytes from [random]. A source that returns another length is a
/// local defect, and the library would treat a short seed differently.
Uint8List drawExactly(RandomSource random, int count) {
  final out = random.bytes(count);
  if (out.length != count) {
    throw StateError(
      'RandomSource returned ${out.length} bytes instead of $count',
    );
  }
  return out;
}

/// Checks a peer's public key: [length] bytes, of which the leading ML-KEM
/// encapsulation key passes the FIPS 203 §7.2 modulus check (every 12-bit
/// coefficient below q). Throws [KemException].
void mlKem1024CheckPublicKey(List<int> bytes, int length, String what) {
  if (bytes.length != length) {
    throw KemException(
      '$what public key must be $length bytes, got ${bytes.length}',
    );
  }
  for (var i = 0; i < _encodedPolynomialsLength; i += 3) {
    final middle = bytes[i + 1] & 0xff;
    final first = (bytes[i] & 0xff) | ((middle & 0x0f) << 8);
    final second = (middle >> 4) | ((bytes[i + 2] & 0xff) << 4);
    if (first >= _q || second >= _q) {
      throw KemException('$what public key fails the ML-KEM modulus check');
    }
  }
}

/// `ML-KEM.KeyGen_internal(d, z)` for the 64-byte seed `d ‖ z`.
({Uint8List encapsulationKey, Uint8List decapsulationKey}) mlKem1024KeyPair(
  List<int> seed,
) {
  // With 32 bytes the library would draw z itself.
  checkLength(seed, mlKem1024SeedLength, 'ML-KEM-1024 seed');
  final copy = Uint8List.fromList(seed);
  try {
    final (ek, dk) = pq.PqcKem.kyber1024.generateKeyPair(copy);
    return (encapsulationKey: ek, decapsulationKey: dk);
  } finally {
    wipe(copy);
  }
}

/// Encapsulates to the checked encapsulation key [ek] with `m` drawn from
/// [random].
Encapsulation mlKem1024Encapsulate(Uint8List ek, RandomSource random) {
  final m = drawExactly(random, _messageLength);
  try {
    final (ciphertext, sharedSecret) = pq.PqcKem.kyber1024.encapsulate(ek, m);
    return Encapsulation(ciphertext: ciphertext, sharedSecret: sharedSecret);
  } catch (e, stackTrace) {
    // The key passed its checks before: this is the safeguard that keeps an
    // Error of the library from the caller. The cause stays with it.
    Error.throwWithStackTrace(
      KemException(
        'ML-KEM-1024 encapsulation failed (${e.runtimeType})',
        cause: e,
      ),
      stackTrace,
    );
  } finally {
    wipe(m);
  }
}

/// Decapsulates the peer's [ciphertext] (of the right length) with the own
/// key [decapsulationKey].
Uint8List mlKem1024Decapsulate(
  Uint8List decapsulationKey,
  List<int> ciphertext,
) {
  final copy = Uint8List.fromList(ciphertext);
  try {
    return pq.PqcKem.kyber1024.decapsulate(decapsulationKey, copy);
  } catch (e, stackTrace) {
    // The same safeguard: the caller has checked the ciphertext's length.
    Error.throwWithStackTrace(
      KemException(
        'ML-KEM-1024 decapsulation failed (${e.runtimeType})',
        cause: e,
      ),
      stackTrace,
    );
  }
}
