import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:redpanda/services/crash_reports.dart';

/// The crash report switch of the settings. Shown on every network; inactive in
/// builds that cannot report.
class CrashReportSection extends ConsumerWidget {
  const CrashReportSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(crashReportProvider);
    final status = !state.available
        ? '\nThis build does not send reports (release builds only).'
        : state.saveFailed
        ? '\nCould not save your choice. Please check this again after '
              'restarting the app.'
        : '';
    return SwitchListTile(
      key: const Key('crash-report-switch'),
      title: const Text('Send crash reports'),
      subtitle: Text(
        'Technical error and device details, sent to Sentry. They should not '
        'contain your chats.$status',
      ),
      value: state.sending,
      onChanged: state.available
          ? (value) => ref.read(crashReportProvider.notifier).setGranted(value)
          : null,
    );
  }
}
