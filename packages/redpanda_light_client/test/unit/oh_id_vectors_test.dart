import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:hex/hex.dart';
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/crypto/oh_id.dart';
import 'package:redpanda_light_client/src/crypto/oh_keypair.dart';

/// The vectors shared with the node (the same file in both repositories). The
/// owner proof of announce records is built and read by nodes only, so the
/// client checks the id and the owner signature.
void main() {
  final vectors =
      (jsonDecode(
                File(
                  'test/golden/fixtures/oh_id_vectors.json',
                ).readAsStringSync(),
              )
              as Map<String, dynamic>)['vectors']
          as List;

  for (final entry in vectors.cast<Map<String, dynamic>>()) {
    test('vector ${entry['name']}', () async {
      List<int> bytes(String field) => HEX.decode(entry[field] as String);
      final keypair = await OHKeypair.fromPrivateKeyBytes(
        Uint8List.fromList(bytes('auth_key_seed')),
      );
      expect(keypair.publicKeyBytes, bytes('oh_auth_public_key'));

      final ohId = OhId.derive(keypair.publicKeyBytes);
      expect(ohId, bytes('oh_id'));

      final signingBytes = OhId.ownerSigningBytes(
        ohId: ohId,
        nodeId: bytes('node_id'),
        expiresAtMs: entry['expires_at_ms'] as int,
      );
      expect([
        OHKeypair.signingVersion,
        ...signingBytes,
      ], bytes('owner_signing_bytes'));
      expect(await keypair.sign(signingBytes), bytes('owner_signature'));
    });
  }
  test('the file holds vectors', () => expect(vectors, isNotEmpty));
}
