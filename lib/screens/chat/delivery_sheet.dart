import 'package:material_ui/material_ui.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/message_direction.dart';
import 'package:redpanda/domain/message_lifecycle.dart';
import 'package:redpanda/domain/resend_plan.dart';
import 'package:redpanda/screens/chat/message_bubble.dart';
import 'package:redpanda/screens/home/chat_time.dart';
import 'package:redpanda/services/outbox_service.dart';
import 'package:redpanda/shared/app_theme.dart';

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

/// Bottom sheet of a message. An own one: delivery state, attempts, next
/// automatic retry, and "send again" for messages the queue has not confirmed
/// yet. An incoming one: when it was sent and when it arrived.
void showDeliveryDetails(
  BuildContext context,
  Message msg, {
  required bool isOut,
  required String? waiting,
  required VoidCallback onRetry,
  bool read = false,
  bool retry = true,
  bool photoLost = false,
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
      DateTime.now(),
      monthDay: localizations.formatShortMonthDay,
      date: localizations.formatShortDate,
    );
    return '$day, ${clockTime(context, time)}';
  }

  final mark = waiting != null
      ? null
      : photoLost
      ? photoLostMark
      : read
      ? readMark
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
            if (!incoming) ...[
              Row(
                children: [
                  if (mark != null) ...[
                    ExcludeSemantics(
                      child: Icon(
                        mark.icon,
                        size: 18,
                        color: read ? AppColors.of(sheetContext).read : null,
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: Text(
                      photoLost
                          ? photoLostMark.label
                          : read
                          ? 'Read'
                          : _statusLabel(msg, isOut: isOut, waiting: waiting),
                      style: Theme.of(sheetContext).textTheme.titleSmall,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
            ],
            Text('Sent: ${when(msg.timestamp)}'),
            if (incoming && msg.arrivedAt != null)
              Text('Arrived: ${when(msg.arrivedAt!)}'),
            if (msg.retryCount > 0) Text('Attempts: ${msg.retryCount + 1}'),
            if (msg.lastRetryAt != null)
              Text('Last attempt: ${when(msg.lastRetryAt!)}'),
            if (nextAttempt != null)
              Text(
                'Next automatic attempt: '
                '${nextAttempt.isBefore(DateTime.now()) ? 'due now' : when(nextAttempt)}',
              ),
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
