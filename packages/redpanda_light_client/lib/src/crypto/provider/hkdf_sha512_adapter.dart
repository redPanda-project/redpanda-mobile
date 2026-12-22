import 'package:cryptography/cryptography.dart' as c;

import '../api/api.dart';
import 'hkdf_adapter.dart';

/// HKDF-SHA-512; [hash] is SHA-512.
final class HkdfSha512Adapter extends HkdfAdapter {
  HkdfSha512Adapter() : super(c.Hmac.sha512(), c.Sha512(), 64, 'HKDF-SHA-512');

  static const AlgId algId = AlgId(0x0402);

  @override
  AlgId get id => algId;
}
