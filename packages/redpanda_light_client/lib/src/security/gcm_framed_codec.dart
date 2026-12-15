import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';

/// Protocol-v23 TCP stream encryption: framed AES-256-GCM with per-direction
/// keys and counter nonces (mirrors the backend `GcmFramedStreams`).
///
/// Frame format (each direction):
///
/// ```
/// [4 length][12 nonce][ciphertext + 16-byte GCM tag]
/// ```
///
/// - `length` = number of bytes after the length field (nonce + ciphertext
///   + tag), big-endian.
/// - `nonce` = unsigned 96-bit big-endian frame counter, starts at 0,
///   incremented per frame per direction; the receiver enforces the expected
///   counter value (replay/reorder protection).
/// - Any authentication failure or framing violation throws — the connection
///   must be dropped; a flipped bit never yields silently corrupted
///   plaintext.
///
/// A codec binds the AEAD of the LINK suite once, at construction, and uses
/// it for every frame; it does not read the isolate-global `crypto` again
/// (MS-CA round 1, 3-2). [deriveForInitiator] uses the AEAD and KDF it is
/// given (the LINK suite the caller captured, r1-review0304 F1) and reads
/// `crypto.link` only for a port it is not given. The static public
/// [nonceFromCounter] still reads the global on every call.
class GcmFramedCodec {
  /// Maximum plaintext bytes per frame; larger writes are split into
  /// multiple frames.
  static const int maxPlaintextPerFrame = 32 * 1024;

  int get _maxFramePayloadLength =>
      _aead.nonceLength + maxPlaintextPerFrame + _aead.tagLength;

  /// The AEAD of the LINK suite this codec was built with.
  final Aead _aead;

  final Uint8List _sendKey;
  final Uint8List _receiveKey;

  int _sendCounter = 0;
  int _receiveCounter = 0;

  /// Buffered inbound ciphertext of a not-yet-complete frame.
  final List<int> _inbound = [];

  GcmFramedCodec({required List<int> sendKey, required List<int> receiveKey})
    : this._bound(crypto.link.aead, sendKey, receiveKey);

  GcmFramedCodec._bound(this._aead, List<int> sendKey, List<int> receiveKey)
    : _sendKey = Uint8List.fromList(sendKey),
      _receiveKey = Uint8List.fromList(receiveKey) {
    final keyLength = _aead.keyLength;
    if (_sendKey.length != keyLength || _receiveKey.length != keyLength) {
      throw ArgumentError('GCM stream keys must be $keyLength bytes');
    }
  }

  /// Derives the per-direction session keys for a v23 connection.
  ///
  /// `clientKey = HKDF(shared, salt = min(verifyKeys), info = "tcp-client")`
  /// `serverKey = HKDF(shared, salt = max(verifyKeys), info = "tcp-server")`
  ///
  /// The "client" is the connection initiator. As a light client we always
  /// initiate, so our send key is the client key.
  ///
  /// [aead] and [kdf] are the ports of the LINK suite of the key exchange
  /// (the one the caller drew its ephemeral key with); each defaults to
  /// `crypto.link`'s, read once per call.
  static Future<GcmFramedCodec> deriveForInitiator({
    required List<int> sharedSecret,
    required List<int> ourVerifyKey,
    required List<int> theirVerifyKey,
    Aead? aead,
    Kdf? kdf,
  }) async {
    final ourIsMin = compareUnsigned(ourVerifyKey, theirVerifyKey) <= 0;
    final minKey = ourIsMin ? ourVerifyKey : theirVerifyKey;
    final maxKey = ourIsMin ? theirVerifyKey : ourVerifyKey;

    final linkAead = aead ?? crypto.link.aead;
    final linkKdf = kdf ?? crypto.link.kdf;
    final clientKey = await linkKdf.derive(
      ikm: sharedSecret,
      salt: minKey,
      info: latin1Bytes('tcp-client'),
      length: linkAead.keyLength,
    );
    final serverKey = await linkKdf.derive(
      ikm: sharedSecret,
      salt: maxKey,
      info: latin1Bytes('tcp-server'),
      length: linkAead.keyLength,
    );

    return GcmFramedCodec._bound(linkAead, clientKey, serverKey);
  }

  /// Encrypts [plaintext] into one or more wire frames.
  Future<Uint8List> encrypt(List<int> plaintext) async {
    final out = BytesBuilder();
    var offset = 0;
    // An empty write still produces one (empty) frame, like the backend.
    do {
      final end = (offset + maxPlaintextPerFrame) > plaintext.length
          ? plaintext.length
          : offset + maxPlaintextPerFrame;
      final chunk = plaintext.sublist(offset, end);
      offset = end;

      final nonce = _nonceFromCounter(_sendCounter++);
      final ciphertext = await _aead.seal(_sendKey, nonce, chunk, const []);

      final lengthField = ByteData(4)
        ..setUint32(0, nonce.length + ciphertext.length);
      out.add(lengthField.buffer.asUint8List());
      out.add(nonce);
      out.add(ciphertext);
    } while (offset < plaintext.length);
    return out.toBytes();
  }

  /// Buffers [data] and decrypts all complete frames, returning the
  /// concatenated plaintext (possibly empty while a frame is still partial).
  ///
  /// Throws [FormatException] on framing violations and
  /// [AeadAuthenticationException] on tag/counter failures — the caller must
  /// drop the connection.
  Future<Uint8List> decrypt(List<int> data) async {
    _inbound.addAll(data);
    final out = BytesBuilder();
    final aead = _aead;

    while (true) {
      if (_inbound.length < 4) break;
      final payloadLength = ByteData.sublistView(
        Uint8List.fromList(_inbound.sublist(0, 4)),
      ).getUint32(0);
      if (payloadLength < aead.nonceLength + aead.tagLength ||
          payloadLength > _maxFramePayloadLength) {
        throw FormatException('invalid GCM frame length: $payloadLength');
      }
      if (_inbound.length < 4 + payloadLength) break;

      final nonce = _inbound.sublist(4, 4 + aead.nonceLength);
      final ciphertext = _inbound.sublist(
        4 + aead.nonceLength,
        4 + payloadLength,
      );
      _inbound.removeRange(0, 4 + payloadLength);

      final expectedNonce = _nonceFromCounter(_receiveCounter);
      if (!constantTimeEquals(nonce, expectedNonce)) {
        throw AeadAuthenticationException(
          'unexpected GCM frame nonce (expected counter $_receiveCounter)',
        );
      }

      final plaintext = await aead.open(
        _receiveKey,
        nonce,
        ciphertext,
        const [],
      );
      _receiveCounter++;
      out.add(plaintext);
    }

    return out.toBytes();
  }

  /// Builds the nonce for the given frame counter: the counter as a
  /// big-endian uint64 in the last 8 bytes, zeros before it (12 bytes today:
  /// 4 zero bytes + uint64).
  static Uint8List nonceFromCounter(int counter) =>
      _nonce(crypto.link.aead.nonceLength, counter);

  /// [nonceFromCounter] with the nonce length of this codec's AEAD.
  Uint8List _nonceFromCounter(int counter) =>
      _nonce(_aead.nonceLength, counter);

  static Uint8List _nonce(int length, int counter) {
    final nonce = Uint8List(length);
    ByteData.sublistView(nonce, nonce.length - 8).setUint64(0, counter);
    return nonce;
  }
}
