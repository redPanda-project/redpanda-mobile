import 'package:cryptography/cryptography.dart' as c;

import '../api/api.dart';
import 'hkdf_adapter.dart';

/// HKDF-SHA-256; [hash] is SHA-256.
final class HkdfSha256Adapter extends HkdfAdapter {
  HkdfSha256Adapter() : super(c.Hmac.sha256(), c.Sha256(), 32, 'HKDF-SHA-256');

  static const AlgId algId = AlgId(0x0401);

  @override
  AlgId get id => algId;
}
