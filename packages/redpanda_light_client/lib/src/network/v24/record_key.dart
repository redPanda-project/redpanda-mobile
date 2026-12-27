import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../../crypto/api/api.dart';
import 'frame_reader.dart';

/// A frame could not be sealed or opened; the key is dead.
class RecordException implements Exception {
  final String message;

  RecordException(this.message);

  @override
  String toString() => 'RecordException: $message';
}

/// One key of the record layer (MS-CA spec §4.1) with its static IV and frame
/// counter; it serves one direction, either to seal or to open. The nonce is
/// the IV XOR the left-padded u64 counter and is never sent; the associated
/// data is `u8(type) ‖ u32(length) ‖ u16(suite_id)`, `length` counting
/// ciphertext and tag.
///
/// The counter is taken when [seal] or [open] is called, so the calls follow
/// the order of the wire; the arguments stay unchanged until the future
/// completes. After a failure and after [erase] the key is dead. Java:
/// `im.redpanda.transport.v24.RecordKeyV24`.
final class RecordKey {
  /// The first counter that is never used.
  static const int counterLimit = 0xFFFFFFFF;

  final Aead _aead;
  final Uint8List _key;
  final Uint8List _iv;
  final Uint8List _suiteTag;
  bool _dead = false;

  /// The counter of the next frame.
  @visibleForTesting
  int counter = 0;

  RecordKey(this._aead, List<int> key, List<int> iv, List<int> suiteTag)
    : _key = Uint8List.fromList(key),
      _iv = Uint8List.fromList(iv),
      _suiteTag = Uint8List.fromList(suiteTag);

  @visibleForTesting
  Uint8List get key => Uint8List.fromList(_key);

  @visibleForTesting
  Uint8List get iv => Uint8List.fromList(_iv);

  /// The whole frame of [plaintext], header included.
  Future<Uint8List> seal(int type, List<int> plaintext) =>
      _use((key, nonce) async {
        final aad = _aad(type, plaintext.length + _aead.tagLength);
        return frameBytes(type, await _aead.seal(key, nonce, plaintext, aad));
      });

  /// The plaintext body of a received frame. Every encrypted frame has to pass
  /// here, also one that is skipped afterwards, and in the order of the wire.
  Future<Uint8List> open(int type, List<int> body) => _use(
    (key, nonce) => _aead.open(key, nonce, body, _aad(type, body.length)),
  );

  /// Overwrites key and IV; the key is dead afterwards. Copies inside the
  /// crypto library stay until they are collected.
  void erase() {
    _dead = true;
    _key.fillRange(0, _key.length, 0);
    _iv.fillRange(0, _iv.length, 0);
  }

  Future<Uint8List> _use(
    Future<Uint8List> Function(Uint8List key, Uint8List nonce) run,
  ) async {
    if (_dead) throw RecordException('the key is erased');
    if (counter >= counterLimit) {
      erase();
      throw RecordException('the frame counter is used up');
    }
    final nonce = _nonce(counter++);
    // Its own copy: erase() may come while the AEAD has not read the key yet.
    final key = Uint8List.fromList(_key);
    try {
      final result = await run(key, nonce);
      if (_dead) throw RecordException('the key was erased meanwhile');
      return result;
    } on RecordException {
      rethrow;
    } catch (e) {
      erase();
      throw RecordException('the AEAD failed: ${e.runtimeType}');
    } finally {
      key.fillRange(0, key.length, 0);
    }
  }

  Uint8List _nonce(int frameCounter) {
    final nonce = Uint8List.fromList(_iv);
    final number = ByteData(8)..setUint64(0, frameCounter);
    for (var i = 0; i < 8; i++) {
      nonce[nonce.length - 8 + i] ^= number.getUint8(i);
    }
    return nonce;
  }

  Uint8List _aad(int type, int length) {
    final aad = Uint8List(frameHeaderLength + _suiteTag.length)
      ..[0] = type
      ..setAll(frameHeaderLength, _suiteTag);
    ByteData.sublistView(aad).setUint32(1, length);
    return aad;
  }
}
