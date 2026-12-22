import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' as c;
import 'package:pqcrypto/pqcrypto.dart' as pq;

import '../api/api.dart';
import 'key_checks.dart';
import 'ml_kem1024_adapter.dart';

/// The named hybrid KEM RP-MLKEM1024-X25519, AlgId `0x0120` (MS-CA spec
/// §2.4): ML-KEM-1024 and raw X25519, combined with SHA3-256. One adapter
/// that uses its building blocks internally, not a combiner over two ports.
///
/// ```text
/// seed 32 | ek 1600 = ek_M ‖ ek_X | ct 1600 = ct_M ‖ ct_X | ss 32
/// e = SHAKE256(seed, 96);  d = e[0:32], z = e[32:64], sk_X = e[64:96]
/// ss = SHA3-256(ss_M ‖ ss_X ‖ ct_M ‖ ct_X ‖ ek_M ‖ ek_X ‖ Label)
/// ```
///
/// The private key is the seed and nothing else. Encapsulation draws `m` and
/// then the ephemeral X25519 key `sk_E`, 32 bytes each. An all-zero X25519
/// output (a point of small order, in any encoding) is rejected on both
/// sides.
final class MlKem1024X25519Adapter implements Kem {
  MlKem1024X25519Adapter(this._random);

  static const AlgId algId = AlgId(0x0120);

  static const int _seedLength = 32;
  static const int _expandedSeedLength = 96;
  static const int _x25519Length = 32;
  static const int _publicKeyLength = mlKem1024PublicKeyLength + _x25519Length;
  static const int _ciphertextLength =
      mlKem1024CiphertextLength + _x25519Length;
  static final Uint8List _label = ascii.encode('rp-MLKEM1024-X25519-UG-v1');
  static const String _name = 'RP-MLKEM1024-X25519';

  final RandomSource _random;
  final c.X25519 _x25519 = c.X25519();

  @override
  AlgId get id => algId;

  @override
  int get publicKeyLength => _publicKeyLength;

  @override
  int get privateKeyLength => _seedLength;

  @override
  int get seedLength => _seedLength;

  @override
  int get ciphertextLength => _ciphertextLength;

  @override
  int get sharedSecretLength => 32;

  @override
  PublicKey publicKeyFromBytes(List<int> bytes) {
    mlKem1024CheckPublicKey(bytes, _publicKeyLength, _name);
    return PublicKey(algId, Uint8List.fromList(bytes));
  }

  @override
  PrivateKey privateKeyFromBytes(List<int> bytes) {
    checkLength(bytes, _seedLength, '$_name private key');
    return PrivateKey(algId, Uint8List.fromList(bytes));
  }

  @override
  Future<CryptoKeyPair> generateKeyPair() async {
    final seed = drawExactly(_random, _seedLength);
    try {
      return await deriveKeyPair(seed, '');
    } finally {
      wipe(seed);
    }
  }

  @override
  Future<CryptoKeyPair> deriveKeyPair(List<int> seed, String label) async {
    checkDeriveArguments(seed, label, _seedLength, '$_name seed');
    // The caller may overwrite its seed while this future is pending.
    final own = Uint8List.fromList(seed);
    try {
      final keys = await _expand(own);
      wipe(keys.decapsulationKey);
      wipe(keys.x25519Seed);
      return CryptoKeyPair(
        privateKey: PrivateKey(algId, Uint8List.fromList(own)),
        publicKey: PublicKey(
          algId,
          _concat([keys.encapsulationKey, keys.x25519PublicKey]),
        ),
      );
    } finally {
      wipe(own);
    }
  }

  @override
  Future<Encapsulation> encapsulate(PublicKey publicKey) async {
    if (publicKey.alg != algId) {
      throw KemException('not an $_name public key: ${publicKey.alg}');
    }
    final ek = publicKey.bytes;
    mlKem1024CheckPublicKey(ek, _publicKeyLength, _name);
    final ekM = Uint8List.fromList(ek.sublist(0, mlKem1024PublicKeyLength));
    final ekX = Uint8List.fromList(ek.sublist(mlKem1024PublicKeyLength));

    // Draw order: m, then sk_E.
    final ml = mlKem1024Encapsulate(ekM, _random);
    Uint8List? ephemeralSeed;
    Uint8List? ssX;
    try {
      ephemeralSeed = drawExactly(_random, _x25519Length);
      final ephemeral = await _x25519.newKeyPairFromSeed(ephemeralSeed);
      final ctX = Uint8List.fromList(
        (await ephemeral.extractPublicKey()).bytes,
      );
      ssX = await _sharedSecret(ephemeral, ekX);
      return Encapsulation(
        ciphertext: _concat([ml.ciphertext, ctX]),
        sharedSecret: _combine(
          ml.sharedSecret,
          ssX,
          ml.ciphertext,
          ctX,
          ekM,
          ekX,
        ),
      );
    } finally {
      if (ephemeralSeed != null) wipe(ephemeralSeed);
      wipe(ml.sharedSecret);
      if (ssX != null) wipe(ssX);
    }
  }

  @override
  Future<Uint8List> decapsulate(
    PrivateKey privateKey,
    List<int> ciphertext,
  ) async {
    checkAlg(privateKey.alg, algId, 'private key');
    checkLength(privateKey.bytes, _seedLength, '$_name private key');
    if (ciphertext.length != _ciphertextLength) {
      throw KemException(
        '$_name ciphertext must be $_ciphertextLength bytes, '
        'got ${ciphertext.length}',
      );
    }
    final ct = Uint8List.fromList(ciphertext);
    final ctM = ct.sublist(0, mlKem1024CiphertextLength);
    final ctX = ct.sublist(mlKem1024CiphertextLength);

    final keys = await _expand(privateKey.bytes);
    Uint8List? ssM;
    Uint8List? ssX;
    try {
      ssM = mlKem1024Decapsulate(keys.decapsulationKey, ctM);
      final own = await _x25519.newKeyPairFromSeed(keys.x25519Seed);
      ssX = await _sharedSecret(own, ctX);
      return _combine(
        ssM,
        ssX,
        ctM,
        ctX,
        keys.encapsulationKey,
        keys.x25519PublicKey,
      );
    } finally {
      wipe(keys.decapsulationKey);
      wipe(keys.x25519Seed);
      if (ssM != null) wipe(ssM);
      if (ssX != null) wipe(ssX);
    }
  }

  /// Both key pairs of the 32-byte [seed].
  Future<
    ({
      Uint8List encapsulationKey,
      Uint8List decapsulationKey,
      Uint8List x25519Seed,
      Uint8List x25519PublicKey,
    })
  >
  _expand(List<int> seed) async {
    final input = Uint8List.fromList(seed);
    final e = pq.shake256(input, _expandedSeedLength);
    final mlKemSeed = e.sublist(0, mlKem1024SeedLength);
    final x25519Seed = e.sublist(mlKem1024SeedLength);
    wipe(input);
    wipe(e);
    Uint8List? decapsulationKey;
    var expanded = false;
    try {
      final ml = mlKem1024KeyPair(mlKemSeed);
      decapsulationKey = ml.decapsulationKey;
      final x = await _x25519.newKeyPairFromSeed(x25519Seed);
      final x25519PublicKey = Uint8List.fromList(
        (await x.extractPublicKey()).bytes,
      );
      expanded = true;
      return (
        encapsulationKey: ml.encapsulationKey,
        decapsulationKey: ml.decapsulationKey,
        x25519Seed: x25519Seed,
        x25519PublicKey: x25519PublicKey,
      );
    } finally {
      wipe(mlKemSeed);
      // On success the caller owns, and wipes, these two.
      if (!expanded) {
        wipe(x25519Seed);
        if (decapsulationKey != null) wipe(decapsulationKey);
      }
    }
  }

  /// X25519 of the own [keyPair] and the peer's 32-byte [peer]. Throws
  /// [KemException] for an all-zero result: the library returns it for a
  /// point of small order, and the secret would then rest on ML-KEM alone.
  Future<Uint8List> _sharedSecret(
    c.SimpleKeyPair keyPair,
    Uint8List peer,
  ) async {
    final Uint8List shared;
    try {
      final secret = await _x25519.sharedSecretKey(
        keyPair: keyPair,
        remotePublicKey: c.SimplePublicKey(peer, type: c.KeyPairType.x25519),
      );
      shared = Uint8List.fromList(await secret.extractBytes());
    } catch (e, stackTrace) {
      // Both keys have the right length: the safeguard that keeps an Error
      // of the library from the caller. The cause stays with it.
      Error.throwWithStackTrace(
        KemException('$_name: X25519 failed (${e.runtimeType})', cause: e),
        stackTrace,
      );
    }
    // No early exit over the secret bytes.
    var bits = 0;
    for (final byte in shared) {
      bits |= byte;
    }
    if (shared.length != _x25519Length || bits == 0) {
      throw KemException('$_name: degenerate X25519 key (all-zero secret)');
    }
    return shared;
  }

  static Uint8List _combine(
    Uint8List ssM,
    Uint8List ssX,
    Uint8List ctM,
    Uint8List ctX,
    Uint8List ekM,
    Uint8List ekX,
  ) {
    final input = _concat([ssM, ssX, ctM, ctX, ekM, ekX, _label]);
    final ss = pq.sha3256(input);
    wipe(input);
    return ss;
  }

  static Uint8List _concat(List<Uint8List> parts) {
    final out = Uint8List(parts.fold(0, (sum, part) => sum + part.length));
    var offset = 0;
    for (final part in parts) {
      out.setAll(offset, part);
      offset += part.length;
    }
    return out;
  }
}
