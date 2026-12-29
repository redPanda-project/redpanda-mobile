import 'dart:typed_data';

import '../proto/proto.dart';
import '../suite/suite.dart';
import 'direct_identity.dart';

/// The key set of a protocol-24 mailbox with the Ed25519 key [authPublicKey],
/// encoded; null if that is no key. A descriptor holds that one key only: a
/// signature set with several algorithms needs a new form there.
Uint8List? mailboxKeySetTlv(SuiteRegistry registry, List<int> authPublicKey) {
  final member = registry.signatureSet('S-C').members.single;
  try {
    return DirectIdentity.fromWire(registry, [
      WireTypedKey(algIdValue(member.id), Uint8List.fromList(authPublicKey)),
    ]).tlv;
  } on FormatException {
    return null;
  }
}
