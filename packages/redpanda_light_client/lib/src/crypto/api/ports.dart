import 'dart:convert';
import 'dart:typed_data';

import 'ids.dart';
import 'keys.dart';

/// Raw Diffie-Hellman key agreement (MS-CA spec §8).
abstract interface class DiffieHellman {
  AlgId get id;

  int get publicKeyLength;
  int get privateKeyLength;
  int get sharedSecretLength;

  /// Wraps wire or persisted bytes as a public key of this algorithm.
  /// Throws [ArgumentError] unless [bytes] is [publicKeyLength] long.
  ///
  /// The error is thrown **synchronously**, not through a future. Call
  /// this only inside an `async` function (where it becomes the function's
  /// future error) or inside the same `try`/`catch` as the operation that
  /// uses the key. In a non-`async` function that returns a future, the
  /// throw would escape the caller's `.catchError`/`await` handling.
  PublicKey publicKeyFromBytes(List<int> bytes);

  /// Wraps persisted bytes as a private key of this algorithm.
  /// Throws [ArgumentError] unless [bytes] is [privateKeyLength] long —
  /// synchronously, see [publicKeyFromBytes].
  PrivateKey privateKeyFromBytes(List<int> bytes);

  /// A fresh random key pair.
  Future<CryptoKeyPair> generateKeyPair();

  /// The key pair determined by [seed].
  ///
  /// [label] selects the per-algorithm seed expansion. Only `''` is defined
  /// so far: the seed is used as the private key directly. Any other label
  /// and a seed of the wrong length throw [ArgumentError].
  Future<CryptoKeyPair> deriveKeyPair(List<int> seed, String label);

  /// The shared secret ([sharedSecretLength] bytes) between [privateKey] and
  /// [peerPublicKey]. Throws [ArgumentError] for keys of another algorithm.
  Future<Uint8List> agree(PrivateKey privateKey, PublicKey peerPublicKey);
}

/// The signing half of a signature algorithm.
abstract interface class Signer {
  AlgId get id;

  int get publicKeyLength;
  int get privateKeyLength;
  int get signatureLength;

  /// Wraps persisted bytes as a private key of this algorithm.
  /// Throws [ArgumentError] unless [bytes] is [privateKeyLength] long —
  /// synchronously: call it only inside an `async` function or inside the
  /// same `try`/`catch` as [sign], see [DiffieHellman.publicKeyFromBytes].
  PrivateKey privateKeyFromBytes(List<int> bytes);

  /// A fresh random key pair.
  Future<CryptoKeyPair> generateKeyPair();

  /// The key pair determined by [seed]; see [DiffieHellman.deriveKeyPair] for
  /// [label].
  Future<CryptoKeyPair> deriveKeyPair(List<int> seed, String label);

  /// Signs [message]; the result is [signatureLength] bytes. Throws
  /// [ArgumentError] for a key of another algorithm.
  Future<Uint8List> sign(PrivateKey privateKey, List<int> message);
}

/// The verifying half of a signature algorithm.
abstract interface class Verifier {
  AlgId get id;

  int get publicKeyLength;
  int get signatureLength;

  /// Wraps wire bytes as a public key of this algorithm **without** a length
  /// check: [verify] answers `false` for a malformed key, so that untrusted
  /// input never throws on the receive path.
  PublicKey publicKeyFromBytes(List<int> bytes);

  /// Whether [bytes] can be a public key of this algorithm, for a receiver
  /// that refuses a bad key before it keeps it: the length, and for Ed25519
  /// the point rule of the node (canonical, on the curve, not of small order).
  bool isValidPublicKey(List<int> bytes);

  /// True iff [signature] is a valid signature of [message] under
  /// [publicKey]. Returns `false` for any malformed input (wrong lengths,
  /// key of another algorithm) instead of throwing. A `false` can also stem
  /// from a shortage of resources inside an algorithm: do not record it as
  /// lasting proof that a signature is invalid.
  Future<bool> verify(
    PublicKey publicKey,
    List<int> message,
    List<int> signature,
  );
}

/// Thrown by [Aead.open] when the tag does not verify (tampered ciphertext,
/// wrong key, nonce or AAD) or the input is shorter than the tag.
class AeadAuthenticationException implements Exception {
  final String message;

  AeadAuthenticationException(this.message);

  @override
  String toString() => 'AeadAuthenticationException: $message';
}

/// Authenticated encryption with associated data.
///
/// Callers leave the arguments of [seal] and [open] unchanged until the
/// future completes. A key or nonce of another length than [keyLength] or
/// [nonceLength] is an error of the caller, not of the peer: an adapter
/// answers with an [ArgumentError] through the future, except where it keeps
/// the behaviour of protocol 23 (AES-256-GCM).
abstract interface class Aead {
  AlgId get id;

  int get keyLength;
  int get nonceLength;
  int get tagLength;

  /// Encrypts [plaintext]; returns `ciphertext ‖ tag`
  /// (`plaintext.length + tagLength` bytes).
  Future<Uint8List> seal(
    List<int> key,
    List<int> nonce,
    List<int> plaintext,
    List<int> aad,
  );

  /// Decrypts `ciphertext ‖ tag`. Throws [AeadAuthenticationException] if the
  /// tag does not verify or the input is shorter than [tagLength].
  Future<Uint8List> open(
    List<int> key,
    List<int> nonce,
    List<int> ciphertextWithTag,
    List<int> aad,
  );
}

/// Extract-and-expand key derivation (RFC 5869 shape) plus the suite's hash.
///
/// Callers leave the arguments unchanged until the future completes: an
/// adapter may read them after it has suspended.
abstract interface class Kdf {
  AlgId get id;

  /// Output length of [hash] and [extract].
  int get hashLength;

  /// Extract: a pseudorandom key of [hashLength] bytes from [ikm] and
  /// [salt]. An empty salt means [hashLength] zero bytes (RFC 5869 §2.2).
  ///
  /// **Argument order:** salt first, then the input key material, as in
  /// RFC 5869 (`HKDF-Extract(salt, IKM)`). Both are byte lists, so a swap
  /// compiles and derives a different key. Callers that do not keep the PRK
  /// should use [KdfDerive.derive], whose parameters are named.
  Future<Uint8List> extract(List<int> salt, List<int> ikm);

  /// Expand: [length] bytes from [prk] bound to [info]. Throws
  /// [ArgumentError] for a length above `255 * hashLength`.
  Future<Uint8List> expand(List<int> prk, List<int> info, int length);

  /// The suite's hash of [data].
  Future<Uint8List> hash(List<int> data);
}

/// Convenience over [Kdf] for the callers that never keep the PRK.
extension KdfDerive on Kdf {
  /// Extract-then-expand: `expand(extract(salt, ikm), info, length)`.
  Future<Uint8List> derive({
    required List<int> ikm,
    required List<int> salt,
    required List<int> info,
    required int length,
  }) async {
    // Copied before the first await: a caller may reuse its buffer.
    final ownInfo = Uint8List.fromList(info);
    return expand(await extract(salt, ikm), ownInfo, length);
  }
}

/// Encodes a protocol info/label string as bytes, one byte per char
/// (Latin-1; the protocol strings are plain ASCII).
Uint8List latin1Bytes(String text) => latin1.encode(text);

/// Result of [Kem.encapsulate]: what goes on the wire and the secret that
/// stays local.
final class Encapsulation {
  final Uint8List ciphertext;
  final Uint8List sharedSecret;

  const Encapsulation({required this.ciphertext, required this.sharedSecret});
}

/// Thrown by a [Kem] for input the peer controls: a public key it cannot
/// use, or a ciphertext it rejects.
class KemException implements Exception {
  final String message;

  /// What the algorithm library threw, where the adapter caught it. It may
  /// hold the rejected value (`ArgumentError.invalidValue`), so log this
  /// exception and not [cause].
  final Object? cause;

  KemException(this.message, {this.cause});

  /// Names [cause] by its type and, for an argument or state error, its
  /// message where that is a text of the library. Never the whole cause or a
  /// message of another type: an error may print the value it rejected, and
  /// that value may be key material.
  @override
  String toString() {
    final cause = this.cause;
    if (cause == null) return 'KemException: $message';
    final detail = switch (cause) {
      // `ArgumentError.message` is dynamic: `ArgumentError(bytes)`.
      ArgumentError(:final String message) => ': $message',
      StateError(:final message) => ': $message',
      _ => '',
    };
    return 'KemException: $message, caused by ${cause.runtimeType}$detail';
  }
}

/// Key encapsulation (MS-CA spec §8).
///
/// **Errors.** Everything the peer determines ends as a [KemException], never
/// as an [Error]: a public key of the wrong length, invalidly encoded, of
/// another algorithm or degenerate, and a ciphertext of the wrong length or
/// one the algorithm rejects. The caller's own arguments — a seed or private
/// key of the wrong length, an unsupported label, a private key of another
/// algorithm — are [ArgumentError]s, as with [DiffieHellman].
///
/// A ciphertext that was modified or made for another key never yields the
/// sender's shared secret: [decapsulate] either throws or (implicit
/// rejection) returns an unrelated secret.
abstract interface class Kem {
  AlgId get id;

  int get publicKeyLength;
  int get privateKeyLength;

  /// Length of the seed [deriveKeyPair] takes.
  int get seedLength;
  int get ciphertextLength;
  int get sharedSecretLength;

  /// Wraps wire bytes as a public key of this algorithm. Throws
  /// [KemException] for bytes that are no public key encoding of this
  /// algorithm; a degenerate key may also be rejected only by [encapsulate].
  ///
  /// The exception is thrown **synchronously**, see
  /// [DiffieHellman.publicKeyFromBytes].
  PublicKey publicKeyFromBytes(List<int> bytes);

  /// Wraps persisted bytes as a private key of this algorithm.
  /// Throws [ArgumentError] unless [bytes] is [privateKeyLength] long —
  /// synchronously, see [DiffieHellman.publicKeyFromBytes].
  PrivateKey privateKeyFromBytes(List<int> bytes);

  /// A fresh random key pair.
  Future<CryptoKeyPair> generateKeyPair();

  /// The key pair determined by [seed]; see [DiffieHellman.deriveKeyPair] for
  /// [label].
  Future<CryptoKeyPair> deriveKeyPair(List<int> seed, String label);

  /// A fresh shared secret encapsulated to [publicKey]. Throws
  /// [KemException] for a key of another algorithm, a malformed or a
  /// degenerate one.
  Future<Encapsulation> encapsulate(PublicKey publicKey);

  /// The shared secret inside [ciphertext]. Throws [KemException] for a
  /// ciphertext of the wrong length or a rejected one, and [ArgumentError]
  /// for a private key of another algorithm.
  Future<Uint8List> decapsulate(PrivateKey privateKey, List<int> ciphertext);
}

/// Source of cryptographically secure random bytes.
///
/// Synchronous because today's callers draw nonces and ids in synchronous
/// code. Replaceable in tests; the order and sizes of the draws are part of
/// the behaviour that seeded replay vectors pin.
abstract interface class RandomSource {
  /// [count] random bytes. Every draw is a new, modifiable list that belongs
  /// to the caller, who may overwrite it: an implementation neither hands it
  /// out again nor relies on its content afterwards.
  Uint8List bytes(int count);
}

/// A synchronous hash, for the call sites that hash inside synchronous
/// functions and factories (node ids, participant ids). [Kdf.hash] is the
/// asynchronous counterpart and returns the same bytes.
abstract interface class Digest {
  AlgId get id;

  /// Output length in bytes.
  int get length;

  Uint8List hash(List<int> data);
}

/// Looks up the port instance for an algorithm id. Implemented in
/// `provider/`; every method throws [UnknownCryptoIdException] for an id the
/// provider does not implement in that role.
abstract interface class CryptoProvider {
  DiffieHellman diffieHellman(AlgId id);
  Signer signer(AlgId id);
  Verifier verifier(AlgId id);
  Aead aead(AlgId id);
  Kdf kdf(AlgId id);
  Digest digest(AlgId id);
  Kem kem(AlgId id);
  RandomSource get random;
}
