import 'package:redpanda_light_client/src/crypto/oh_id.dart';
import 'package:redpanda_light_client/src/crypto/oh_keypair.dart';

/// Represents a registered Outbound Handle on a Full Node.
///
/// After successful registration, this object holds the OH credentials
/// needed for fetching incoming messages.
class OHRegistration {
  final List<int> ohId;
  final OHKeypair keypair;

  /// Expiry of the registration; updated in place after a successful renewal.
  int expiresAtMs;
  final String? channelId;

  /// Address (host:port) of the Full Node the OH was registered on.
  /// Needed to build the OHDescriptor shared via QR code.
  final String? serverEndpoint;

  /// Cursor for paginated fetching; updated after each fetch.
  int lastCursor;

  /// Whether [ohId] is derived from the auth key ([OhId.derive]). A mailbox
  /// of an earlier app version is only
  /// emptied until it expires: it is never renewed or re-registered and it is
  /// not handed out to anyone.
  late final bool isDerived = () {
    final derived = OhId.derive(keypair.publicKeyBytes);
    if (ohId.length != derived.length) return false;
    for (var i = 0; i < derived.length; i++) {
      if (ohId[i] != derived[i]) return false;
    }
    return true;
  }();

  OHRegistration({
    required this.ohId,
    required this.keypair,
    required this.expiresAtMs,
    this.channelId,
    this.serverEndpoint,
    int? lastCursor,
  }) : lastCursor = lastCursor ?? 0;
}
