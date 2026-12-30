import 'package:material_ui/material_ui.dart';
import 'package:redpanda/domain/network_view.dart';
import 'package:redpanda/shared/app_theme.dart';
import 'package:redpanda/shared/widgets/section_title.dart';

/// How many of the nodes without a connection are listed.
const maxKnownNodes = 10;

class NodeList extends StatelessWidget {
  final List<NetworkNode> connected;
  final List<NetworkNode> known;

  final bool online;

  /// The snapshot is full: there may be more nodes than it names.
  final bool capped;

  const NodeList({
    super.key,
    required this.connected,
    required this.known,
    required this.online,
    required this.capped,
  });

  @override
  Widget build(BuildContext context) {
    final more = known.length - maxKnownNodes;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (online) SectionTitle(connectedNodesText(connected.length)),
        for (final node in connected) _NodeRow(node),
        if (known.isNotEmpty) ...[
          const SectionTitle('Known, not connected'),
          for (final node in known.take(maxKnownNodes)) _NodeRow(node),
          if (capped || more > 0)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
              child: Text(
                capped ? 'and more' : 'and $more more',
                style: TextStyle(
                  fontSize: 14,
                  color: AppColors.of(context).soft,
                ),
              ),
            ),
        ],
      ],
    );
  }
}

/// Name, answer time and reliability; address and counts after a tap.
class _NodeRow extends StatelessWidget {
  final NetworkNode node;

  const _NodeRow(this.node);

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: InkWell(
          onTap: () => showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            useSafeArea: true,
            builder: (_) => _NodeSheet(node),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 7),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 14,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          node.name,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: colors.ink,
                          ),
                        ),
                        if (node.hasMailbox)
                          Text(
                            'Your mailbox',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: colors.accent,
                            ),
                          ),
                      ],
                    ),
                    Text(
                      node.answerTime,
                      style: TextStyle(fontSize: 14, color: colors.soft),
                    ),
                  ],
                ),
                Text(
                  node.reliability,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: colors.ink,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NodeSheet extends StatelessWidget {
  final NetworkNode node;

  const _NodeSheet(this.node);

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final local = MaterialLocalizations.of(context);
    final stats = node.stats;
    final updated = stats.lastSeen;
    Widget entry(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(fontSize: 13, color: colors.soft)),
          SelectableText(
            value,
            style: TextStyle(fontSize: 16, color: colors.ink),
          ),
        ],
      ),
    );
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            entry('Address', stats.address),
            entry('Node id', node.fullId ?? 'Not known yet'),
            if (node.hasFigures) ...[
              entry('Answered', '${stats.successCount} times'),
              entry('Failed or broken off', '${stats.failureCount} times'),
            ],
            entry('Answer time', node.answerTime),
            // Also set by what others say about the node and by failures.
            entry(
              'Entry last updated',
              updated == null
                  ? 'Unknown'
                  : '${local.formatShortDate(updated)}, '
                        '${TimeOfDay.fromDateTime(updated).format(context)}',
            ),
          ],
        ),
      ),
    );
  }
}
