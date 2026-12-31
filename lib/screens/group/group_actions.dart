import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/services/group_service.dart';
import 'package:redpanda/shared/app_theme.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart'
    show GroupChangeResult, maxNewGroupMembers;

/// What a chat or screen says once this device is out of the group.
String groupOutText({required bool left}) =>
    left ? 'You left this group' : 'You were removed from this group';

/// Said when a change does not fit a group of [members].
String groupTooLargeText(int members) =>
    'This group is too large for this change ($members members). Nothing was '
    'changed. You can create a new group with up to $maxNewGroupMembers '
    'members.';

/// Asks for [change] and says in a snack bar why it did not happen. False
/// then.
Future<bool> runGroupChange(
  BuildContext context,
  Future<GroupChangeResult> Function() change, {
  required String failed,
  required String tooLarge,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  String? problem;
  try {
    problem = switch (await change()) {
      GroupChangeResult.tooLarge => tooLarge,
      GroupChangeResult.lastAdmin => 'Make someone else admin first.',
      GroupChangeResult.notAdmin => 'You are no longer an admin of this group.',
      GroupChangeResult.done ||
      GroupChangeResult.queued ||
      GroupChangeResult.nothingToDo => null,
    };
  } catch (e) {
    // The text of a database error carries the names.
    debugPrint('Group change failed: ${e.runtimeType}');
    problem = failed;
  }
  if (problem != null && messenger.mounted) {
    messenger.showSnackBar(
      SnackBar(duration: const Duration(seconds: 10), content: Text(problem)),
    );
  }
  return problem == null;
}

/// The one-time suggestion to have a second admin. "Not now", a choice made or
/// cancelled ends it; a failed one does not.
class SecondAdminCard extends ConsumerWidget {
  final String groupId;

  const SecondAdminCard({super.key, required this.groupId});

  /// Over the context of the screen: the card may be gone meanwhile.
  static Future<void> _choose(
    BuildContext context,
    GroupRepository groups,
    GroupService service,
    String groupId,
  ) async {
    final group = await groups.getGroup(groupId);
    final members = await groups.getMembers(groupId);
    if (group == null || !context.mounted) return;
    final names = ProviderScope.containerOf(
      context,
    ).read(groupNamesProvider(groupId)).value;
    final chosen = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Choose a second admin'),
        children: [
          for (final member in members)
            if (member.memberId != group.myMemberId)
              SimpleDialogOption(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 14,
                ),
                onPressed: () => Navigator.pop(context, member.memberId),
                child: Text(
                  names?.of(member.memberId) ?? member.displayName,
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
              ),
        ],
      ),
    );
    if (chosen == null) return groups.noteSecondAdminSuggested(groupId);
    if (!context.mounted) return;
    final done = await runGroupChange(
      context,
      () => service.setAdmin(groupId, chosen, true),
      failed: 'Could not add the admin. Please try again.',
      tooLarge: groupTooLargeText(members.length),
    );
    if (done) await groups.noteSecondAdminSuggested(groupId);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final screen = Navigator.of(context).context;
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      color: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: AppColors.of(context).line),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 8, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.only(right: 8),
              child: Text(
                'Add a second admin? If you lose this phone, nobody else can '
                'manage the group.',
              ),
            ),
            OverflowBar(
              alignment: MainAxisAlignment.end,
              overflowAlignment: OverflowBarAlignment.end,
              children: [
                TextButton(
                  onPressed: () => ref
                      .read(groupRepositoryProvider)
                      .noteSecondAdminSuggested(groupId),
                  child: const Text('Not now'),
                ),
                TextButton(
                  onPressed: () => _choose(
                    screen,
                    ref.read(groupRepositoryProvider),
                    ref.read(groupServiceProvider),
                    groupId,
                  ),
                  child: const Text('Choose'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
