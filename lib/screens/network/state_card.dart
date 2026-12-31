import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:redpanda/domain/network_view.dart';
import 'package:redpanda/domain/resend_plan.dart';
import 'package:redpanda/repositories/channel_repository.dart';
import 'package:redpanda/repositories/conversation_preview_repository.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/repositories/network_repository.dart';
import 'package:redpanda/screens/home/chat_time.dart';
import 'package:redpanda/services/channel_health.dart';
import 'package:redpanda/shared/app_theme.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

/// The state of the connection and three facts.
class StateCard extends ConsumerWidget {
  const StateCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = AppColors.of(context);
    final now = DateTime.now();
    final connection = ref.watch(connectionStatusProvider).value;
    final (icon, color, title) = switch (connection) {
      ConnectionStatus.connected => (
        Icons.check,
        colors.online,
        'You are connected',
      ),
      ConnectionStatus.connecting ||
      null => (Icons.sync, colors.warn, 'Connecting…'),
      ConnectionStatus.offline || ConnectionStatus.disconnected => (
        Icons.cloud_off_outlined,
        colors.soft,
        'You are offline',
      ),
    };

    DateTime? checked;
    for (final info in ref.watch(channelFetchInfoProvider).values) {
      final at = info.lastOkAt;
      if (at != null && (checked == null || at.isAfter(checked))) checked = at;
    }

    final delivered = ref.watch(lastDeliveredProvider);
    String when(DateTime time) {
      final local = MaterialLocalizations.of(context);
      final day = chatDayLabel(
        time,
        now,
        monthDay: local.formatShortMonthDay,
        date: local.formatShortDate,
      );
      final clock = local.formatTimeOfDay(
        TimeOfDay.fromDateTime(time),
        alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
      );
      return '$day, $clock';
    }

    final contacts = ref.watch(contactsProvider);
    final groups = ref.watch(groupsProvider);
    final names = {
      for (final c in contacts.value ?? const []) c.id: c.label,
      for (final g in groups.value ?? const [])
        if (!g.isOut) g.groupId: g.label,
    };
    final rows = ref.watch(waitingRowsProvider).value;
    // Without the chats a waiting message would count as none.
    final known = rows != null && contacts.hasValue && groups.hasValue;
    final counts = <String, int>{};
    for (final row in rows ?? const []) {
      if (names.containsKey(row.conversationId) &&
          isHanging(
            row,
            now,
            offline:
                connection != null && connection != ConnectionStatus.connected,
          )) {
        counts.update(row.conversationId, (n) => n + 1, ifAbsent: () => 1);
      }
    }

    void openWaiting() {
      if (counts.length == 1) {
        context.push('/chat/${counts.keys.first}');
        return;
      }
      final router = GoRouter.of(context);
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (sheet) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final entry in counts.entries)
                ListTile(
                  title: Text(names[entry.key]!),
                  subtitle: Text('${entry.value} waiting'),
                  onTap: () {
                    Navigator.of(sheet).pop();
                    router.push('/chat/${entry.key}');
                  },
                ),
            ],
          ),
        ),
      );
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: colors.line, width: 0.5)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 14,
                  backgroundColor: color,
                  child: Icon(icon, size: 18, color: colors.bg),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.w700,
                      color: colors.ink,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            _Fact(
              'Checked for new messages',
              checked == null
                  ? 'Not since the app started'
                  : agoText(checked, now),
            ),
            _Fact('Last delivered message', switch (delivered) {
              AsyncData(value: final time?) => when(time),
              AsyncData() => 'None yet',
              _ => '…',
            }),
            _Fact(
              'Waiting to be sent',
              known ? waitingSummary(counts, (id) => names[id] ?? '') : '…',
              onTap: counts.isEmpty ? null : openWaiting,
            ),
          ],
        ),
      ),
    );
  }
}

/// A label and its value, side by side or, without the room, below it.
class _Fact extends StatelessWidget {
  final String label;
  final String value;
  final VoidCallback? onTap;

  const _Fact(this.label, this.value, {this.onTap});

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final row = ConstrainedBox(
      constraints: BoxConstraints(minHeight: onTap == null ? 0 : 48),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          children: [
            Text(label, style: TextStyle(fontSize: 15, color: colors.ink)),
            Text(
              value,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: onTap == null ? colors.ink : colors.accent,
              ),
            ),
          ],
        ),
      ),
    );
    if (onTap == null) return MergeSemantics(child: row);
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: InkWell(onTap: onTap, child: row),
      ),
    );
  }
}
