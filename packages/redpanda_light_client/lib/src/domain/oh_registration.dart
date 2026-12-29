import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/identity/mailbox_key_set.dart';
import 'package:redpanda_light_client/src/crypto/oh_id.dart';
import 'package:redpanda_light_client/src/crypto/oh_keypair.dart';

/// Whose mailbox it is: its id is derived from the key as protocol 23 or 24
/// does, or not at all (an earlier app version).
enum MailboxForm { v23, v24, earlier }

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

  /// Which protocol the mailbox belongs to, see [formOf].
  late final MailboxForm form = formOf(ohId, keypair.publicKeyBytes);

  /// Whether [ohId] is derived from the auth key. A mailbox of an earlier app
  /// version ([MailboxForm.earlier]) is only emptied until it expires: it is
  /// never renewed or re-registered and it is not handed out to anyone.
  bool get isDerived => form != MailboxForm.earlier;

  /// Whether this is a mailbox to hand out on the running protocol.
  bool isOf({required bool protocol24}) =>
      form == (protocol24 ? MailboxForm.v24 : MailboxForm.v23);

  /// Whether this mailbox of the own side is left aside on the running
  /// protocol. On 23 one of an earlier app version is still emptied.
  bool isOtherProtocol({required bool protocol24}) =>
      protocol24 ? form != MailboxForm.v24 : form == MailboxForm.v24;

  /// Whether a contact's mailbox can be deposited into on the running
  /// protocol. A bare id without key counts on 23 only.
  static bool isContactMailbox(
    List<int> ohId,
    List<int>? authPublicKey, {
    required bool protocol24,
  }) {
    if (authPublicKey == null) return !protocol24;
    final form = formOf(ohId, authPublicKey);
    return protocol24 ? form == MailboxForm.v24 : form != MailboxForm.v24;
  }

  /// The one place that tells from an id and its key which protocol a mailbox
  /// belongs to.
  static MailboxForm formOf(List<int> ohId, List<int> authPublicKey) {
    if (_same(ohId, OhId.derive(authPublicKey))) return MailboxForm.v23;
    final tlv = mailboxKeySetTlv(crypto.registry, authPublicKey);
    if (tlv != null && _same(ohId, OhId.derive(tlv))) return MailboxForm.v24;
    return MailboxForm.earlier;
  }

  /// The id of a new mailbox with the key [authPublicKey].
  static Uint8List idFor(List<int> authPublicKey, {required bool protocol24}) =>
      OhId.derive(
        protocol24
            ? mailboxKeySetTlv(crypto.registry, authPublicKey)!
            : authPublicKey,
      );

  static bool _same(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  OHRegistration({
    required this.ohId,
    required this.keypair,
    required this.expiresAtMs,
    this.channelId,
    this.serverEndpoint,
    int? lastCursor,
  }) : lastCursor = lastCursor ?? 0;
}
