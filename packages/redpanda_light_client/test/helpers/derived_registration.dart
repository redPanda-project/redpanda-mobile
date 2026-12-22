import 'package:redpanda_light_client/src/crypto/oh_id.dart';
import 'package:redpanda_light_client/src/crypto/oh_keypair.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';

/// A persisted mailbox registration as the client creates it: a fresh key and
/// the id derived from it.
Future<OHRegistration> derivedRegistration({
  required String channelId,
  required String serverEndpoint,
  Duration lifetime = const Duration(days: 7),
}) async {
  final keypair = await OHKeypair.generate();
  return OHRegistration(
    ohId: OhId.derive(keypair.publicKeyBytes),
    keypair: keypair,
    expiresAtMs: DateTime.now().add(lifetime).millisecondsSinceEpoch,
    channelId: channelId,
    serverEndpoint: serverEndpoint,
  );
}
