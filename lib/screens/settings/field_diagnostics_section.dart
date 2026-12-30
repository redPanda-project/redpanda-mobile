import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:redpanda/screens/settings/text_dialog.dart';
import 'package:redpanda/screens/settings/value_row.dart';
import 'package:redpanda/services/field_diagnostics.dart';

const _fullText =
    'Testnet only. Sends this device\'s connection, mailbox and message events '
    'to Sentry — including mailbox ids, message ids, node ids and addresses in '
    'clear text — under the name of this device. Events already handed to '
    'Sentry may still go out for a few seconds after switching off.';

/// T180: the "Send diagnostics" switch and the device name of the settings.
/// Renders nothing when the network gate is closed (any network other than the
/// testnet).
class FieldDiagnosticsSection extends ConsumerWidget {
  const FieldDiagnosticsSection({super.key});

  /// Switching on is asked for once more, with everything that is sent.
  Future<bool> _confirm(BuildContext context) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: const Text('Send diagnostics?'),
          content: const Text(_fullText),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Turn on'),
            ),
          ],
        ),
      ) ??
      false;

  void _showText(BuildContext context) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: const Text('Send diagnostics'),
      content: const Text(_fullText),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(fieldDiagnosticsProvider);
    if (!state.available) return const SizedBox.shrink();
    final notifier = ref.read(fieldDiagnosticsProvider.notifier);
    final status = !state.enabled
        ? ''
        : state.uploadsActive
        ? '\n${state.buffered} waiting, ${state.uploaded} sent, '
              '${state.uploadFailures} failed attempts'
        : '\n${state.buffered} recorded — this build does not upload '
              '(release builds only)';
    return Column(
      children: [
        // A tap on the text shows what is sent; only the switch changes it.
        ListTile(
          title: const Text('Send diagnostics'),
          subtitle: Text(
            'Connection details with ids and addresses, sent to Sentry$status',
          ),
          onTap: () => _showText(context),
          trailing: Semantics(
            label: 'Send diagnostics',
            child: Switch(
              key: const Key('field-diagnostics-switch'),
              value: state.enabled,
              onChanged: (value) async {
                if (value && !await _confirm(context)) return;
                await notifier.setEnabled(value);
              },
            ),
          ),
        ),
        ValueRow(
          key: const Key('field-diagnostics-device-name'),
          title: 'Name of this device',
          value: state.deviceName.isEmpty ? 'Not set' : state.deviceName,
          onTap: () async {
            final name = await showTextDialog(
              context,
              title: 'Name of this device',
              label: 'Device name (e.g. Mi 10)',
              initial: state.deviceName,
              maxLength: FieldDiagnosticsService.maxDeviceNameLength,
            );
            if (name != null) await notifier.setDeviceName(name);
          },
        ),
      ],
    );
  }
}
