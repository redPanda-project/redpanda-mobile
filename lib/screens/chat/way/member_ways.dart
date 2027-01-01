import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:redpanda/domain/way_view.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/repositories/message_way_repository.dart';
import 'package:redpanda/screens/chat/way/way_bubble.dart';
import 'package:redpanda/shared/app_theme.dart';

final _membersProvider = StreamProvider.autoDispose
    .family<List<MemberReceipt>, (String, String)>(
      (ref, message) => ref
          .watch(messageWayRepositoryProvider)
          .watchMembers(message.$1, message.$2),
    );

/// The members of a group who are to get an own message, each with how far it
/// got; a tap says what is known of that copy's way. Nothing for a 1:1 chat.
class MemberWays extends ConsumerStatefulWidget {
  final String conversationId;
  final String messageId;

  const MemberWays(this.conversationId, this.messageId, {super.key});

  @override
  ConsumerState<MemberWays> createState() => _MemberWaysState();
}

class _MemberWaysState extends ConsumerState<MemberWays> {
  String? _open;

  static String _confirmed(bool yes) => yes ? 'Confirmed' : 'Not confirmed';

  @override
  Widget build(BuildContext context) {
    final members =
        ref
            .watch(_membersProvider((widget.conversationId, widget.messageId)))
            .value ??
        const [];
    if (members.isEmpty) return const SizedBox.shrink();
    final names = ref.watch(groupNamesProvider(widget.conversationId)).value;
    if (names == null) return const SizedBox.shrink();
    final soft = TextStyle(color: AppColors.of(context).soft);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 24),
        Semantics(
          header: true,
          child: Text('Members', style: Theme.of(context).textTheme.titleSmall),
        ),
        for (final (i, member) in members.indexed) ...[
          Semantics(
            button: true,
            child: InkWell(
              onTap: () => setState(
                () => _open = _open == member.memberId ? null : member.memberId,
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                // The state goes below the name where both do not fit.
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  runAlignment: WrapAlignment.center,
                  spacing: 16,
                  children: [
                    Text(names.of(member.memberId)),
                    Text(
                      member.delivered
                          ? 'Delivered'
                          : member.inMailbox
                          ? 'In their mailbox'
                          : 'Not confirmed',
                      style: soft,
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_open == member.memberId)
            WayBubble(
              Callout(
                names.of(member.memberId),
                rows: [
                  // Delivered includes it, also without word of the mailbox.
                  (
                    'In their mailbox',
                    _confirmed(member.inMailbox || member.delivered),
                  ),
                  ('Delivered', _confirmed(member.delivered)),
                ],
                text:
                    'Which servers and which mailbox this copy went over is '
                    'not kept for group messages.',
              ),
              order: i + 0.5,
              onClose: () => setState(() => _open = null),
            ),
        ],
      ],
    );
  }
}
