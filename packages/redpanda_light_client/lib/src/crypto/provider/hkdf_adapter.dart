import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' as c;

import '../api/api.dart';

/// HKDF (RFC 5869) with extract and expand as separate steps over HMAC from
/// `package:cryptography`; [hash] is the hash of that HMAC.
///
/// `expand(extract(salt, ikm), info, n)` equals the library's one-shot
/// `Hkdf(hmac: ..., outputLength: n).deriveKey(...)`.
///
/// Every method copies its arguments before it suspends, so a caller may
/// reuse its buffers.
abstract base class HkdfAdapter implements Kdf {
  HkdfAdapter(this._hmac, this._hash, this.hashLength, this._name);

  final c.Hmac _hmac;
  final c.HashAlgorithm _hash;

  /// For error messages.
  final String _name;

  @override
  final int hashLength;

  @override
  Future<Uint8List> extract(List<int> salt, List<int> ikm) async {
    // RFC 5869 §2.2: PRK = HMAC(salt, IKM). An empty salt stands for
    // HashLen zero bytes; HMAC pads the key with zeros to the block size, so
    // the empty key gives the same PRK.
    final mac = await _hmac.calculateMac(
      Uint8List.fromList(ikm),
      secretKey: c.SecretKey(Uint8List.fromList(salt)),
    );
    return Uint8List.fromList(mac.bytes);
  }

  @override
  Future<Uint8List> expand(List<int> prk, List<int> info, int length) async {
    if (length < 0 || length > 255 * hashLength) {
      throw ArgumentError.value(
        length,
        'length',
        '$_name expands to at most ${255 * hashLength} bytes',
      );
    }
    // RFC 5869 §2.3: T(i) = HMAC(PRK, T(i-1) ‖ info ‖ i), OKM = T(1) ‖ T(2)…
    final key = c.SecretKey(Uint8List.fromList(prk));
    final ownInfo = Uint8List.fromList(info);
    final out = Uint8List(length);
    var previous = const <int>[];
    var offset = 0;
    for (var counter = 1; offset < length; counter++) {
      final mac = await _hmac.calculateMac([
        ...previous,
        ...ownInfo,
        counter,
      ], secretKey: key);
      previous = mac.bytes;
      final take = length - offset < hashLength ? length - offset : hashLength;
      out.setRange(offset, offset + take, previous);
      offset += take;
    }
    return out;
  }

  @override
  Future<Uint8List> hash(List<int> data) async {
    final hash = await _hash.hash(Uint8List.fromList(data));
    return Uint8List.fromList(hash.bytes);
  }
}
