import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' as c;

import '../api/api.dart';

/// HKDF-SHA-256 (RFC 5869) with extract and expand as separate steps over
/// HMAC-SHA-256 from `package:cryptography`; [hash] is SHA-256.
///
/// `expand(extract(salt, ikm), info, n)` equals the library's one-shot
/// `Hkdf(hmac: Hmac.sha256(), outputLength: n).deriveKey(...)`.
final class HkdfSha256Adapter implements Kdf {
  HkdfSha256Adapter();

  static const AlgId algId = AlgId(0x0401);
  static const int _hashLength = 32;

  final c.Hmac _hmac = c.Hmac.sha256();
  final c.Sha256 _sha256 = c.Sha256();

  @override
  AlgId get id => algId;

  @override
  int get hashLength => _hashLength;

  @override
  Future<Uint8List> extract(List<int> salt, List<int> ikm) async {
    // RFC 5869 §2.2: PRK = HMAC(salt, IKM). An empty salt stands for
    // HashLen zero bytes; HMAC pads the key with zeros to the block size, so
    // the empty key gives the same PRK.
    final mac = await _hmac.calculateMac(ikm, secretKey: c.SecretKey(salt));
    return Uint8List.fromList(mac.bytes);
  }

  @override
  Future<Uint8List> expand(List<int> prk, List<int> info, int length) async {
    if (length < 0 || length > 255 * _hashLength) {
      throw ArgumentError.value(
        length,
        'length',
        'HKDF-SHA-256 expands to at most ${255 * _hashLength} bytes',
      );
    }
    // RFC 5869 §2.3: T(i) = HMAC(PRK, T(i-1) ‖ info ‖ i), OKM = T(1) ‖ T(2)…
    final key = c.SecretKey(prk);
    final out = Uint8List(length);
    var previous = const <int>[];
    var offset = 0;
    for (var counter = 1; offset < length; counter++) {
      final mac = await _hmac.calculateMac([
        ...previous,
        ...info,
        counter,
      ], secretKey: key);
      previous = mac.bytes;
      final take = length - offset < _hashLength
          ? length - offset
          : _hashLength;
      out.setRange(offset, offset + take, previous);
      offset += take;
    }
    return out;
  }

  @override
  Future<Uint8List> hash(List<int> data) async {
    final hash = await _sha256.hash(data);
    return Uint8List.fromList(hash.bytes);
  }
}
