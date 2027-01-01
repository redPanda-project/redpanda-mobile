import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:redpanda/domain/message_lifecycle.dart';
import 'package:redpanda/domain/message_way.dart';
import 'package:redpanda/domain/network_view.dart';
import 'package:redpanda/domain/way_view.dart';
import 'package:redpanda/repositories/channel_repository.dart';
import 'package:redpanda/repositories/message_way_repository.dart';
import 'package:redpanda/screens/chat/message_bubble.dart' show clockTime;
import 'package:redpanda/screens/chat/way/way_picture.dart';
import 'package:redpanda/screens/home/chat_time.dart';
import 'package:redpanda/screens/pairing/words_screen.dart';
import 'package:redpanda/services/pairing_service.dart';
import 'package:redpanda/services/sign_service.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

final _attemptProvider = StreamProvider.autoDispose
    .family<MessageAttempt?, (String, String)>(
      (ref, message) =>
          ref.watch(messageWayRepositoryProvider).watch(message.$1, message.$2),
    );

/// What the sheet of a message shows: the picture of its way, if it is an own
/// text of a 1:1 chat with stored ways, else [plain]. It follows the database
/// while it is open. [below] comes under the picture.
class WaySheet extends ConsumerStatefulWidget {
  final WayMessage message;
  final bool read;

  /// Says which day is today.
  final DateTime? today;

  /// Says whether a receipt is overdue.
  final DateTime Function() clock;
  final Widget Function() plain;
  final List<Widget> Function(bool read) below;

  const WaySheet({
    super.key,
    required this.message,
    required this.read,
    required this.today,
    required this.plain,
    required this.below,
    this.clock = DateTime.now,
  });

  @override
  ConsumerState<WaySheet> createState() => _WaySheetState();
}

class _WaySheetState extends ConsumerState<WaySheet> {
  Timer? _overdue;

  @override
  void dispose() {
    _overdue?.cancel();
    super.dispose();
  }

  /// A receipt which gets overdue is not a change of the database.
  void _lookAgainAfter(MessageAttempt attempt, DateTime now) {
    _overdue?.cancel();
    final left =
        attempt.handedOverAtMs +
        AttemptWay.overdueAfter.inMilliseconds +
        1 -
        now.millisecondsSinceEpoch;
    if (left > 0 && attempt.ways.any((w) => w.status == null)) {
      _overdue = Timer(Duration(milliseconds: left), () => setState(() {}));
    }
  }

  @override
  Widget build(BuildContext context) {
    final message = widget.message;
    final messageId = message.messageId;
    if (!message.ownText || messageId == null) return widget.plain();
    final id = message.conversationId;
    final channel = ref.watch(channelRowProvider(id));
    final stored = ref.watch(_attemptProvider((id, messageId)));
    // Nothing is shown for the moment in which it is read.
    if (channel.isLoading || stored.isLoading) {
      return const SizedBox(height: 120);
    }
    final contact = channel.value;
    final attempt = stored.value;
    if (contact == null || attempt == null) return widget.plain();

    final receipts = ref.watch(signSwitchesProvider)?.readReceipts ?? false;
    final read = widget.read || receipts && message.readByContact;
    final pairing = ref.watch(pairingViewProvider(id)).value;
    final online = ref.watch(connectionStatusProvider).value;
    final nodes = splitNodes(
      ref.watch(peerStatsSnapshotProvider).value,
      online: online == ConnectionStatus.connected,
    );
    final byId = {
      for (final node in [...nodes.connected, ...nodes.known])
        if (node.stats.nodeId != null) node.stats.nodeId!: node,
    };

    final now = widget.clock();
    _lookAgainAfter(attempt, now);
    final localizations = MaterialLocalizations.of(context);
    String day(DateTime time) => chatDayLabel(
      time,
      widget.today ?? now,
      monthDay: localizations.formatShortMonthDay,
      date: localizations.formatShortDate,
    );
    // The day only where it is another one than that of the message.
    String time(DateTime at) => DateUtils.isSameDay(at, message.written)
        ? clockTime(context, at)
        : '${day(at)}, ${clockTime(context, at)}';
    String? timeOf(DateTime? at) => at == null ? null : time(at);

    final delivered = message.status == MessageStatus.delivered;
    final arrived = read || delivered;
    final inMailbox = message.status == MessageStatus.routed || arrived;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WayPicture(
          view: buildWayView(
            attempt,
            status: message.status,
            read: read,
            now: now,
          ),
          contact: contact.label,
          wordsCompared: pairing is PairingWords ? pairing.compared : null,
          onCompare: () {
            final router = GoRouter.of(context);
            Navigator.of(context).pop();
            router.push('/channels/$id/words');
          },
          text: message.text,
          written:
              '${day(message.written)}, ${clockTime(context, message.written)}',
          readAt: read ? timeOf(message.readAt) ?? '' : null,
          deliveredAt: delivered ? timeOf(message.deliveredAt) ?? '' : null,
          ticks: [
            // Not named where it arrived without word from the mailbox.
            if (message.routedAt != null || !arrived)
              (
                label: 'In mailbox',
                icon: Icons.check,
                read: false,
                reached: inMailbox,
                time: inMailbox ? timeOf(message.routedAt) : null,
              ),
            // Read includes it, also before the confirmation is here.
            if (delivered || !read)
              (
                label: 'Delivered',
                icon: Icons.done_all,
                read: false,
                reached: delivered,
                time: delivered ? timeOf(message.deliveredAt) : null,
              ),
            // Without read receipts it is never known.
            if (receipts || read)
              (
                label: 'Read',
                icon: Icons.done_all,
                read: true,
                reached: read,
                time: read ? timeOf(message.readAt) : null,
              ),
          ],
          node: (id) => byId[id],
          time: time,
        ),
        ...widget.below(read),
      ],
    );
  }
}
