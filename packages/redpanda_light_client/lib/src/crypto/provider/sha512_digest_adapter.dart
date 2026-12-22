import 'dart:typed_data';

import 'package:crypto/crypto.dart' as pc;

import '../api/api.dart';

/// Synchronous SHA-512 over `package:crypto`.
final class Sha512DigestAdapter implements Digest {
  const Sha512DigestAdapter();

  static const AlgId algId = AlgId(0x0502);

  @override
  AlgId get id => algId;

  @override
  int get length => 64;

  @override
  Uint8List hash(List<int> data) =>
      Uint8List.fromList(pc.sha512.convert(data).bytes);
}
