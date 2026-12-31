import 'dart:math' show max, min;

import 'package:material_ui/material_ui.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/domain/message_lifecycle.dart';
import 'package:redpanda/shared/app_theme.dart';

/// The time of day as the phone writes it.
String clockTime(BuildContext context, DateTime time) =>
    MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(time),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );

/// The icon of an own message that does not wait, with what it says aloud.
({IconData icon, String label})? statusMark(int status) => switch (status) {
  MessageStatus.sent => (icon: Icons.arrow_upward, label: 'Sent'),
  MessageStatus.routed => (icon: Icons.check, label: 'In the mailbox'),
  MessageStatus.delivered => (icon: Icons.done_all, label: 'Delivered'),
  // Pending without a waiting text: in a group one is out of.
  MessageStatus.pending ||
  MessageStatus.failed => (icon: Icons.error_outline, label: 'Not sent'),
  _ => null,
};

/// The mark of an own message the contact read.
const readMark = (icon: Icons.done_all, label: 'Read');

/// One message: own ones on the right, others on the left.
class MessageBubble extends StatelessWidget {
  final Message message;
  final bool isMine;

  /// Who wrote it, in groups.
  final String? senderName;

  /// What an own waiting message says when read aloud; null if it does not
  /// wait. Shown as text only if [showWaiting].
  final String? waiting;
  final bool showWaiting;
  final VoidCallback? onTap;

  /// An own message the contact read.
  final bool read;

  const MessageBubble({
    super.key,
    required this.message,
    required this.isMine,
    this.senderName,
    this.waiting,
    this.showWaiting = true,
    this.onTap,
    this.read = false,
  });

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final width = MediaQuery.sizeOf(context).width;
    // `soft` and `accent` are too faint on the own bubble.
    final ink = isMine ? colors.onMine : colors.ink;
    final meta = TextStyle(
      fontSize: 13,
      color: isMine ? colors.onMine : colors.soft,
    );
    final mark = !isMine || waiting != null
        ? null
        : read
        ? readMark
        : statusMark(message.status);
    final failed = mark?.icon == Icons.error_outline;
    const round = Radius.circular(20);
    const corner = Radius.circular(6);
    return Align(
      alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          constraints: BoxConstraints(
            maxWidth: min(max(290, width * 0.78), width - 32),
          ),
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
          decoration: BoxDecoration(
            color: isMine ? colors.mine : colors.theirs,
            borderRadius: BorderRadius.only(
              topLeft: round,
              topRight: round,
              bottomLeft: isMine ? round : corner,
              bottomRight: isMine ? corner : round,
            ),
          ),
          child: IntrinsicWidth(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (senderName != null)
                  Text(
                    senderName!,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: colors.warn,
                    ),
                  ),
                Text(
                  message.type == MessageType.picture && message.content.isEmpty
                      ? 'Photo'
                      : message.content,
                  style: TextStyle(fontSize: 16, color: ink),
                ),
                if (waiting != null && showWaiting)
                  Text(
                    waiting!,
                    textAlign: TextAlign.end,
                    style: meta.copyWith(fontWeight: FontWeight.w600),
                  ),
                // Spaced by padding: a `Wrap` leaves its spacing out of its
                // intrinsic width, which sizes the bubble.
                Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(clockTime(context, message.timestamp), style: meta),
                    if (failed)
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: Text(
                          'Not sent',
                          style: meta.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                    if (mark != null)
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        // The blue of "Read" needs the ground under it.
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: read ? colors.bg : null,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Icon(
                            mark.icon,
                            size: 16,
                            color: read ? colors.read : colors.onMine,
                            // "Not sent" already stands beside it.
                            semanticLabel: failed ? null : mark.label,
                          ),
                        ),
                      ),
                    // Read aloud for those of a run which show no text.
                    if (waiting != null && !showWaiting)
                      Semantics(
                        label: waiting,
                        child: const SizedBox.square(dimension: 1),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
