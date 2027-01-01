import 'package:redpanda_light_client/redpanda_light_client.dart';

/// The attempt of an own message whose ways are shown. Nothing here belongs in
/// a log or a report, so there is no `toString`.
class MessageAttempt {
  /// When the handing over began, by this device's clock.
  final int handedOverAtMs;

  /// In the order of the copies.
  final List<AttemptWay> ways;

  const MessageAttempt({required this.handedOverAtMs, required this.ways});
}

/// One way of a [MessageAttempt] and what is known about its end.
class AttemptWay {
  final MessageWay way;

  /// [MessageAttempt.handedOverAtMs].
  final int handedOverAtMs;

  /// `RoutingAck.status` of the receipt; null without one.
  final int? status;

  /// When the node says it decided, by its clock.
  final int? serverTimeMs;

  /// When the receipt was read or given up, by this device's clock.
  final int? answeredAtMs;

  /// When the contact picked the message up from this mailbox, and whether
  /// that time had to be bounded.
  final int? pickedUpAtMs;
  final bool? pickedUpBounded;

  /// Another attempt went to this mailbox too, maybe over other stations.
  final bool severalAttempts;

  const AttemptWay({
    required this.way,
    required this.handedOverAtMs,
    required this.status,
    required this.serverTimeMs,
    required this.answeredAtMs,
    required this.pickedUpAtMs,
    required this.pickedUpBounded,
    required this.severalAttempts,
  });

  bool get stored => status == RoutingAck.statusStored;

  /// A receipt was asked for and did not come in time. The time counts too:
  /// after a restart nobody waits for it any more.
  bool noReceipt(int nowMs) =>
      way.asksReceipt &&
      status == null &&
      (answeredAtMs != null ||
          nowMs - handedOverAtMs > overdueAfter.inMilliseconds);

  /// With time for the fetch which reads a receipt at the last moment: longer
  /// than the pause between two fetches of an idle app.
  static Duration get overdueAfter =>
      RedPandaLightClient.ackTimeout + const Duration(seconds: 40);

  /// The entry is the one station: it is one node, not two.
  bool get entryIsOnlyStation =>
      way.stationIds.length == 1 && way.stationIds.single == way.entryId;
}
