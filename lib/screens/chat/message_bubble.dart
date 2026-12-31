import 'dart:math' show max, min;

import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/domain/message_direction.dart';
import 'package:redpanda/domain/message_lifecycle.dart';
import 'package:redpanda/domain/reaction_choices.dart';
import 'package:redpanda/repositories/reaction_repository.dart';
import 'package:redpanda/screens/chat/picture_box.dart' show pictureSide;
import 'package:redpanda/screens/chat/reaction_pill.dart';
import 'package:redpanda/screens/chat/reply.dart';
import 'package:redpanda/screens/chat/swipe_to_reply.dart';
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

/// The mark of an own message which arrived while its picture did not.
const photoLostMark = (icon: Icons.error_outline, label: 'Photo not delivered');

/// The mark of an own message the contact read.
const readMark = (icon: Icons.done_all, label: 'Read');

/// One message: own ones on the right, others on the left, with the time and
/// the state under the last one of a run.
class MessageBubble extends StatelessWidget {
  final Message message;
  final bool isMine;

  /// Who wrote it, in groups.
  final String? senderName;

  /// Whether the name is shown. Read aloud it always is.
  final bool showName;

  /// What an own waiting message says; null if it does not wait.
  final String? waiting;

  /// Whether time and state stand under it. Read aloud they always do.
  final bool line;
  final VoidCallback? onTap;

  /// An own message the contact read.
  final bool read;

  /// An own message which arrived without its picture.
  final bool photoLost;

  /// The picture of a picture message, above its caption. [spoken] names it.
  final Widget? picture;
  final VoidCallback? onLongPress;

  /// The message this one answers, and the way to it.
  final Quote? quote;
  final VoidCallback? onQuoteTap;

  /// A swipe to the right; null where nothing can be answered.
  final VoidCallback? onReply;

  /// What was said to it; null while not loaded.
  final MessageReactions? reactions;

  const MessageBubble({
    super.key,
    required this.message,
    required this.isMine,
    this.senderName,
    this.showName = true,
    this.waiting,
    this.line = true,
    this.onTap,
    this.read = false,
    this.photoLost = false,
    this.picture,
    this.onLongPress,
    this.quote,
    this.onQuoteTap,
    this.onReply,
    this.reactions,
  });

  /// What is said of an own message; also what tells runs apart.
  static String? stateOf(
    Message message, {
    String? waiting,
    bool read = false,
  }) {
    if (message.direction != MessageDirection.outgoing) return null;
    if (waiting != null) return waiting;
    return (read ? readMark : statusMark(message.status))?.label;
  }

  /// Whether it always has its own line: it waits or it failed.
  static bool standsAlone(Message message, {String? waiting}) =>
      message.direction == MessageDirection.outgoing &&
      (waiting != null ||
          statusMark(message.status)?.icon == Icons.error_outline);

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final width = MediaQuery.sizeOf(context).width;
    final scaler = MediaQuery.textScalerOf(context);
    final mark = !isMine || waiting != null
        ? null
        : photoLost
        ? photoLostMark
        : read
        ? readMark
        : statusMark(message.status);
    final failed = mark?.icon == Icons.error_outline;
    final time = clockTime(context, message.timestamp);
    // When the contact read it, with the date if that was another day. Where
    // that is not known, the time of the message stands there.
    final readAt = read ? message.readAt : null;
    final readTime = readAt == null
        ? time
        : DateUtils.isSameDay(readAt, message.timestamp)
        ? clockTime(context, readAt)
        : '${MaterialLocalizations.of(context).formatShortMonthDay(readAt)}, '
              '${clockTime(context, readAt)}';
    final state = !isMine ? null : waiting ?? mark?.label;
    final spokenState = readAt == null || mark == null
        ? state
        : '$state $readTime';
    final meta = TextStyle(
      fontSize: 13,
      color: failed ? colors.warn : colors.soft,
      fontWeight: failed ? FontWeight.w700 : null,
    );
    final spoken = [
      time,
      ?spokenState,
      if (reactions case final said? when said.counts.isNotEmpty)
        spokenReactions(said.counts),
    ].join(', ');
    final side = isMine ? Alignment.centerRight : Alignment.centerLeft;
    final text = message.type == MessageType.picture && message.content.isEmpty
        ? 'Photo'
        : message.content;
    final words = Text(
      text,
      // With a quote the name is said before that.
      semanticsLabel: senderName == null || showName || quote != null
          ? null
          : '$senderName\n$text',
      style: TextStyle(
        fontSize: 17,
        height: 1.3,
        color: isMine ? colors.onMine : colors.ink,
      ),
    );
    final quoted = quote == null
        ? null
        : QuoteBox(
            quote: quote!,
            color: isMine ? colors.onMine : colors.ink,
            bar: isMine ? colors.onMine : colors.accent,
            onTap: onQuoteTap,
            sender: showName ? null : senderName,
          );
    Widget bubble = MergeSemantics(
      child: Semantics(
        customSemanticsActions: {
          const CustomSemanticsAction(label: 'Go to quoted message'):
              ?onQuoteTap,
        },
        child: GestureDetector(
          onTap: onTap,
          onLongPress: onLongPress,
          child: Stack(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 3,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: isMine
                      ? CrossAxisAlignment.end
                      : CrossAxisAlignment.start,
                  children: [
                    Container(
                      constraints: BoxConstraints(
                        // Wider with a large font.
                        maxWidth: picture != null
                            ? pictureSide(context)
                            : min(max(280, scaler.scale(280)), width - 32),
                      ),
                      clipBehavior: picture != null
                          ? Clip.antiAlias
                          : Clip.none,
                      padding: picture != null
                          ? EdgeInsets.zero
                          : const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                      decoration: BoxDecoration(
                        color: isMine ? colors.mine : colors.theirs,
                        borderRadius: BorderRadius.circular(19),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (senderName != null && showName)
                            Text(
                              senderName!,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: colors.warn,
                              ),
                            ),
                          if (quoted != null)
                            Padding(
                              padding: picture == null
                                  ? const EdgeInsets.only(bottom: 6)
                                  : const EdgeInsets.fromLTRB(14, 8, 14, 8),
                              child: quoted,
                            ),
                          if (picture == null)
                            words
                          else ...[
                            picture!,
                            // Read aloud with the picture.
                            if (message.content.isNotEmpty)
                              ExcludeSemantics(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 8,
                                  ),
                                  child: words,
                                ),
                              ),
                          ],
                        ],
                      ),
                    ),
                    ReactionPill(reactions: reactions),
                    if (line && state != null)
                      ExcludeSemantics(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(6, 4, 6, 3),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (mark != null) ...[
                                Icon(
                                  mark.icon,
                                  size: 16,
                                  color: read ? colors.read : meta.color,
                                ),
                                const SizedBox(width: 4),
                              ],
                              Flexible(
                                child: Text(
                                  read ? '${mark!.label} $readTime' : state,
                                  textAlign: TextAlign.end,
                                  style: meta,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              // Every message is read aloud with its time and state.
              Positioned(
                right: 0,
                bottom: 0,
                child: Semantics(
                  label: spoken,
                  child: const SizedBox.square(dimension: 1),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (onReply != null) {
      bubble = SwipeToReply(onReply: onReply!, child: bubble);
    }
    return Align(alignment: side, child: bubble);
  }
}
