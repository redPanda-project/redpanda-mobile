import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/domain/message_direction.dart';
import 'package:redpanda/domain/message_lifecycle.dart';
import 'package:redpanda/domain/resend_plan.dart';
import 'package:redpanda/repositories/message_way_repository.dart';
import 'package:redpanda/repositories/sign_repository.dart' show ReadState;
import 'package:redpanda/screens/chat/message_bubble.dart';
import 'package:redpanda/screens/chat/way/member_ways.dart';
import 'package:redpanda/screens/chat/way/way_sheet.dart';
import 'package:redpanda/screens/home/chat_time.dart';
import 'package:redpanda/services/outbox_service.dart';

/// Human-readable delivery state; [waiting] is what the chat says under a
/// waiting message.
String _statusLabel(Message msg, {required bool isOut, String? waiting}) {
  if (waiting != null) return waiting;
  switch (msg.status) {
    case MessageStatus.sent:
      return 'Handed to the network, waiting for routing confirmation';
    case MessageStatus.pending:
    case MessageStatus.failed:
      if (isOut) return 'Not sent: you are no longer in this group';
      if (msg.retryCount == tooLargeCount) return 'Too large to send';
      if (DateTime.now().difference(msg.timestamp) > resendPeriod) {
        return 'Not delivered within ${resendPeriod.inDays} days';
      }
      return msg.status == MessageStatus.pending
          ? 'Not sent yet, trying again'
          : 'Could not be delivered';
    default:
      return 'Unknown';
  }
}

/// Bottom sheet of a message. An own one: when it was written and when it
/// reached each state it shows; while it is on its way also the state in
/// words, attempts, next automatic retry and "send again". An incoming one:
/// when it was sent and when it arrived. An own text of a 1:1 chat with stored
/// ways shows them as a picture, see [WaySheet]. [msg] is the message as the
/// bubble shows it; [now] says which day is today.
void showDeliveryDetails(
  BuildContext context,
  Message msg, {
  required bool isOut,
  required String? Function(Message row) waiting,
  required VoidCallback onRetry,
  bool read = false,
  bool retry = true,
  bool photoLost = false,
  DateTime? now,
}) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (sheetContext) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Consumer(
          builder: (_, ref, _) {
            final live = ref.watch(_messageProvider(msg.id)).value ?? msg;
            // The chat shows a photo as further back than it is stored; the
            // rest follows the row while the sheet is open.
            final isText = live.type == MessageType.text;
            final row = isText ? live : msg;
            return WaySheet(
              message: (
                conversationId: live.conversationId,
                messageId: live.messageId,
                ownText:
                    live.direction == MessageDirection.outgoing &&
                    live.type == MessageType.text,
                ownPhoto:
                    live.direction == MessageDirection.outgoing &&
                    live.type == MessageType.picture,
                text: live.content,
                written: live.timestamp,
                status: live.status,
                routedAt: live.routedAt,
                deliveredAt: live.deliveredAt,
                readAt: live.readAt,
                readByContact: live.readState == ReadState.readByContact,
              ),
              read: read,
              today: now,
              plain: () => Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ..._state(
                    sheetContext,
                    row,
                    isOut: isOut,
                    // The line the chat shows under it now.
                    waiting: waiting(live),
                    read: read,
                    photoLost: photoLost,
                  ),
                  ..._times(sheetContext, row, read: read, now: now),
                  ..._others(row),
                  ..._trouble(
                    sheetContext,
                    row,
                    isOut: isOut,
                    read: read,
                    retry: isText || retry,
                    now: now,
                    onRetry: onRetry,
                  ),
                ],
              ),
              below: (liveRead) {
                return [
                  const SizedBox(height: 12),
                  ..._state(
                    sheetContext,
                    live,
                    isOut: isOut,
                    waiting: liveRead ? null : waiting(live),
                    read: liveRead,
                  ),
                  ..._trouble(
                    sheetContext,
                    live,
                    isOut: isOut,
                    read: liveRead,
                    // The state of the row says whether it can go again.
                    retry: true,
                    now: now,
                    onRetry: onRetry,
                  ),
                ];
              },
            );
          },
        ),
      ),
    ),
  );
}

final _messageProvider = StreamProvider.autoDispose.family<Message?, int>(
  (ref, id) => ref.watch(messageWayRepositoryProvider).watchMessage(id),
);

String Function(DateTime) _when(BuildContext context, DateTime? now) {
  final localizations = MaterialLocalizations.of(context);
  return (time) {
    final day = chatDayLabel(
      time,
      now ?? DateTime.now(),
      monthDay: localizations.formatShortMonthDay,
      date: localizations.formatShortDate,
    );
    return '$day, ${clockTime(context, time)}';
  };
}

/// The state in words, where the times do not say it.
List<Widget> _state(
  BuildContext context,
  Message msg, {
  required bool isOut,
  required String? waiting,
  required bool read,
  bool photoLost = false,
}) {
  final incoming = msg.direction == MessageDirection.incoming;
  final routed = msg.status == MessageStatus.routed;
  // Read includes delivered, also before the confirmation is here.
  final arrived = read || msg.status == MessageStatus.delivered;
  // The lines below say it for a message which got somewhere.
  if (incoming || (waiting == null && (routed || arrived))) return const [];
  final mark = waiting != null
      ? null
      : photoLost
      ? photoLostMark
      : statusMark(msg.status);
  return [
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
            style: Theme.of(context).textTheme.titleSmall,
          ),
        ),
      ],
    ),
    const SizedBox(height: 12),
  ];
}

/// When it was written or sent, and when it reached each state.
List<Widget> _times(
  BuildContext context,
  Message msg, {
  required bool read,
  required DateTime? now,
}) {
  final when = _when(context, now);
  final incoming = msg.direction == MessageDirection.incoming;
  final routed = msg.status == MessageStatus.routed;
  final delivered = msg.status == MessageStatus.delivered;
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
  return [
    if (incoming) ...[
      pair('Sent', msg.timestamp),
      if (msg.arrivedAt != null) pair('Arrived', msg.arrivedAt),
    ] else ...[
      pair('Written', msg.timestamp),
      // Left out where the message was delivered without word from
      // the mailbox.
      if (routed && !read || msg.routedAt != null && (routed || arrived))
        pair('In the mailbox', msg.routedAt),
      if (delivered) pair('Delivered', msg.deliveredAt),
      if (read) pair('Read', msg.readAt),
    ],
  ];
}

/// For a received message what is not known of its way; for an own one of a
/// group how far it got with each member.
List<Widget> _others(Message msg) {
  if (msg.direction == MessageDirection.incoming) {
    return const [
      SizedBox(height: 12),
      Text('Which way it took to reach this phone is not known here.'),
    ];
  }
  final messageId = msg.messageId;
  return [if (messageId != null) MemberWays(msg.conversationId, messageId)];
}

/// Attempts, the next one and "send again", while it has not arrived.
List<Widget> _trouble(
  BuildContext context,
  Message msg, {
  required bool isOut,
  required bool read,
  required bool retry,
  required DateTime? now,
  required VoidCallback onRetry,
}) {
  final when = _when(context, now);
  final arrived = read || msg.status == MessageStatus.delivered;
  final canRetry =
      retry &&
      !read &&
      !isOut &&
      (msg.status == MessageStatus.pending ||
          msg.status == MessageStatus.failed);
  final nextAttempt = msg.status == MessageStatus.pending
      ? OutboxService.nextAttemptAt(msg)
      : null;
  return [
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
          Navigator.of(context).pop();
          onRetry();
        },
      ),
    ],
  ];
}
