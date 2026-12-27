import 'dart:typed_data';

import '../../crypto/api/api.dart';
import 'frame_reader.dart';

/// The handshake transcript (MS-CA spec §4.1): the plaintext frames, one after
/// the other, with the body bytes as they were sent or as they were opened.
/// Which frames belong to it is the handshake's decision. Java:
/// `im.redpanda.transport.v24.TranscriptV24`.
final class Transcript {
  final BytesBuilder _frames = BytesBuilder();

  /// Appends one frame from its plaintext body.
  void append(int type, List<int> body) => _frames.add(frameBytes(type, body));

  /// After a retry the first `ClientHello`, all there is so far, stands as its
  /// bare hash. Nothing is appended before the future completes.
  Future<void> retry(Kdf kdf) async {
    final first = await hash(kdf);
    _frames
      ..clear()
      ..add(first);
  }

  /// `TH`: the hash of the suite over everything appended so far.
  Future<Uint8List> hash(Kdf kdf) => kdf.hash(_frames.toBytes());
}
