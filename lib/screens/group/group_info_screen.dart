import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:redpanda/database/database.dart';
import 'package:go_router/go_router.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/screens/group/group_actions.dart';
import 'package:redpanda/services/group_service.dart';
import 'package:redpanda/shared/app_theme.dart';
import 'package:redpanda/shared/widgets/chat_avatar.dart';
import 'package:redpanda/shared/widgets/section_title.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart'
    show GroupChangeResult, maxNewGroupMembers;

/// Member list plus admin controls (rename, admins, remove members) and
/// leaving for one group (MS08).
class GroupInfoScreen extends ConsumerStatefulWidget {
  final String groupId;

  const GroupInfoScreen({super.key, required this.groupId});

  @override
  ConsumerState<GroupInfoScreen> createState() => _GroupInfoScreenState();
}

class _GroupInfoScreenState extends ConsumerState<GroupInfoScreen> {
  String get groupId => widget.groupId;

  /// From the tap on "Leave group" or "Delete group" until it is dealt with.
  bool _leaveTapped = false;

  Future<void> _rename(BuildContext context, WidgetRef ref) async {
    final group = await ref.read(groupRepositoryProvider).getGroup(groupId);
    if (group == null || !context.mounted) return;
    final newName = await showDialog<String>(
      context: context,
      builder: (context) => _RenameGroupDialog(initialName: group.label),
    );
    if (newName == null || newName.isEmpty || newName == group.label) return;
    final members = await ref.read(groupRepositoryProvider).getMembers(groupId);
    if (!context.mounted) return;
    await runGroupChange(
      context,
      () => ref.read(groupServiceProvider).renameGroup(groupId, newName),
      failed: 'Could not rename the group. Please try again.',
      tooLarge: groupTooLargeText(members.length),
    );
  }

  Future<void> _setAdmin(
    BuildContext context,
    WidgetRef ref,
    String memberId,
    bool admin,
    int memberCount,
  ) => runGroupChange(
    context,
    () => ref.read(groupServiceProvider).setAdmin(groupId, memberId, admin),
    failed: 'Could not change the admin. Please try again.',
    tooLarge: groupTooLargeText(memberCount),
  );

  Future<void> _removeMember(
    BuildContext context,
    WidgetRef ref,
    String memberId,
    String displayName,
    int memberCount,
    bool stuck,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text('Remove $displayName?'),
        content: const Text(
          'They can no longer read new messages or write to the group.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    final consequence = stuck
        ? 'Nothing was changed, and $displayName stays a member.'
        : 'Nothing was changed; the group keeps working, and $displayName '
              'stays a member and can still read new messages.';
    await runGroupChange(
      context,
      () => ref.read(groupServiceProvider).removeMember(groupId, memberId),
      failed: 'Could not remove $displayName. Please try again.',
      tooLarge:
          'Could not remove $displayName: this group is too large '
          '($memberCount members). '
          '$consequence '
          'To continue without them, create a new group with up to '
          '$maxNewGroupMembers members.',
    );
  }

  /// The last admin of a group with others has to name a successor first.
  Future<void> _refuseLeave(BuildContext context) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: const Text('Make someone else admin first'),
      content: const Text('Then you can leave the group.'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('OK'),
        ),
      ],
    ),
  );

  /// Further taps do nothing while one is being dealt with.
  Future<void> _once(Future<void> Function() tapped) async {
    if (_leaveTapped) return;
    _leaveTapped = true;
    try {
      await tapped();
    } finally {
      _leaveTapped = false;
    }
  }

  /// Refuses where a successor has to be named, else asks to leave.
  Future<void> _tapLeave(BuildContext context, WidgetRef ref) async {
    final service = ref.read(groupServiceProvider);
    final refused = await service.mustNameAdminFirst(groupId);
    if (!context.mounted) return;
    if (refused) return _refuseLeave(context);
    final noAdmin = await service.leavesNoAdmin(groupId);
    final tellsFirst = await service.tellsOthersFirst(groupId);
    if (!context.mounted) return;
    await _leave(
      context,
      ref,
      isOut: false,
      noAdmin: noAdmin,
      tellsFirst: tellsFirst,
    );
  }

  /// Whether to leave although the others cannot be told.
  Future<bool> _askToLeaveUntold(BuildContext context) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: const Text('Leave without telling the others?'),
          content: const Text(
            'This group is too large to tell them that you left, so they will '
            'still see you as a member. The group and its messages are '
            'deleted from this device. This cannot be undone.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Leave anyway'),
            ),
          ],
        ),
      ) ??
      false;

  /// Leaves the group, or deletes it once [isOut]. [unconfirmed]: the others
  /// may not have the own leave. [noAdmin]: the group is left without one.
  /// [tellsFirst]: the group stays until the others are told of the leave.
  Future<void> _leave(
    BuildContext context,
    WidgetRef ref, {
    required bool isOut,
    bool unconfirmed = false,
    bool noAdmin = false,
    bool tellsFirst = false,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(isOut ? 'Delete group?' : 'Leave group?'),
        content: Text(
          '${tellsFirst ? 'You leave the group. It is deleted from this '
                    'device once the others know.' : 'The group and its messages are deleted from this '
                    'device. This cannot be undone. Other members keep their '
                    'copies.'}'
          '${unconfirmed ? ' The others may not know yet that you left.' : ''}'
          '${noAdmin ? ' Nobody will be able to manage it afterwards.' : ''}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(isOut ? 'Delete' : 'Leave'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    var result = GroupChangeResult.done;
    try {
      final service = ref.read(groupServiceProvider);
      if (isOut) {
        final messenger = ScaffoldMessenger.of(context);
        if (!await service.deleteGroup(groupId)) {
          if (messenger.mounted) {
            messenger.showSnackBar(
              const SnackBar(content: Text('You are back in this group')),
            );
          }
          return;
        }
      } else {
        result = await service.leaveGroup(groupId);
        if (result == GroupChangeResult.tooLarge) {
          if (!context.mounted || !await _askToLeaveUntold(context)) return;
          result = await service.leaveGroup(groupId, untold: true);
        }
      }
    } catch (e) {
      // The text of a database error carries the names.
      debugPrint('Leaving the group failed: ${e.runtimeType}');
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Could not ${isOut ? 'delete' : 'leave'} the group. '
            'Please try again.',
          ),
        ),
      );
      return;
    }
    if (!context.mounted) return;
    // Another admin may have gone since the screen was built.
    if (result == GroupChangeResult.lastAdmin) return _refuseLeave(context);
    if (result == GroupChangeResult.queued) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not leave yet. It finishes by itself.'),
        ),
      );
    }
    context.go('/');
  }

  @override
  Widget build(BuildContext context) {
    final membersAsync = ref.watch(groupMembersProvider(groupId));
    final groupsAsync = ref.watch(groupsProvider);
    final group = groupsAsync.value
        ?.where((g) => g.groupId == groupId)
        .firstOrNull;
    final isOut = group?.isOut ?? false;
    final isAdmin = (group?.isAdmin ?? false) && !isOut;
    final left =
        isOut && (ref.watch(groupLeftProvider(groupId)).value ?? false);
    final leaving = ref.watch(groupLeavingProvider(groupId)).value ?? false;
    final behind = {
      if (group?.behind case final json?) ...(jsonDecode(json) as List),
    };
    final names = ref.watch(groupNamesProvider(groupId)).value;
    String nameOf(GroupMemberRow m) => names?.of(m.memberId) ?? m.displayName;
    bool adminEntry(GroupMemberRow m) =>
        GroupRepository.memberToInfo(m).isAdmin;
    final stuck =
        isAdmin && group != null && GroupRepository.isKeyChangeStuck(group);

    return Scaffold(
      appBar: AppBar(
        title: Text(group?.label ?? 'Group'),
        actions: [
          if (isAdmin)
            IconButton(
              icon: const Icon(Icons.edit_outlined),
              tooltip: 'Rename group',
              onPressed: () => _rename(context, ref),
            ),
        ],
      ),
      body: membersAsync.when(
        data: (members) {
          final admins = members.where(adminEntry).length;
          Widget? menu(GroupMemberRow member) {
            final self = member.memberId == group?.myMemberId;
            final admin = adminEntry(member);
            if (!isAdmin || self && (!admin || admins < 2)) return null;
            return PopupMenuButton<VoidCallback>(
              tooltip: 'Options for ${nameOf(member)}',
              onSelected: (action) => action(),
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: () => _setAdmin(
                    context,
                    ref,
                    member.memberId,
                    !admin,
                    members.length,
                  ),
                  child: Text(admin ? 'Remove as admin' : 'Make admin'),
                ),
                if (!self)
                  PopupMenuItem(
                    value: () => _removeMember(
                      context,
                      ref,
                      member.memberId,
                      nameOf(member),
                      members.length,
                      stuck,
                    ),
                    child: const Text('Remove from group'),
                  ),
              ],
            );
          }

          return ListView(
            children: [
              if (group != null)
                ListTile(
                  leading: const Icon(Icons.group_outlined),
                  title: Text(
                    isOut
                        ? groupOutText(left: left)
                        : group.keyEpoch == 0
                        ? 'Waiting to join…'
                        : members.length == 1
                        ? '1 member'
                        : '${members.length} members',
                  ),
                ),
              if (group != null && group.hasQueued && !isOut && !leaving)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.schedule),
                  title: Text(
                    'Not done yet. It finishes by itself.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              if (stuck)
                ListTile(
                  leading: Icon(
                    Icons.warning_amber_outlined,
                    color: AppColors.of(context).attention,
                  ),
                  title: const Text(
                    'This group is too large for the last change. New '
                    'messages no longer reach the other members. Removing a '
                    'member may help; otherwise create a new group with up to '
                    '$maxNewGroupMembers members.',
                  ),
                ),
              const SectionTitle('Members'),
              // Out of the group, the own entry may still be listed.
              for (final member in members.where(
                (m) => !isOut || m.memberId != group?.myMemberId,
              ))
                ListTile(
                  leading: ChatAvatar(
                    conversationId: member.memberId,
                    label: nameOf(member),
                    size: 44,
                  ),
                  title: Text(
                    member.memberId == group?.myMemberId
                        ? '${nameOf(member)} (you)'
                        : nameOf(member),
                  ),
                  subtitle: Text(
                    [
                      adminEntry(member) ? 'Admin' : 'Member',
                      if (!isOut &&
                          member.memberId != group?.myMemberId &&
                          behind.contains(member.memberId))
                        'May need to update the app',
                    ].join('\n'),
                  ),
                  trailing: menu(member),
                ),
              const Divider(),
              if (leaving && !isOut)
                const ListTile(
                  leading: Icon(Icons.logout),
                  title: Text('Leaving…'),
                )
              else
                ListTile(
                  leading: Icon(
                    isOut ? Icons.delete_outline : Icons.logout,
                    color: AppColors.of(context).error,
                  ),
                  title: Text(
                    isOut ? 'Delete group' : 'Leave group',
                    style: TextStyle(color: AppColors.of(context).error),
                  ),
                  onTap: () => _once(
                    () => isOut
                        ? _leave(
                            context,
                            ref,
                            isOut: true,
                            unconfirmed: leaving,
                          )
                        : _tapLeave(context, ref),
                  ),
                ),
            ],
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => const Center(child: Text('Could not load the group.')),
      ),
    );
  }
}

/// Rename dialog with its own [State], so the [TextEditingController] is
/// disposed by the framework when the dialog's element unmounts.
///
/// Disposing it right after `showDialog` resolves would be too early:
/// `Navigator.pop` completes the future immediately, but the `TextField`
/// subtree stays mounted through the exit transition and can still touch the
/// controller (e.g. `clearComposing()` on focus loss with an active IME
/// composing region).
class _RenameGroupDialog extends StatefulWidget {
  final String initialName;

  const _RenameGroupDialog({required this.initialName});

  @override
  State<_RenameGroupDialog> createState() => _RenameGroupDialogState();
}

class _RenameGroupDialogState extends State<_RenameGroupDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialName,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: _controller,
      builder: (context, value, _) =>
          _dialog(GroupService.nameError(value.text.trim())),
    );
  }

  Widget _dialog(String? nameError) {
    return AlertDialog(
      scrollable: true,
      title: const Text('Rename group'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: GroupService.maxNameLength,
        decoration: InputDecoration(errorText: nameError, errorMaxLines: 2),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: nameError != null
              ? null
              : () => Navigator.pop(context, _controller.text.trim()),
          child: const Text('Rename'),
        ),
      ],
    );
  }
}
