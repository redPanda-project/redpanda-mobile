import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' as c;

import '../api/api.dart';

/// AES-256-GCM over `package:cryptography`: 32-byte key, 12-byte nonce,
/// 16-byte tag appended to the ciphertext.
///
/// [seal] and [open] copy their arguments before they suspend, so a caller
/// may reuse its buffers.
final class Aes256GcmAdapter implements Aead {
  Aes256GcmAdapter();

  static const AlgId algId = AlgId(0x0301);

  final c.AesGcm _aesGcm = c.AesGcm.with256bits();

  @override
  AlgId get id => algId;

  @override
  int get keyLength => 32;

  @override
  int get nonceLength => 12;

  @override
  int get tagLength => 16;

  @override
  Future<Uint8List> seal(
    List<int> key,
    List<int> nonce,
    List<int> plaintext,
    List<int> aad,
  ) async {
    final box = await _aesGcm.encrypt(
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
    if (ciphertextWithTag.length < tagLength) {
      throw AeadAuthenticationException(
        'ciphertext too short for GCM tag: ${ciphertextWithTag.length} bytes',
      );
    }
    final cipherText = ciphertextWithTag.sublist(
      0,
      ciphertextWithTag.length - tagLength,
    );
    final tag = ciphertextWithTag.sublist(ciphertextWithTag.length - tagLength);
    try {
      final plaintext = await _aesGcm.decrypt(
        c.SecretBox(
          cipherText,
          nonce: Uint8List.fromList(nonce),
          mac: c.Mac(tag),
        ),
        secretKey: c.SecretKey(Uint8List.fromList(key)),
        aad: Uint8List.fromList(aad),
      );
      return Uint8List.fromList(plaintext);
    } on c.SecretBoxAuthenticationError {
      throw AeadAuthenticationException('GCM authentication failed');
    }
  }
}
