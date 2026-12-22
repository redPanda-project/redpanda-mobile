import '../api/api.dart';
import 'aes256_gcm_adapter.dart';
import 'chacha20_poly1305_adapter.dart';
import 'ed25519_adapter.dart';
import 'hkdf_sha256_adapter.dart';
import 'hkdf_sha512_adapter.dart';
import 'ml_dsa87_adapter.dart';
import 'ml_kem1024_adapter.dart';
import 'ml_kem1024_x25519_adapter.dart';
import 'secure_random_source.dart';
import 'sha256_digest_adapter.dart';
import 'sha512_digest_adapter.dart';
import 'slh_dsa_sha2_256s_adapter.dart';
import 'x25519_raw_adapter.dart';

/// The [CryptoProvider] over `package:cryptography`, `package:crypto` and
/// `package:pqcrypto`: one adapter instance per algorithm.
final class StandardCryptoProvider implements CryptoProvider {
  /// [random] feeds key generation, encapsulation and hedged signing; defaults to the secure system source.
  factory StandardCryptoProvider({RandomSource? random}) =>
      StandardCryptoProvider._(random ?? SecureRandomSource());

  StandardCryptoProvider._(this.random)
    : _x25519 = X25519RawAdapter(random),
      _ed25519 = Ed25519Adapter(random),
      _mlDsa87 = MlDsa87Adapter(random),
      _slhDsa = SlhDsaSha2256sAdapter(random),
      _mlKem1024 = MlKem1024Adapter(random),
      _mlKem1024X25519 = MlKem1024X25519Adapter(random);

  @override
  final RandomSource random;

  final X25519RawAdapter _x25519;
  final Ed25519Adapter _ed25519;
  final MlDsa87Adapter _mlDsa87;
  final SlhDsaSha2256sAdapter _slhDsa;
  final MlKem1024Adapter _mlKem1024;
  final MlKem1024X25519Adapter _mlKem1024X25519;
  final Aes256GcmAdapter _aes256Gcm = Aes256GcmAdapter();
  final ChaCha20Poly1305Adapter _chaCha20Poly1305 = ChaCha20Poly1305Adapter();
  final HkdfSha256Adapter _hkdfSha256 = HkdfSha256Adapter();
  final HkdfSha512Adapter _hkdfSha512 = HkdfSha512Adapter();
  final Sha256DigestAdapter _sha256 = const Sha256DigestAdapter();
  final Sha512DigestAdapter _sha512 = const Sha512DigestAdapter();

  @override
  DiffieHellman diffieHellman(AlgId id) =>
      id == X25519RawAdapter.algId ? _x25519 : _unknown(id, 'Diffie-Hellman');

  @override
  Signer signer(AlgId id) {
    if (id == Ed25519Adapter.algId) return _ed25519;
    if (id == MlDsa87Adapter.algId) return _mlDsa87;
    if (id == SlhDsaSha2256sAdapter.algId) return _slhDsa;
    return _unknown(id, 'signature');
  }

  @override
  Verifier verifier(AlgId id) {
    if (id == Ed25519Adapter.algId) return _ed25519;
    if (id == MlDsa87Adapter.algId) return _mlDsa87;
    if (id == SlhDsaSha2256sAdapter.algId) return _slhDsa;
    return _unknown(id, 'signature');
  }

  @override
  Aead aead(AlgId id) {
    if (id == Aes256GcmAdapter.algId) return _aes256Gcm;
    if (id == ChaCha20Poly1305Adapter.algId) return _chaCha20Poly1305;
    return _unknown(id, 'AEAD');
  }

  @override
  Kdf kdf(AlgId id) {
    if (id == HkdfSha256Adapter.algId) return _hkdfSha256;
    if (id == HkdfSha512Adapter.algId) return _hkdfSha512;
    return _unknown(id, 'KDF');
  }

  @override
  Digest digest(AlgId id) {
    if (id == Sha256DigestAdapter.algId) return _sha256;
    if (id == Sha512DigestAdapter.algId) return _sha512;
    return _unknown(id, 'hash');
  }

  @override
  Kem kem(AlgId id) {
    if (id == MlKem1024Adapter.algId) return _mlKem1024;
    if (id == MlKem1024X25519Adapter.algId) return _mlKem1024X25519;
    return _unknown(id, 'KEM');
  }

  static Never _unknown(AlgId id, String role) =>
      throw UnknownCryptoIdException('no $role algorithm with id $id');
}
