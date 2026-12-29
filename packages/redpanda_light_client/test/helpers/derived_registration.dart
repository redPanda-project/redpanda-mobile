import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/oh_keypair.dart';
import 'package:redpanda_light_client/src/domain/oh_descriptor.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';

/// A persisted mailbox registration as the client creates it: a fresh key and
/// the id derived from it.
Future<OHRegistration> derivedRegistration({
  required String channelId,
  required String serverEndpoint,
  Duration lifetime = const Duration(days: 7),
  bool protocol24 = false,
}) async {
  final keypair = await OHKeypair.generate();
  return OHRegistration(
    ohId: OHRegistration.idFor(keypair.publicKeyBytes, protocol24: protocol24),
    keypair: keypair,
    expiresAtMs: DateTime.now().add(lifetime).millisecondsSinceEpoch,
    channelId: channelId,
    serverEndpoint: serverEndpoint,
  );
}

/// A contact's mailbox of protocol 24 with the key from the seed of 32 times
/// [n].
Future<OHDescriptor> contact24(int n, {String endpoint = '10.0.0.1:1'}) async {
  final seed = Uint8List(32)..fillRange(0, 32, n);
  final key = (await OHKeypair.fromPrivateKeyBytes(seed)).publicKeyBytes;
  return OHDescriptor(
    serverEndpoint: endpoint,
    handleId: OHRegistration.idFor(key, protocol24: true),
    authPublicKey: key,
  );
}
