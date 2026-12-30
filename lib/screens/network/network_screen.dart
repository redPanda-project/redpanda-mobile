import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:redpanda/domain/network_view.dart';
import 'package:redpanda/repositories/channel_repository.dart';
import 'package:redpanda/repositories/conversation_preview_repository.dart';
import 'package:redpanda/repositories/network_repository.dart';
import 'package:redpanda/screens/network/node_list.dart';
import 'package:redpanda/screens/network/state_card.dart';
import 'package:redpanda/screens/network/travel_line.dart';
import 'package:redpanda/services/channel_health.dart';
import 'package:redpanda/shared/app_theme.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda/shared/widgets/section_title.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

/// Where the app stands with the network: a few facts, the way of a message
/// and the nodes.
class NetworkScreen extends ConsumerWidget {
  const NetworkScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The times shown are relative.
    ref.watch(healthTickProvider);
    final colors = AppColors.of(context);
    final online =
        ref.watch(connectionStatusProvider).value == ConnectionStatus.connected;
    final snapshot = ref.watch(peerStatsSnapshotProvider).value;
    final now = DateTime.now();
    final nodes = splitNodes(
      snapshot,
      online: online,
      mailboxes: {
        for (final entry
            in (ref.watch(mailboxExpiriesProvider).value ?? const {}).entries)
          if (entry.value.isAfter(now)) entry.key,
      },
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Network')),
      body: SingleChildScrollView(
        child: SafeArea(
          top: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const StateCard(),
              const SectionTitle('How a message travels'),
              const TravelLine(),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(
                  'Nobody on the way can read it.',
                  style: TextStyle(fontSize: 14, color: colors.soft),
                ),
              ),
              NodeList(
                connected: nodes.connected,
                known: nodes.known,
                online: online,
                capped: (snapshot?.allPeers.length ?? 0) >= maxSnapshotPeers,
              ),
              const _TestButton(),
            ],
          ),
        ),
      ),
    );
  }
}

/// Opens the connection doctor for the contact with something waiting, else
/// for the one last written with.
class _TestButton extends ConsumerWidget {
  const _TestButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loaded = ref.watch(contactsProvider);
    final contacts = loaded.value ?? const [];
    final waiting = ref.watch(waitingChatsProvider);
    final last = ref.watch(lastMessagesProvider).value ?? const {};
    final added = ref.watch(channelTimesProvider).value ?? const {};
    DateTime timeOf(String id) => last[id]?.time ?? added[id] ?? DateTime(0);
    final ids = [for (final c in contacts) c.id]
      ..sort((a, b) => timeOf(b).compareTo(timeOf(a)));
    final id = ids.where(waiting.contains).firstOrNull ?? ids.firstOrNull;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FilledButton.tonal(
            onPressed: id == null
                ? null
                : () => context.push('/channels/$id/doctor'),
            style: FilledButton.styleFrom(
              foregroundColor: AppColors.of(context).accent,
            ),
            child: const Text(
              'Test the connection',
              textAlign: TextAlign.center,
            ),
          ),
          if (loaded.hasValue && id == null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'Add a contact first',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  color: AppColors.of(context).soft,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
