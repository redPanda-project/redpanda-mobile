import 'package:redpanda_light_client/src/domain/message_body.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';

/// A message that has been fetched from an OH mailbox and decrypted.
class DecryptedMessage extends StateUpdate {
  /// Sender-chosen message id (hex of the 16-byte ChannelMessage.message_id).
  /// Stable across the sender's retries, so it is the deduplication key.
  final String id;

  final MessageBody body;

  /// When the Full Node received this item (server clock), in ms since epoch.
  final int receivedAtMs;

  /// The time the sender names, by their clock; a later try of a message
  /// names the same one.
  final int? sentAtMs;

  /// The channel this message belongs to (derived from the OH the message
  /// was fetched from). Null if the OH has no channel association.
  final String? channelId;

  /// MS05: true when this message arrived as a reverse-garlic reply and was
  /// correlated (and consumed) via its session tag.
  final bool viaSessionTag;

  /// MS08: the authenticated sender member id (hex) for group messages
  /// (the group id is in [channelId]); null for 1:1 messages.
  final String? senderMemberIdHex;

  const DecryptedMessage({
    required this.id,
    required this.body,
    required this.receivedAtMs,
    this.sentAtMs,
    this.channelId,
    this.viaSessionTag = false,
    this.senderMemberIdHex,
  });
}
