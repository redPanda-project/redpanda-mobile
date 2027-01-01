import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:redpanda/services/backup_setting.dart';

final _included = FutureProvider.autoDispose<bool>(
  (ref) => ref.watch(backupSettingProvider).included(),
);

/// For the iPhone only.
class BackupSwitch extends ConsumerWidget {
  const BackupSwitch({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final included = ref.watch(_included).value;
    return SwitchListTile(
      title: const Text('Include chats in iPhone backup'),
      subtitle: const Text('Whoever can open the backup can read them.'),
      value: included ?? true,
      onChanged: included == null
          ? null
          : (on) async {
              final messenger = ScaffoldMessenger.of(context);
              final container = ProviderScope.containerOf(context);
              try {
                await ref.read(backupSettingProvider).setIncluded(on);
                container.invalidate(_included);
              } catch (e) {
                debugPrint('Saving a switch failed (${e.runtimeType})');
                messenger.showSnackBar(
                  const SnackBar(content: Text('Could not save this.')),
                );
              }
            },
    );
  }
}
