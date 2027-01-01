import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:redpanda/domain/network_view.dart';
import 'package:redpanda/repositories/profile_repository.dart';
import 'package:redpanda/screens/settings/backup_switch.dart';
import 'package:redpanda/screens/settings/crash_report_section.dart';
import 'package:redpanda/screens/settings/field_diagnostics_section.dart';
import 'package:redpanda/screens/settings/text_dialog.dart';
import 'package:redpanda/screens/settings/value_row.dart';
import 'package:redpanda/services/field_logging.dart';
import 'package:redpanda/services/sign_service.dart';
import 'package:redpanda/shared/app_theme.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda/shared/widgets/chat_avatar.dart';
import 'package:redpanda/shared/widgets/section_title.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

const sourceCodeUrl = 'https://github.com/redPanda-project/redpanda-mobile';

final ownNameProvider = StreamProvider<String?>(
  (ref) => ref.watch(profileRepositoryProvider).watchOwnName(),
);

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final version = appBuildName == null
        ? 'Unknown'
        : appBuildNumber == null
        ? appBuildName!
        : '$appBuildName ($appBuildNumber)';
    final text = Theme.of(context).textTheme;
    final colors = AppColors.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      // Everything is built at once: the page is short.
      body: SingleChildScrollView(
        child: SafeArea(
          top: false,
          child: ListTileTheme.merge(
            // The rows start where the section titles do.
            contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            minVerticalPadding: 6,
            minTileHeight: 48,
            titleTextStyle: text.bodyLarge!.copyWith(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: colors.ink,
            ),
            subtitleTextStyle: text.bodyMedium!.copyWith(
              fontSize: 14,
              color: colors.soft,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const _NameCard(),
                const SectionTitle('Connection'),
                const _NetworkRow(),
                const SectionTitle('Privacy'),
                const _SignSwitches(),
                if (defaultTargetPlatform == TargetPlatform.iOS)
                  const BackupSwitch(),
                const CrashReportSection(),
                const SectionTitle('For testers'),
                const FieldDiagnosticsSection(),
                SwitchListTile(
                  title: const Text('Write a log on this device'),
                  subtitle: const Text(
                    'To the device log (adb logcat), without messages or '
                    'addresses',
                  ),
                  value: ref.watch(fieldLoggingProvider),
                  onChanged: (value) =>
                      ref.read(fieldLoggingProvider.notifier).setEnabled(value),
                ),
                const SectionTitle('About'),
                ValueRow(title: 'Version', value: version),
                ListTile(
                  title: const Text('Source code'),
                  subtitle: const Text('Copy the link'),
                  trailing: const Icon(Icons.copy_outlined),
                  onTap: () async {
                    final messenger = ScaffoldMessenger.of(context);
                    await Clipboard.setData(
                      const ClipboardData(text: sourceCodeUrl),
                    );
                    messenger.showSnackBar(
                      const SnackBar(content: Text('Link copied')),
                    );
                  },
                ),
                const SizedBox(height: 16),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Read receipts and "online", each both ways.
class _SignSwitches extends ConsumerWidget {
  const _SignSwitches();

  Future<void> _set(BuildContext context, Future<void> Function() store) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await store();
    } catch (e) {
      debugPrint('Saving a switch failed (${e.runtimeType})');
      messenger.showSnackBar(
        const SnackBar(content: Text('Could not save this.')),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final switches = ref.watch(signSwitchesProvider);
    Widget row(
      String title,
      String sentence,
      bool? value,
      Future<void> Function(SignService, bool) store,
    ) => SwitchListTile(
      title: Text(title),
      subtitle: Text(sentence),
      value: value ?? false,
      onChanged: value == null
          ? null
          : (on) =>
                _set(context, () => store(ref.read(signServiceProvider), on)),
    );
    return Column(
      children: [
        row(
          'Read receipts',
          'You and your contacts see when a message was read; off, neither '
              'side sees it.',
          switches?.readReceipts,
          (signs, on) => signs.setReadReceipts(on),
        ),
        row(
          "Show when I'm online",
          'You and your contacts see when the other is or was last online; '
              'off, neither side sees it.',
          switches?.showOnline,
          (signs, on) => signs.setShowOnline(on),
        ),
      ],
    );
  }
}

/// The own picture and name; tapping changes the name.
class _NameCard extends ConsumerWidget {
  const _NameCard();

  Future<void> _change(
    BuildContext context,
    WidgetRef ref,
    String current,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final profile = ref.read(profileRepositoryProvider);
    final name = await showTextDialog(
      context,
      title: 'Change name',
      label: 'Your name',
      initial: current,
      error: (text) => text.isEmpty
          ? 'Enter a name.'
          : limitOwnName(text) != text
          ? 'Too long: at most $maxOwnNameCharacters characters, fewer with '
                'emoji.'
          : null,
    );
    if (name == null) return;
    try {
      await profile.setOwnName(name);
    } catch (e) {
      // The text of a database error carries the name.
      debugPrint('Saving the name failed: ${e.runtimeType}');
      messenger.showSnackBar(
        const SnackBar(content: Text('Could not save your name.')),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = AppColors.of(context);
    final name = ref.watch(ownNameProvider).value ?? '';
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: colors.line, width: 0.5)),
      ),
      child: ListTile(
        key: const Key('own-name'),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        leading: ChatAvatar(conversationId: '', label: name, size: 56),
        title: Text(
          name,
          style: TextStyle(
            fontSize: 21,
            fontWeight: FontWeight.w600,
            color: colors.ink,
          ),
        ),
        subtitle: const Text('Your contacts see this name'),
        onTap: () => _change(context, ref, name),
      ),
    );
  }
}

class _NetworkRow extends ConsumerWidget {
  const _NetworkRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = switch (ref.watch(connectionStatusProvider).value) {
      ConnectionStatus.connected => connectedNodesText(
        splitNodes(
          ref.watch(peerStatsSnapshotProvider).value,
          online: true,
        ).connected.length,
      ),
      ConnectionStatus.connecting || null => 'Connecting…',
      ConnectionStatus.offline || ConnectionStatus.disconnected => 'Offline',
    };
    return ListTile(
      title: const Text('Network'),
      subtitle: Text(state),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => context.push('/network'),
    );
  }
}
