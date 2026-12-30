import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:redpanda/services/crash_reports.dart';

/// The one-time crash report question on the home screen. Both answers look
/// the same.
class CrashReportCard extends ConsumerWidget {
  const CrashReportCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(crashReportProvider);
    if (!state.askNeeded) return const SizedBox.shrink();
    final notifier = ref.read(crashReportProvider.notifier);
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Send crash reports?', style: text.titleMedium),
              const SizedBox(height: 8),
              Text(
                'If the app hits an error, it can send the error message, the '
                'technical stack trace and basic device details (such as OS '
                'version, language, time zone and memory) to Sentry, an '
                'external error reporting service. Reports should not contain '
                'your chats. You can change this later under Peer Network '
                'Status.',
                style: text.bodySmall,
              ),
              if (state.saveFailed) ...[
                const SizedBox(height: 8),
                Text(
                  'Your choice could not be saved. No reports are being sent.',
                  style: text.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              OutlinedButton(
                key: const Key('crash-report-accept'),
                onPressed: () => notifier.setGranted(true),
                child: const Text('Send reports'),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                key: const Key('crash-report-decline'),
                onPressed: () => notifier.setGranted(false),
                child: const Text('No thanks'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
