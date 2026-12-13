import 'dart:typed_data';

import 'package:crypto/crypto.dart' as pc;

import '../api/api.dart';

/// Synchronous SHA-256 over `package:crypto`. Registered under the id of
/// HKDF-SHA-256, which is "also the suite's hash" (MS-CA spec §2.2).
final class Sha256DigestAdapter implements Digest {
  const Sha256DigestAdapter();

  static const AlgId algId = AlgId(0x0401);

  @override
  AlgId get id => algId;

  @override
  int get length => 32;

  @override
  Uint8List hash(List<int> data) =>
      Uint8List.fromList(pc.sha256.convert(data).bytes);
}
