import 'package:material_ui/material_ui.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/message_direction.dart';
import 'package:redpanda/domain/message_lifecycle.dart';
import 'package:redpanda/domain/resend_plan.dart';
import 'package:redpanda/screens/chat/message_bubble.dart';
import 'package:redpanda/screens/home/chat_time.dart';
import 'package:redpanda/services/outbox_service.dart';

/// Human-readable delivery state; [waiting] is what the chat says under a
/// waiting message.
String _statusLabel(Message msg, {required bool isOut, String? waiting}) {
  if (waiting != null) return waiting;
  switch (msg.status) {
    case MessageStatus.sent:
      return 'Handed to the network, waiting for routing confirmation';
    case MessageStatus.routed:
      return "Stored in the recipient's mailbox";
    case MessageStatus.delivered:
      return "Delivered to the recipient's device";
    case MessageStatus.pending:
    case MessageStatus.failed:
      if (isOut) return 'Not sent: you are no longer in this group';
      if (msg.retryCount == tooLargeCount) return 'Too large to send';
      if (DateTime.now().difference(msg.timestamp) > resendPeriod) {
        return 'Not delivered within ${resendPeriod.inDays} days';
      }
      return 'Could not be delivered';
    default:
      return 'Unknown';
  }
}

/// Bottom sheet of a message. An own one: when it was written and when it
/// reached each state it shows; while it is on its way also the state in
/// words, attempts, next automatic retry and "send again". An incoming one:
/// when it was sent and when it arrived. [msg] is the message as the bubble
/// shows it; [now] says which day is today.
void showDeliveryDetails(
  BuildContext context,
  Message msg, {
  required bool isOut,
  required String? waiting,
  required VoidCallback onRetry,
  bool read = false,
  bool retry = true,
  bool photoLost = false,
  DateTime? now,
}) {
  final incoming = msg.direction == MessageDirection.incoming;
  final canRetry =
      retry &&
      !read &&
      !isOut &&
      (msg.status == MessageStatus.pending ||
          msg.status == MessageStatus.failed);
  final nextAttempt = msg.status == MessageStatus.pending
      ? OutboxService.nextAttemptAt(msg)
      : null;
  final localizations = MaterialLocalizations.of(context);
  String when(DateTime time) {
    final day = chatDayLabel(
      time,
      now ?? DateTime.now(),
      monthDay: localizations.formatShortMonthDay,
      date: localizations.formatShortDate,
    );
    return '$day, ${clockTime(context, time)}';
  }

  final routed = msg.status == MessageStatus.routed;
  final delivered = msg.status == MessageStatus.delivered;
  // Read includes delivered, also before the confirmation is here.
  final arrived = read || delivered;
  // A time or nothing: none is guessed for a state.
  Widget pair(String label, DateTime? time) => MergeSemantics(
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      // The time goes to a line of its own where both do not fit.
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        spacing: 16,
        children: [Text(label), if (time != null) Text(when(time))],
      ),
    ),
  );
  // The lines below say it for a message which got somewhere.
  final headline = !incoming && (waiting != null || !(routed || arrived));
  final mark = waiting != null
      ? null
      : photoLost
      ? photoLostMark
      : statusMark(msg.status);

  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (sheetContext) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (headline) ...[
              Row(
                children: [
                  if (mark != null) ...[
                    ExcludeSemantics(child: Icon(mark.icon, size: 18)),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: Text(
                      photoLost
                          ? photoLostMark.label
                          : _statusLabel(msg, isOut: isOut, waiting: waiting),
                      style: Theme.of(sheetContext).textTheme.titleSmall,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
            ],
            if (incoming) ...[
              pair('Sent', msg.timestamp),
              if (msg.arrivedAt != null) pair('Arrived', msg.arrivedAt),
            ] else ...[
              pair('Written', msg.timestamp),
              // Left out where the message was delivered without word from
              // the mailbox.
              if (routed && !read ||
                  msg.routedAt != null && (routed || arrived))
                pair('In the mailbox', msg.routedAt),
              if (delivered) pair('Delivered', msg.deliveredAt),
              if (read) pair('Read', msg.readAt),
            ],
            if (!arrived) ...[
              if (msg.retryCount > 0) Text('Attempts: ${msg.retryCount + 1}'),
              if (msg.lastRetryAt != null)
                Text('Last attempt: ${when(msg.lastRetryAt!)}'),
              if (nextAttempt != null)
                Text(
                  'Next automatic attempt: '
                  '${nextAttempt.isBefore(DateTime.now()) ? 'due now' : when(nextAttempt)}',
                ),
            ],
            if (canRetry) ...[
              const SizedBox(height: 12),
              FilledButton.icon(
                icon: const Icon(Icons.refresh),
                label: const Text('Send again now'),
                onPressed: () {
                  Navigator.of(sheetContext).pop();
                  onRetry();
                },
              ),
            ],
          ],
        ),
      ),
    ),
  );
}
