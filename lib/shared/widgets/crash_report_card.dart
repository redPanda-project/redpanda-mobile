import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:redpanda/services/crash_reports.dart';
import 'package:redpanda/shared/app_theme.dart';

/// The one-time crash report question on the home screen. Both answers look
/// the same.
class CrashReportCard extends ConsumerWidget {
  /// A part of the page closed by a line, in place of a card.
  final bool plain;

  const CrashReportCard({super.key, this.plain = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(crashReportProvider);
    if (!state.askNeeded) return const SizedBox.shrink();
    final notifier = ref.read(crashReportProvider.notifier);
    final text = Theme.of(context).textTheme;
    final content = Padding(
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
            'your chats. You can change this later in Settings.',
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
    );
    if (plain) {
      return DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(color: AppColors.of(context).line, width: 0.5),
          ),
        ),
        child: content,
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Card(margin: EdgeInsets.zero, child: content),
    );
  }
}
