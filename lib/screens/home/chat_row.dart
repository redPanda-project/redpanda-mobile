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
              padding: const EdgeInsets.only(left: 16),
              child: Row(
                children: [
                  ChatAvatar(
                    conversationId: conversationId,
                    label: label,
                    isGroup: isGroup,
                    size: 50,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 72),
                      padding: const EdgeInsets.fromLTRB(0, 11, 16, 11),
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(color: colors.line, width: 0.5),
                        ),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w600,
                                    color: colors.ink,
                                  ),
                                ),
                              ),
                              if (time != null) ...[
                                const SizedBox(width: 8),
                                // A date in a very large font would leave the
                                // name no room.
                                MediaQuery.withClampedTextScaling(
                                  maxScaleFactor: 1.15,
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
                                      fontSize: 15,
                                      color: colors.soft,
                                    ),
                                  ),
                                ),
                              ],
                              const SizedBox(width: 6),
                              // Says only that the row opens: not read aloud.
                              Icon(
                                Icons.arrow_forward_ios,
                                size: 12,
                                color: colors.soft,
                              ),
                            ],
                          ),
                          Row(
                            children: [
                              Expanded(
                                child: DefaultTextStyle.merge(
                                  style: TextStyle(
                                    fontSize: 15,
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
                                fontSize: 14,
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
        constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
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
              height: 1.2,
              fontWeight: FontWeight.w600,
              color: colors.onAccent,
            ),
          ),
        ),
      ),
    );
  }
}
