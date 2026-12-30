import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:redpanda/repositories/channel_repository.dart';
import 'package:redpanda/repositories/conversation_preview_repository.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/services/channel_health.dart';
import 'package:redpanda/services/crash_reports.dart';
import 'package:redpanda/services/group_service.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda/shared/widgets/connection_status_badge.dart';
import 'package:redpanda/shared/widgets/crash_report_card.dart';
import 'package:redpanda/shared/widgets/field_diagnostics_indicator.dart';
import 'package:redpanda/shared/widgets/glass_backdrop.dart';
import 'package:redpanda/shared/widgets/glass_surface.dart';
import 'package:redpanda/shared/widgets/message_preview.dart';

/// Traffic-light health indicator for one channel tile. Green: everything
/// runs; amber: working with limitations (queued sends, stale mailbox
/// check, missing counterpart mailbox); red: needs attention. Details on the
/// channel status page (info button in the chat).
class _ChannelHealthDot extends ConsumerWidget {
  final String conversationId;

  const _ChannelHealthDot({required this.conversationId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final health = ref.watch(channelHealthProvider(conversationId));
    final (color, label) = switch (health.level) {
      ChannelHealthLevel.healthy => (Colors.green, 'Channel healthy'),
      ChannelHealthLevel.degraded => (
        Colors.amber,
        'Channel working with limitations',
      ),
      ChannelHealthLevel.problem => (Colors.red, 'Channel needs attention'),
      ChannelHealthLevel.unknown => (Colors.grey, 'Channel status unknown'),
    };
    return Semantics(
      label: label,
      child: Tooltip(
        message: label,
        child: Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
      ),
    );
  }
}

/// Floating, blurred top bar (glass chrome): the channel list scrolls
/// beneath it (`extendBodyBehindAppBar`) instead of sitting under a flat
/// opaque Material app bar.
class _GlassTopBar extends StatelessWidget implements PreferredSizeWidget {
  const _GlassTopBar();

  @override
  Size get preferredSize => const Size.fromHeight(64);

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: GlassSurface(
          borderRadius: BorderRadius.circular(24),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  "RedPanda",
                  style: Theme.of(
                    context,
                  ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              const FieldDiagnosticsIndicator(),
              const ConnectionStatusBadge(),
            ],
          ),
        ),
      ),
    );
  }
}

/// Floating capsule replacing the old three-FAB stack: one glass pill with
/// the same three actions (join by QR, create group, create channel).
class _GlassActionCapsule extends StatelessWidget {
  const _GlassActionCapsule();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      minimum: const EdgeInsets.only(bottom: 8),
      child: GlassSurface(
        borderRadius: BorderRadius.circular(999),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: 'Join channel',
              icon: const Icon(Icons.qr_code_scanner),
              onPressed: () => context.push('/channels/join'),
            ),
            IconButton(
              tooltip: 'Create group',
              icon: const Icon(Icons.group_add),
              onPressed: () => context.push('/groups/create'),
            ),
            Container(
              margin: const EdgeInsets.only(left: 4),
              decoration: BoxDecoration(
                color: scheme.primary,
                shape: BoxShape.circle,
              ),
              child: IconButton(
                tooltip: 'Create channel',
                icon: Icon(Icons.add, color: scheme.onPrimary),
                onPressed: () => context.push('/channels/create'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  /// Said while the crypto policy in effect leaves this release without a
  /// usable suite.
  Widget _updateNotice(BuildContext context, WidgetRef ref) {
    final status = ref.watch(cryptoPolicyStatusProvider).value;
    if (status == null || !status.updateRequired) {
      return const SizedBox.shrink();
    }
    return _notice(context, Icons.system_update, 'Update required');
  }

  /// T26 (foreground-only reception UX): on iOS there is no push and no
  /// background fetch (deliberate decision, 2026-07-15) — messages arrive
  /// only while the app is open. Say so instead of letting users wonder.
  /// The resume catch-up (client.onResume) makes reopening pull mail
  /// within seconds.
  Widget _platformNotice(BuildContext context) {
    if (kIsWeb || !Platform.isIOS) return const SizedBox.shrink();
    return _notice(
      context,
      Icons.info_outline,
      'Messages are received only while the app is open.',
    );
  }

  Widget _notice(BuildContext context, IconData icon, String text) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(14),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            Icon(icon, size: 16, color: scheme.primary),
            const SizedBox(width: 8),
            Expanded(child: Text(text, style: const TextStyle(fontSize: 12))),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // using channelsProvider from channel_repository.dart
    final channelsAsync = ref.watch(channelsProvider);
    final invites = ref.watch(groupInvitesProvider).value ?? const [];
    // A group whose invite is still open and that has no key yet (the answer
    // is not sent) shows as the invite only.
    final openIds = {for (final invite in invites) invite.groupId};
    final groups = [
      for (final group in ref.watch(groupsProvider).value ?? const [])
        if (group.keyEpoch > 0 || !openIds.contains(group.groupId)) group,
    ];
    final lastMessages = ref.watch(lastMessagesProvider).value ?? const {};
    final insets = MediaQuery.paddingOf(context);
    final topInset = insets.top;
    // The action capsule floats over the list and moves up by the bottom
    // inset (home indicator), so the list has to.
    final listBottom = 96 + insets.bottom;
    final askCrashReports = ref.watch(
      crashReportProvider.select((s) => s.askNeeded),
    );

    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: const _GlassTopBar(),
      body: GlassBackdrop(
        child: channelsAsync.when(
          data: (channels) {
            if (channels.isEmpty && groups.isEmpty && invites.isEmpty) {
              final empty = Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.perm_contact_calendar_outlined,
                      size: 64,
                      color: Colors.grey[400],
                    ),
                    const SizedBox(height: 16),
                    Text(
                      "No channels yet",
                      style: TextStyle(color: Colors.grey[600]),
                    ),
                  ],
                ),
              );
              // With the question open everything has to scroll: on small
              // screens or with large text it does not fit at once.
              if (askCrashReports) {
                return ListView(
                  padding: EdgeInsets.fromLTRB(0, topInset + 76, 0, listBottom),
                  children: [
                    _updateNotice(context, ref),
                    const CrashReportCard(),
                    const SizedBox(height: 32),
                    empty,
                  ],
                );
              }
              return Stack(
                children: [
                  empty,
                  Padding(
                    padding: EdgeInsets.only(top: topInset + 76),
                    child: _updateNotice(context, ref),
                  ),
                ],
              );
            }
            return ListView(
              padding: EdgeInsets.fromLTRB(0, topInset + 76, 0, listBottom),
              children: [
                _updateNotice(context, ref),
                _platformNotice(context),
                const CrashReportCard(),
                // MS08: pending group invites first — they need a decision.
                for (final invite in invites)
                  Container(
                    margin: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 4,
                    ),
                    child: GlassSurface(
                      borderRadius: BorderRadius.circular(18),
                      padding: EdgeInsets.zero,
                      blurSigma: 16,
                      child: ListTile(
                        leading: const CircleAvatar(
                          child: Icon(Icons.group_add),
                        ),
                        title: Text(invite.groupName),
                        subtitle: const Text('Group invite'),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(
                                Icons.check,
                                color: Colors.green,
                              ),
                              onPressed: () async {
                                final messenger = ScaffoldMessenger.of(context);
                                try {
                                  await ref
                                      .read(groupServiceProvider)
                                      .acceptInvite(invite.groupId);
                                } catch (e) {
                                  debugPrint('Joining the group failed: $e');
                                  messenger.showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                        'Could not join the group yet, please '
                                        'try again.',
                                      ),
                                    ),
                                  );
                                }
                              },
                            ),
                            IconButton(
                              icon: const Icon(Icons.close, color: Colors.red),
                              onPressed: () => ref
                                  .read(groupServiceProvider)
                                  .dismissInvite(invite.groupId),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                for (final group in groups)
                  Container(
                    margin: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 4,
                    ),
                    child: GlassSurface(
                      borderRadius: BorderRadius.circular(18),
                      padding: EdgeInsets.zero,
                      blurSigma: 16,
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: Theme.of(
                            context,
                          ).colorScheme.secondaryContainer,
                          child: const Icon(Icons.group),
                        ),
                        title: Text(group.label),
                        subtitle: group.isOut
                            ? Text(
                                (ref
                                            .watch(
                                              groupLeftProvider(group.groupId),
                                            )
                                            .value ??
                                        false)
                                    ? 'You left'
                                    : 'You were removed',
                              )
                            : group.keyEpoch == 0
                            ? const Text('Waiting to join…')
                            : LastMessagePreview(
                                message: lastMessages[group.groupId],
                              ),
                        onTap: () {
                          context.push('/chat/${group.groupId}');
                        },
                      ),
                    ),
                  ),
                for (final channel in channels)
                  Container(
                    margin: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 4,
                    ),
                    child: GlassSurface(
                      borderRadius: BorderRadius.circular(18),
                      padding: EdgeInsets.zero,
                      blurSigma: 16,
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: Theme.of(
                            context,
                          ).colorScheme.primaryContainer,
                          child: Text(channel.label[0].toUpperCase()),
                        ),
                        title: Text(channel.label),
                        subtitle: LastMessagePreview(
                          message: lastMessages[channel.id],
                        ),
                        trailing: _ChannelHealthDot(conversationId: channel.id),
                        onTap: () {
                          context.push('/chat/${channel.id}');
                        },
                      ),
                    ),
                  ),
              ],
            );
          },
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (err, stack) {
            debugPrint('Loading the chats failed: $err');
            return const Center(child: Text('Could not load your chats.'));
          },
        ),
      ),
      floatingActionButton: const _GlassActionCapsule(),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
    );
  }
}
