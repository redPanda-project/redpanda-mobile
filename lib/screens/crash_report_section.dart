import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:redpanda/services/crash_reports.dart';

/// The crash report switch, for the Peer Network Status screen. Shown on
/// every network; inactive in builds that cannot report.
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
      title: const Text('Crash reports to Sentry'),
      subtitle: Text(
        'Sends error messages, technical stack traces and basic device '
        'details when the app hits an error. Reports should not contain your '
        'chats.$status',
      ),
      value: state.sending,
      onChanged: state.available
          ? (value) => ref.read(crashReportProvider.notifier).setGranted(value)
          : null,
    );
  }
}
