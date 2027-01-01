import 'package:redpanda_light_client/src/domain/state_update.dart';

/// The way one copy of a message was handed over. Nodes and mailboxes are hex
/// ids. None of it belongs in a log or a report, so there is no `toString`.
class MessageWay {
  /// Number of the copy within its attempt.
  final int index;

  /// The node the copy was handed to.
  final String? entryId;

  /// The relays after the entry, in order, without a closing mailbox host.
  /// The entry itself can be one of them.
  final List<String> stationIds;

  final String mailboxId;

  /// The node which hosts the mailbox, if known.
  final String? hostId;

  /// Whether the path ends at the host. Null: a reply block of the contact
  /// which does not tell, and its last hop is among the [stationIds].
  final bool? endsAtHost;

  final bool asksReceipt;

  /// Over a reply block, so the contact has chosen the stations.
  final bool viaReplyPath;

  const MessageWay({
    required this.index,
    required this.entryId,
    required this.stationIds,
    required this.mailboxId,
    required this.hostId,
    required this.endsAtHost,
    required this.asksReceipt,
    required this.viaReplyPath,
  });
}

/// The ways of one attempt to send a chat message, reported once the copies
/// are handed over and before any [MessageWayResult] of theirs.
class MessageWaysUpdate extends StateUpdate {
  final String channelId;
  final String messageIdHex;

  /// Random, hex.
  final String attemptId;

  /// When the handing over began, by this device's clock.
  final int handedOverAtMs;
  final List<MessageWay> ways;

  const MessageWaysUpdate({
    required this.channelId,
    required this.messageIdHex,
    required this.attemptId,
    required this.handedOverAtMs,
    required this.ways,
  });

  @override
  String? get batchChannelId => channelId;
}

/// What came of the receipt one way asked for.
class MessageWayResult extends StateUpdate {
  final String channelId;
  final String messageIdHex;
  final String attemptId;

  /// [MessageWay.index].
  final int index;

  /// `RoutingAck.status`; null: no receipt in time.
  final int? status;

  /// `RoutingAck.timestampMs`, by the clock of the node; null without receipt.
  final int? serverTimeMs;

  /// When the receipt was read, or given up, by this device's clock.
  final int atMs;

  const MessageWayResult({
    required this.channelId,
    required this.messageIdHex,
    required this.attemptId,
    required this.index,
    required this.status,
    required this.serverTimeMs,
    required this.atMs,
  });

  @override
  String? get batchChannelId => channelId;
}
