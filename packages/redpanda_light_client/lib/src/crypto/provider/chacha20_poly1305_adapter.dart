import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' as c;

import '../api/api.dart';
import 'key_checks.dart';

/// ChaCha20-Poly1305 (RFC 8439 §2.8) over `package:cryptography`: 32-byte
/// key, 12-byte nonce, 16-byte tag appended to the ciphertext.
///
/// Key and nonce lengths are checked here ([ArgumentError] through the
/// returned future): the library would accept shorter ones.
///
/// The library reads its inputs after it has suspended, so [seal] and [open]
/// hand it copies taken before that: a nonce counted up or a key wiped while
/// the future is pending has no effect on it.
final class ChaCha20Poly1305Adapter implements Aead {
  ChaCha20Poly1305Adapter();

  static const AlgId algId = AlgId(0x0302);

  final c.Chacha20 _cipher = c.Chacha20.poly1305Aead();

  @override
  AlgId get id => algId;

  @override
  int get keyLength => 32;

  @override
  int get nonceLength => 12;

  @override
  int get tagLength => 16;

  void _checkKeyAndNonce(List<int> key, List<int> nonce) {
    checkLength(key, keyLength, 'ChaCha20-Poly1305 key');
    checkLength(nonce, nonceLength, 'ChaCha20-Poly1305 nonce');
  }

  @override
  Future<Uint8List> seal(
    List<int> key,
    List<int> nonce,
    List<int> plaintext,
    List<int> aad,
  ) async {
    _checkKeyAndNonce(key, nonce);
    final box = await _cipher.encrypt(
      Uint8List.fromList(plaintext),
      secretKey: c.SecretKey(Uint8List.fromList(key)),
      nonce: Uint8List.fromList(nonce),
      aad: Uint8List.fromList(aad),
    );
    final out = Uint8List(box.cipherText.length + box.mac.bytes.length);
    out.setRange(0, box.cipherText.length, box.cipherText);
    out.setRange(box.cipherText.length, out.length, box.mac.bytes);
    return out;
  }

  @override
  Future<Uint8List> open(
    List<int> key,
    List<int> nonce,
    List<int> ciphertextWithTag,
    List<int> aad,
  ) async {
    _checkKeyAndNonce(key, nonce);
    if (ciphertextWithTag.length < tagLength) {
      throw AeadAuthenticationException(
        'ciphertext too short for the Poly1305 tag: '
        '${ciphertextWithTag.length} bytes',
      );
    }
    final end = ciphertextWithTag.length - tagLength;
    try {
      final plaintext = await _cipher.decrypt(
        c.SecretBox(
          ciphertextWithTag.sublist(0, end),
          nonce: Uint8List.fromList(nonce),
          mac: c.Mac(ciphertextWithTag.sublist(end)),
        ),
        secretKey: c.SecretKey(Uint8List.fromList(key)),
        aad: Uint8List.fromList(aad),
      );
      return Uint8List.fromList(plaintext);
    } on c.SecretBoxAuthenticationError {
      throw AeadAuthenticationException('Poly1305 authentication failed');
    }
  }
}
