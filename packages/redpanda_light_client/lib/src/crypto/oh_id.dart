import 'dart:convert';
import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/crypto_root.dart';

/// The mailbox (Outbound Handle) id and what its owner signs about it (T234).
abstract final class OhId {
  static const int length = 20;

  static final List<int> _idDomain = utf8.encode('redpanda.oh.v1');
  static final List<int> _ownerDomain = utf8.encode('redpanda.oh.owner.v1');

  /// `SHA-256("redpanda.oh.v1" ‖ encodedAuthKey)[0..20]`, where
  /// [encodedAuthKey] is the key as it travels in `oh_auth_public_key`.
  static Uint8List derive(List<int> encodedAuthKey) => Uint8List.fromList(
    crypto.digest.hash([..._idDomain, ...encodedAuthKey]).sublist(0, length),
  );

  /// What the owner signs (with `OHKeypair.sign`, which adds the version
  /// byte): which node hosts the mailbox [ohId], and until when.
  static Uint8List ownerSigningBytes({
    required List<int> ohId,
    required List<int> nodeId,
    required int expiresAtMs,
  }) {
    final expiry = ByteData(8)..setInt64(0, expiresAtMs, Endian.big);
    return Uint8List.fromList([
      ..._ownerDomain,
      ...ohId,
      ...nodeId,
      ...expiry.buffer.asUint8List(),
    ]);
  }
}
