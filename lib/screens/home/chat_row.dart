import 'package:material_ui/material_ui.dart';
import 'package:redpanda/screens/home/chat_time.dart';
import 'package:redpanda/shared/app_theme.dart';
import 'package:redpanda/shared/widgets/chat_avatar.dart';

/// One chat in the overview.
class ChatRow extends StatelessWidget {
  final String conversationId;
  final String label;
  final bool isGroup;

  /// The line under the name; styled by the row.
  final Widget preview;
  final DateTime? time;
  final int unread;
  final bool waiting;
  final VoidCallback onTap;

  const ChatRow({
    super.key,
    required this.conversationId,
    required this.label,
    this.isGroup = false,
    required this.preview,
    this.time,
    this.unread = 0,
    this.waiting = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final isUnread = unread > 0;
    final localizations = MaterialLocalizations.of(context);
    final time = this.time;
    // The hook of the end-to-end tests.
    return KeyedSubtree(
      key: ValueKey('chat-row-$label'),
      child: MergeSemantics(
        child: Semantics(
          button: true,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.only(left: 20),
              child: Row(
                children: [
                  ChatAvatar(
                    conversationId: conversationId,
                    label: label,
                    isGroup: isGroup,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(0, 13, 20, 13),
                      decoration: BoxDecoration(
                        border: Border(bottom: BorderSide(color: colors.line)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.baseline,
                            textBaseline: TextBaseline.alphabetic,
                            children: [
                              Expanded(
                                child: Text(
                                  label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w700,
                                    color: colors.ink,
                                  ),
                                ),
                              ),
                              if (time != null) ...[
                                const SizedBox(width: 8),
                                // A date in a very large font would leave the
                                // name no room.
                                MediaQuery.withClampedTextScaling(
                                  maxScaleFactor: 1.3,
                                  child: Text(
                                    chatTimeLabel(
                                      time,
                                      DateTime.now(),
                                      clock: (t) => localizations.formatTimeOfDay(
                                        TimeOfDay.fromDateTime(t),
                                        alwaysUse24HourFormat:
                                            MediaQuery.alwaysUse24HourFormatOf(
                                              context,
                                            ),
                                      ),
                                      monthDay:
                                          localizations.formatShortMonthDay,
                                      date: localizations.formatShortDate,
                                    ),
                                    maxLines: 1,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: isUnread
                                          ? FontWeight.w700
                                          : FontWeight.w400,
                                      color: isUnread
                                          ? colors.accent
                                          : colors.soft,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          Row(
                            children: [
                              Expanded(
                                child: DefaultTextStyle.merge(
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: isUnread
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                    color: isUnread ? colors.ink : colors.soft,
                                  ),
                                  child: preview,
                                ),
                              ),
                              if (isUnread) ...[
                                const SizedBox(width: 8),
                                _UnreadBadge(unread),
                              ],
                            ],
                          ),
                          if (waiting)
                            Text(
                              'Waiting to be sent',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: colors.warn,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _UnreadBadge extends StatelessWidget {
  final int count;

  const _UnreadBadge(this.count);

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Semantics(
      label: count == 1 ? '1 new message' : '$count new messages',
      excludeSemantics: true,
      child: Container(
        constraints: const BoxConstraints(minWidth: 22, minHeight: 22),
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          color: colors.accent,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Text(
            count > 99 ? '99+' : '$count',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: colors.onAccent,
            ),
          ),
        ),
      ),
    );
  }
}
