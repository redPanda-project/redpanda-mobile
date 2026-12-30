import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:redpanda/database/database.dart';
import 'package:go_router/go_router.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/services/group_service.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart'
    show GroupChangeResult, maxNewGroupMembers;

/// Member list plus admin controls (rename / remove members / leave) for
/// one group (MS08).
class GroupInfoScreen extends ConsumerWidget {
  final String groupId;

  const GroupInfoScreen({super.key, required this.groupId});

  Future<void> _rename(BuildContext context, WidgetRef ref) async {
    final group = await ref.read(groupRepositoryProvider).getGroup(groupId);
    if (group == null || !context.mounted) return;
    final newName = await showDialog<String>(
      context: context,
      builder: (context) => _RenameGroupDialog(initialName: group.label),
    );
    if (newName == null || newName.isEmpty || newName == group.label) return;
    try {
      final result = await ref
          .read(groupServiceProvider)
          .renameGroup(groupId, newName);
      if (result == GroupChangeResult.tooLarge) {
        throw StateError('this group is too large for the change');
      }
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Rename failed: $e')));
    }
  }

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
        title: Text('Remove $displayName?'),
        content: const Text(
          'The group key is rotated — the removed member cannot read new '
          'messages.',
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
    if (confirmed != true) return;
    try {
      final result = await ref
          .read(groupServiceProvider)
          .removeMember(groupId, memberId);
      if (result != GroupChangeResult.tooLarge || !context.mounted) return;
      final consequence = stuck
          ? 'Nothing was changed, and $displayName stays a member.'
          : 'Nothing was changed; the group keeps working, and $displayName '
                'stays a member and can still read new messages.';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 10),
          content: Text(
            'Could not remove $displayName: this group is too large '
            '($memberCount members). '
            '$consequence '
            'To continue without them, create a new group with up to '
            '$maxNewGroupMembers members.',
          ),
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Remove failed: $e')));
    }
  }

  /// Whether to leave although the others cannot be told.
  Future<bool> _askToLeaveUntold(BuildContext context) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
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

  Future<void> _leave(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Leave group?'),
        content: const Text(
          'The group and its messages are deleted from this device. This '
          'cannot be undone. Other members keep their copies.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Leave'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    final service = ref.read(groupServiceProvider);
    GroupChangeResult result;
    try {
      result = await service.leaveGroup(groupId);
      if (result == GroupChangeResult.tooLarge) {
        if (!context.mounted || !await _askToLeaveUntold(context)) return;
        result = await service.leaveGroup(groupId, untold: true);
      }
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Leave failed: $e')));
      return;
    }
    if (!context.mounted) return;
    final stays = result == GroupChangeResult.lastAdmin
        ? 'Make someone else admin first.'
        : null;
    if (stays != null || result == GroupChangeResult.queued) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(stays ?? 'Could not leave yet. It finishes by itself.'),
        ),
      );
    }
    if (stays == null) context.go('/');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final membersAsync = ref.watch(groupMembersProvider(groupId));
    final groupsAsync = ref.watch(groupsProvider);
    final group = groupsAsync.value
        ?.where((g) => g.groupId == groupId)
        .firstOrNull;
    final isAdmin = group?.isAdmin ?? false;
    final names = ref.watch(groupNamesProvider(groupId)).value;
    String nameOf(GroupMemberRow m) => names?.of(m.memberId) ?? m.displayName;
    final stuck =
        isAdmin && group != null && GroupRepository.isKeyChangeStuck(group);

    return Scaffold(
      appBar: AppBar(
        title: Text(group?.label ?? 'Group'),
        actions: [
          if (isAdmin)
            IconButton(
              icon: const Icon(Icons.edit),
              onPressed: () => _rename(context, ref),
            ),
        ],
      ),
      body: membersAsync.when(
        data: (members) => ListView(
          children: [
            if (group != null)
              ListTile(
                leading: const Icon(Icons.key),
                title: Text('Key epoch ${group.keyEpoch}'),
                subtitle: Text(
                  group.keyEpoch == 0
                      ? 'Waiting for the group key…'
                      : '${members.length} member(s)',
                ),
              ),
            if (stuck)
              const ListTile(
                leading: Icon(Icons.warning, color: Colors.orange),
                title: Text(
                  'This group is too large for its last key change. Messages '
                  'no longer reach the other members. Removing a member may '
                  'help; otherwise create a new group with up to '
                  '$maxNewGroupMembers members.',
                ),
              ),
            const Divider(),
            for (final member in members)
              ListTile(
                leading: CircleAvatar(
                  child: Text(
                    nameOf(member).isNotEmpty
                        ? nameOf(member)[0].toUpperCase()
                        : '?',
                  ),
                ),
                title: Text(
                  member.memberId == group?.myMemberId
                      ? '${nameOf(member)} (you)'
                      : nameOf(member),
                ),
                subtitle: Text(
                  GroupRepository.memberToInfo(member).isAdmin
                      ? 'Admin'
                      : 'Member',
                ),
                trailing:
                    isAdmin &&
                        member.memberId != group?.myMemberId &&
                        !GroupRepository.memberToInfo(member).isAdmin
                    ? IconButton(
                        icon: const Icon(Icons.person_remove),
                        onPressed: () => _removeMember(
                          context,
                          ref,
                          member.memberId,
                          nameOf(member),
                          members.length,
                          stuck,
                        ),
                      )
                    : null,
              ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.logout, color: Colors.red),
              title: const Text(
                'Leave group',
                style: TextStyle(color: Colors.red),
              ),
              onTap: () => _leave(context, ref),
            ),
          ],
        ),
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error: $e')),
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
    final nameError = GroupService.nameError(_controller.text.trim());
    return AlertDialog(
      title: const Text('Rename group'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: GroupService.maxNameLength,
        decoration: InputDecoration(errorText: nameError, errorMaxLines: 2),
        onChanged: (_) => setState(() {}),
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
