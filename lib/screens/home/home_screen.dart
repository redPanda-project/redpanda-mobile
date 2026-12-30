import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:redpanda/repositories/channel_repository.dart';
import 'package:redpanda/repositories/chat_state_repository.dart';
import 'package:redpanda/repositories/conversation_preview_repository.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/screens/home/chat_row.dart';
import 'package:redpanda/screens/home/first_contact.dart';
import 'package:redpanda/screens/home/home_header.dart';
import 'package:redpanda/screens/home/home_notices.dart';
import 'package:redpanda/screens/home/new_menu.dart';
import 'package:redpanda/services/channel_health.dart';
import 'package:redpanda/shared/app_theme.dart';
import 'package:redpanda/shared/widgets/crash_report_card.dart';
import 'package:redpanda/shared/widgets/message_preview.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final channelsAsync = ref.watch(contactsProvider);
    final invites = ref.watch(groupInvitesProvider);
    final groups = ref.watch(groupsProvider);
    // Nothing at all yet: the way to the first contact takes the place of the
    // list and the plus.
    final loaded =
        channelsAsync.hasValue && invites.hasValue && groups.hasValue;
    final isEmpty =
        loaded &&
        channelsAsync.requireValue.isEmpty &&
        invites.requireValue.isEmpty &&
        groups.requireValue.isEmpty;
    // The times shown ("Yesterday") are others on the next day.
    ref.watch(
      healthTickProvider.select((_) => DateUtils.dateOnly(DateTime.now())),
    );
    // Not while loading with nothing known yet: it would show and leave again.
    final hasSomething =
        (channelsAsync.value?.isNotEmpty ?? false) ||
        (invites.value?.isNotEmpty ?? false) ||
        (groups.value?.isNotEmpty ?? false) ||
        channelsAsync.hasError ||
        invites.hasError ||
        groups.hasError;
    final colors = AppColors.of(context);

    if (isEmpty) return const Scaffold(body: FirstContact());
    return Scaffold(
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const HomeHeader(),
          Expanded(
            child: SafeArea(
              top: false,
              bottom: false,
              child: channelsAsync.when(
                data: (channels) => _ChatList(channels),
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (err, stack) {
                  debugPrint('Loading the chats failed: ${err.runtimeType}');
                  return Center(
                    child: Text(
                      'Could not load your chats.',
                      style: TextStyle(color: colors.ink),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
      floatingActionButton: hasSomething ? const NewChatButton() : null,
    );
  }
}

/// Notices, open invites and every chat, the one with the newest message
/// first.
class _ChatList extends ConsumerWidget {
  final List<Channel> channels;

  const _ChatList(this.channels);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final invites = ref.watch(groupInvitesProvider).value ?? const [];
    // A group whose invite is still open and that has no key yet (the answer
    // is not sent) shows as the invite only.
    final openIds = {for (final invite in invites) invite.groupId};
    final groups = [
      for (final group in ref.watch(groupsProvider).value ?? const [])
        if (group.keyEpoch > 0 || !openIds.contains(group.groupId)) group,
    ];
    final lastMessages = ref.watch(lastMessagesProvider).value ?? const {};
    final added = ref.watch(channelTimesProvider).value ?? const {};
    final unread = ref.watch(unreadCountsProvider).value ?? const {};
    final waiting = ref.watch(waitingChatsProvider);
    final failed = ref.watch(failedChatsProvider);
    final errorColor = AppColors.of(context).error;
    final drafts = ref.watch(draftsProvider).value ?? const {};

    /// What the chat is ordered by, and its row.
    (DateTime, int, Widget) entry({
      required String id,
      required String label,
      required DateTime? created,
      bool isGroup = false,
      bool isOut = false,
      Widget? state,
    }) {
      final last = lastMessages[id];
      return (
        last?.time ?? created ?? DateTime(0),
        last?.id ?? 0,
        ChatRow(
          // By id: two chats may have the same name.
          key: ValueKey(id),
          conversationId: id,
          label: label,
          isGroup: isGroup,
          preview:
              state ??
              (failed.contains(id)
                  ? Text(
                      'Not sent',
                      style: TextStyle(
                        color: errorColor,
                        fontWeight: FontWeight.w600,
                      ),
                    )
                  : null) ??
              (drafts[id] != null && (unread[id] ?? 0) == 0
                  ? DraftPreview(drafts[id]!)
                  : LastMessagePreview(message: last)),
          time: last?.time,
          unread: unread[id] ?? 0,
          waiting: !isOut && waiting.contains(id),
          onTap: () => context.push('/chat/$id'),
        ),
      );
    }

    final chats = [
      for (final group in groups)
        entry(
          id: group.groupId,
          label: group.label,
          created: group.createdAt,
          isGroup: true,
          isOut: group.isOut,
          state: group.isOut
              ? Text(
                  (ref.watch(groupLeftProvider(group.groupId)).value ?? false)
                      ? 'You left'
                      : 'You were removed',
                )
              : group.keyEpoch == 0
              ? const Text('Waiting to join…')
              : null,
        ),
      for (final channel in channels)
        entry(id: channel.id, label: channel.label, created: added[channel.id]),
    ];
    chats.sort((a, b) {
      final byTime = b.$1.compareTo(a.$1);
      return byTime != 0 ? byTime : b.$2.compareTo(a.$2);
    });

    return ListView(
      // Room for the plus, which floats above the home indicator.
      padding: EdgeInsets.only(
        bottom: 96 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        const UpdateNotice(),
        const PlatformNotice(),
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: CrashReportCard(),
        ),
        // MS08: pending group invites first — they need a decision.
        for (final invite in invites) InviteCard(invite: invite),
        for (final chat in chats) chat.$3,
      ],
    );
  }
}
