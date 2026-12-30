import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/services/group_service.dart';
import 'package:redpanda/shared/app_theme.dart';
import 'package:redpanda/shared/providers.dart';

/// Said on the page of the first contact while the crypto policy in effect
/// leaves this release without a usable suite; the overview says it below its
/// title.
class UpdateNotice extends ConsumerWidget {
  const UpdateNotice({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(cryptoPolicyStatusProvider).value;
    if (status == null || !status.updateRequired) {
      return const SizedBox.shrink();
    }
    return const _Notice(Icons.system_update, 'Update required');
  }
}

/// T26 (foreground-only reception UX): on iOS there is no push and no
/// background fetch (deliberate decision, 2026-07-15) — messages arrive only
/// while the app is open. Say so instead of letting users wonder.
/// The resume catch-up (client.onResume) makes reopening pull mail within
/// seconds.
class PlatformNotice extends StatelessWidget {
  /// A line on the ground in place of the card on orange.
  final bool plain;

  const PlatformNotice({super.key, this.plain = false});

  @override
  Widget build(BuildContext context) {
    if (kIsWeb || !Platform.isIOS) return const SizedBox.shrink();
    return _Notice(
      Icons.info_outline,
      'Messages are received only while the app is open.',
      plain: plain,
    );
  }
}

class _Notice extends StatelessWidget {
  final IconData icon;
  final String text;
  final bool plain;

  const _Notice(this.icon, this.text, {this.plain = false});

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final content = Padding(
      padding: EdgeInsets.symmetric(horizontal: plain ? 16 : 14, vertical: 12),
      child: Row(
        children: [
          Icon(icon, size: 18, color: colors.accent),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 14, color: colors.ink),
            ),
          ),
        ],
      ),
    );
    if (plain) return _Lined(content);
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: content,
    );
  }
}

/// [child] with a line below it.
class _Lined extends StatelessWidget {
  final Widget child;

  const _Lined(this.child);

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      border: Border(
        bottom: BorderSide(color: AppColors.of(context).line, width: 0.5),
      ),
    ),
    child: child,
  );
}

/// A pending group invite with its two answers.
class InviteCard extends ConsumerWidget {
  final GroupInviteRow invite;

  const InviteCard({super.key, required this.invite});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = AppColors.of(context);
    return _Lined(
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
        child: Row(
          children: [
            Icon(Icons.group_add_outlined, color: colors.accent),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    invite.groupName,
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: colors.ink,
                    ),
                  ),
                  Text(
                    'Group invite',
                    style: TextStyle(fontSize: 14, color: colors.soft),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Join',
              icon: Icon(Icons.check, color: colors.online),
              onPressed: () async {
                final messenger = ScaffoldMessenger.of(context);
                try {
                  await ref
                      .read(groupServiceProvider)
                      .acceptInvite(invite.groupId);
                } catch (e) {
                  // The text of a database error carries the names.
                  debugPrint('Joining the group failed: ${e.runtimeType}');
                  messenger.showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Could not join the group yet, please try again.',
                      ),
                    ),
                  );
                }
              },
            ),
            IconButton(
              tooltip: 'Decline',
              icon: Icon(Icons.close, color: colors.warn),
              onPressed: () =>
                  ref.read(groupServiceProvider).dismissInvite(invite.groupId),
            ),
          ],
        ),
      ),
    );
  }
}
