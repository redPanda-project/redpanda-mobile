import '../api/api.dart';

/// The roles the transport layer uses. A LINK suite has exactly one key
/// agreement: a raw [DiffieHellman] (protocol 23) or a [Kem] (protocol 24).
/// [usesKem] tells which; reading the other one throws a [StateError].
final class LinkSuite {
  final SuiteId id;
  final Aead aead;
  final Kdf kdf;
  final DiffieHellman? _dh;
  final Kem? _kem;

  /// A suite over a raw Diffie-Hellman.
  const LinkSuite({
    required this.id,
    required DiffieHellman this._dh,
    required this.aead,
    required this.kdf,
  }) : _kem = null;

  /// A suite over a KEM.
  const LinkSuite.overKem({
    required this.id,
    required Kem this._kem,
    required this.aead,
    required this.kdf,
  }) : _dh = null;

  /// Whether the key agreement is [kem] rather than [dh].
  bool get usesKem => _kem != null;

  /// The raw Diffie-Hellman; not available if [usesKem].
  DiffieHellman get dh =>
      _dh ??
      (throw StateError('LINK suite $id uses a KEM, not a DiffieHellman'));

  /// The KEM; available only if [usesKem]. For a suite id from the peer, get
  /// the suite from `SuiteRegistry.linkWithKem`, which never ends in this
  /// [StateError].
  Kem get kem =>
      _kem ??
      (throw StateError('LINK suite $id uses a DiffieHellman, not a KEM'));
}

/// The roles the garlic/onion layer uses, plus its fixed packet size.
final class OnionSuite {
  final SuiteId id;
  final DiffieHellman dh;
  final Aead aead;
  final Kdf kdf;

  /// Size of one onion packet in bytes.
  final int cellSize;

  const OnionSuite({
    required this.id,
    required this.dh,
    required this.aead,
    required this.kdf,
    required this.cellSize,
  });
}

/// The roles the end-to-end layer (1:1 ratchet, groups) uses.
final class E2eSuite {
  final SuiteId id;
  final DiffieHellman dh;
  final Aead aead;
  final Kdf kdf;

  const E2eSuite({
    required this.id,
    required this.dh,
    required this.aead,
    required this.kdf,
  });
}

/// One signature algorithm: its signing and verifying half. Java:
/// `im.redpanda.crypto.suite.SignatureSet.Member`; unlike that type it also
/// carries the raw signature scheme.
final class SignatureScheme {
  final AlgId id;
  final Signer signer;
  final Verifier verifier;

  /// Throws [ArgumentError] unless [signer] and [verifier] are both of the
  /// algorithm [id] and declare the same public key and signature lengths.
  SignatureScheme({
    required this.id,
    required this.signer,
    required this.verifier,
  }) {
    if (signer.id != id || verifier.id != id) {
      throw ArgumentError(
        'signature scheme $id has a signer of ${signer.id} and a verifier '
        'of ${verifier.id}',
      );
    }
    if (signer.publicKeyLength != verifier.publicKeyLength ||
        signer.signatureLength != verifier.signatureLength) {
      throw ArgumentError(
        'signer and verifier of $id declare different lengths',
      );
    }
  }

  int get publicKeyLength => signer.publicKeyLength;
  int get privateKeyLength => signer.privateKeyLength;
  int get signatureLength => signer.signatureLength;
}
