import 'dart:async';
import 'dart:convert';
import 'dart:math' show max;

import 'package:drift/drift.dart' as drift;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/resend_plan.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/repositories/chat_state_repository.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/repositories/message_repository.dart';
import 'package:redpanda/screens/group/group_actions.dart';
import 'package:redpanda/screens/chat/share_qr_dialog.dart';
import 'package:redpanda/services/message_sync_service.dart';
import 'package:redpanda/services/outbox_service.dart';
import 'package:redpanda/router.dart';
import 'package:redpanda/shared/message_drafts.dart';
import 'package:redpanda/shared/app_theme.dart';
import 'package:redpanda/shared/page_on_top.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda/shared/widgets/glass_backdrop.dart';
import 'package:redpanda/shared/widgets/glass_surface.dart';

/// Floating, blurred top bar (glass chrome): the message list scrolls
/// beneath it (`extendBodyBehindAppBar`) instead of sitting under a flat
/// opaque Material app bar.
class _GlassChatTopBar extends StatelessWidget implements PreferredSizeWidget {
  final Widget title;
  final List<Widget> actions;

  const _GlassChatTopBar({required this.title, required this.actions});

  @override
  Size get preferredSize => const Size.fromHeight(64);

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: GlassSurface(
          borderRadius: BorderRadius.circular(24),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: [
              IconButton(
                icon: const Icon(Icons.arrow_back),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
              Expanded(child: title),
              ...actions,
            ],
          ),
        ),
      ),
    );
  }
}

/// Floating glass capsule replacing the flat, bordered compose bar.
class _GlassComposer extends StatelessWidget {
  final TextEditingController controller;
  final VoidCallback onSend;

  /// Gap below the composer on devices without a bottom inset.
  static const double minBottomGap = 8;

  const _GlassComposer({required this.controller, required this.onSend});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      minimum: const EdgeInsets.only(bottom: minBottomGap),
      child: GlassSurface(
        borderRadius: BorderRadius.circular(999),
        padding: const EdgeInsets.fromLTRB(18, 4, 4, 4),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: controller,
                decoration: const InputDecoration(
                  hintText: "Type a message...",
                  filled: false,
                  border: InputBorder.none,
                  isCollapsed: true,
                ),
                onSubmitted: (_) => onSend(),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              decoration: BoxDecoration(
                color: scheme.primary,
                shape: BoxShape.circle,
              ),
              child: IconButton(
                icon: Icon(Icons.send, color: scheme.onPrimary),
                onPressed: onSend,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Takes the composer's place once this device is out of the group.
class _OutNotice extends StatelessWidget {
  final String text;

  const _OutNotice(this.text);

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      minimum: const EdgeInsets.only(bottom: 8),
      child: GlassSurface(
        borderRadius: BorderRadius.circular(999),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        child: Text(text, textAlign: TextAlign.center),
      ),
    );
  }
}

class ChatScreen extends ConsumerStatefulWidget {
  final String conversationId;

  const ChatScreen({super.key, required this.conversationId});

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen>
    with WidgetsBindingObserver {
  final _messageController = TextEditingController();
  final _scroll = ScrollController();
  late final GoRouter _router;

  /// Highest row id in the list, and the highest one already marked as read.
  int _latestId = 0;
  int _readId = 0;
  late final StreamSubscription<DeliveryAttempt> _attemptSubscription;

  @override
  void initState() {
    super.initState();
    // Subscribed here rather than through a provider, so that a report made
    // while this chat is closed is dropped, not delivered when it is opened
    // again.
    _attemptSubscription = ref
        .read(outboxServiceProvider)
        .attempts
        .listen(_reportAttempt);
    _messageController.text =
        ref.read(messageDraftsProvider)[widget.conversationId] ?? '';
    _messageController.addListener(_saveDraft);
    _router = ref.read(routerProvider);
    _router.routerDelegate.addListener(_onRoute);
    WidgetsBinding.instance.addObserver(this);
    _scroll.addListener(_markReadIfSeen);
  }

  void _onRoute() => scheduleMicrotask(_markReadIfSeen);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _markReadIfSeen();

  /// Messages count as read while they are in view: this page on top, the app
  /// in the foreground and the list at the newest one.
  void _markReadIfSeen() {
    if (!mounted || _latestId <= _readId) return;
    if (isInBackground(WidgetsBinding.instance.lifecycleState)) return;
    if (!isOnTop(_router, '/chat/${widget.conversationId}')) return;
    // The list is reversed: the newest message is at offset 0.
    if (_scroll.hasClients && _scroll.position.pixels > 40) return;
    final before = _readId;
    final shown = _latestId;
    _readId = shown;
    unawaited(
      ref
          .read(chatStateRepositoryProvider)
          .markRead(widget.conversationId, upTo: shown)
          .catchError((Object e) {
            // Tried again with the next look at the list.
            if (_readId == shown) _readId = before;
            debugPrint('Marking as read failed (${e.runtimeType})');
          }),
    );
  }

  void _saveDraft() => ref
      .read(messageDraftsProvider.notifier)
      .set(widget.conversationId, _messageController.text);

  @override
  void dispose() {
    unawaited(_attemptSubscription.cancel());
    _messageController.removeListener(_saveDraft);
    _messageController.dispose();
    _router.routerDelegate.removeListener(_onRoute);
    WidgetsBinding.instance.removeObserver(this);
    _scroll.dispose();
    super.dispose();
  }

  /// T112: the composer ENQUEUES, it does not send. Handing the message to
  /// the network — with the retry cap, the backoff and one policy per
  /// failure — is the outbox's job; this method used to be the second,
  /// slightly different implementation of it (no retry cap, its own
  /// exception handling).
  void _sendMessage() async {
    final content = _messageController.text.trim();
    if (content.isEmpty) return;
    _messageController.clear();

    // T143: no sender id — an outgoing row's author is the local user by
    // definition (Messages.direction), so the user row is not looked up.
    await ref
        .read(outboxServiceProvider)
        .enqueue(conversationId: widget.conversationId, content: content);
  }

  /// T112: the outbox reports what became of the message the user just sent.
  /// Only the FIRST attempt of a message of THIS conversation is surfaced —
  /// that is exactly the attempt the composer used to make inline and report
  /// on; the queue's later retries stay silent. A full mailbox is reported
  /// seconds later, when the R-ACK of that attempt arrives.
  ///
  /// "First" means `retryCount == 0`: a message whose first try failed for
  /// another reason does not report a full mailbox later, and one re-queued
  /// by the restart recovery before its first R-ACK can report it.
  void _reportAttempt(DeliveryAttempt attempt) {
    if (attempt.conversationId != widget.conversationId) return;
    if (attempt.attempt != 1 || attempt.succeeded) return;
    final message = _failureMessage(attempt);
    if (message == null) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  /// Snackbar text for a failed FIRST attempt, i.e. the send the user just
  /// triggered from this screen (later retries are silent, as before).
  /// Null means "say nothing" — a transport failure is what the pending
  /// clock icon and the retry queue are for.
  static String? _failureMessage(DeliveryAttempt attempt) {
    switch (attempt.failure) {
      case DeliveryFailure.groupPartial:
        return '${attempt.unreachedMembers} member(s) not reached yet — '
            'will retry.';
      case DeliveryFailure.tooLarge:
        return 'Message too large to deliver.';
      case DeliveryFailure.mailboxFull:
        return "Recipient's mailbox is full — will retry later.";
      case DeliveryFailure.depositRejected:
        return 'Message could not be delivered yet — will retry later.';
      case DeliveryFailure.unknownCounterpart:
        return 'Recipient not reachable yet — will retry automatically.';
      case DeliveryFailure.transport:
      case null:
        return null;
    }
  }

  /// Human-readable delivery state for the details sheet.
  static String _statusLabel(Message msg, {required bool isOut}) {
    switch (_shownStatus(msg, isOut: isOut)) {
      case MessageStatus.pending:
        return 'Waiting to send — retries automatically';
      case MessageStatus.sent:
        return 'Handed to the network, waiting for routing confirmation';
      case MessageStatus.routed:
        return "Stored in the recipient's mailbox";
      case MessageStatus.delivered:
        return "Delivered to the recipient's device";
      case MessageStatus.failed:
        if (isOut) return 'Not sent: you are no longer in this group';
        if (msg.retryCount == tooLargeCount) return 'Too large to send';
        if (DateTime.now().difference(msg.timestamp) > resendPeriod) {
          return 'Not delivered within ${resendPeriod.inDays} days';
        }
        return 'Could not be delivered';
      default:
        return 'Unknown';
    }
  }

  /// Bottom sheet with the delivery state of an own outgoing message:
  /// status, attempt count, next automatic retry, and a manual "send again"
  /// action for messages the queue has not confirmed yet.
  void _showDeliveryDetails(Message msg) {
    final isOut =
        ref
            .read(groupsProvider)
            .value
            ?.any((g) => g.groupId == widget.conversationId && g.isOut) ??
        false;
    final canRetry =
        !isOut &&
        (msg.status == MessageStatus.pending ||
            msg.status == MessageStatus.failed);
    final nextAttempt = msg.status == MessageStatus.pending
        ? OutboxService.nextAttemptAt(msg)
        : null;

    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  _statusIcon(_shownStatus(msg, isOut: isOut)) ??
                      const SizedBox.shrink(),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _statusLabel(msg, isOut: isOut),
                      style: Theme.of(sheetContext).textTheme.titleSmall,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text('Sent: ${msg.timestamp}'),
              if (msg.retryCount > 0) Text('Attempts: ${msg.retryCount + 1}'),
              if (msg.lastRetryAt != null)
                Text('Last attempt: ${msg.lastRetryAt}'),
              if (nextAttempt != null)
                Text(
                  'Next automatic attempt: '
                  '${nextAttempt.isBefore(DateTime.now()) ? 'due now' : nextAttempt}',
                ),
              if (canRetry) ...[
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    icon: const Icon(Icons.refresh),
                    label: const Text('Send again now'),
                    onPressed: () {
                      Navigator.of(sheetContext).pop();
                      _retryNow(msg.id);
                    },
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _retryNow(int messageRowId) async {
    // The details sheet decides whether to offer "send again" from a
    // SNAPSHOT of the row; an ACK can land between rendering that button and
    // the tap, in which case the outbox refuses to re-queue a message the
    // recipient already has. Say so instead of claiming a send.
    final outbox = ref.read(outboxServiceProvider);
    final requeued = await outbox.retryNow(messageRowId);
    final heldBack = !requeued && await outbox.isHeldBack(messageRowId);
    final heard = heldBack && await outbox.heardSinceLastTry(messageRowId);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            requeued
                ? 'Sending again…'
                : heard
                ? 'Not sent yet. Write a new message to try again.'
                : heldBack
                ? 'Will be sent when your contact is back'
                : 'Already confirmed — nothing to send again.',
          ),
        ),
      );
    }
  }

  /// Shared bubble body for both the solid (own) and glass (incoming)
  /// message containers, so the two decorations wrap identical content.
  Widget _bubbleContent(
    BuildContext context,
    String? senderName,
    Message msg,
    Widget? statusIcon,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (senderName != null)
          Text(
            senderName,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
        Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Flexible(child: Text(msg.content)),
            if (statusIcon != null) ...[const SizedBox(width: 6), statusIcon],
          ],
        ),
      ],
    );
  }

  /// Status icon for own outgoing messages (MS06 lifecycle: pending → sent
  /// → routed (R-ACK) → delivered (Channel-ACK), or failed).
  /// A message the app still tries looks waiting, also one an earlier
  /// version had given up.
  static int _shownStatus(Message msg, {required bool isOut}) =>
      !isOut && isRevivable(msg, DateTime.now())
      ? MessageStatus.pending
      : msg.status;

  Widget? _statusIcon(int status) {
    switch (status) {
      case MessageStatus.pending:
        return const Icon(Icons.access_time, size: 14, color: Colors.grey);
      case MessageStatus.sent:
        return const Icon(Icons.arrow_upward, size: 14, color: Colors.grey);
      case MessageStatus.routed:
        return const Icon(Icons.check, size: 14, color: Colors.grey);
      case MessageStatus.delivered:
        return const Icon(Icons.done_all, size: 14, color: Colors.blue);
      case MessageStatus.failed:
        return const Icon(Icons.close, size: 14, color: Colors.red);
      default:
        return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    // Watch messages for this conversation
    final messagesAsync = ref.watch(
      messagesStreamProvider(widget.conversationId),
    );
    final channelAsync = ref.watch(channelProvider(widget.conversationId));
    _latestId = (messagesAsync.value ?? const []).fold(
      0,
      (latest, msg) => max(latest, msg.id),
    );
    if (_latestId > _readId) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _markReadIfSeen());
    }

    // MS08: this conversation may be a group instead of a 1:1 channel.
    final group = ref
        .watch(groupsProvider)
        .value
        ?.where((g) => g.groupId == widget.conversationId)
        .firstOrNull;
    final groupMembers = group != null
        ? ref.watch(groupMembersProvider(widget.conversationId)).value ??
              const []
        : const <GroupMemberRow>[];
    final groupNames =
        (group != null
            ? ref.watch(groupNamesProvider(widget.conversationId)).value
            : null) ??
        GroupNames(
          myMemberId: group?.myMemberId ?? '',
          members: {
            for (final member in groupMembers)
              member.memberId: member.displayName,
          },
        );

    final isOut = group?.isOut ?? false;
    final suggestSecondAdmin =
        group != null &&
        (ref.watch(suggestSecondAdminProvider(group.groupId)).value ?? false);
    final left =
        isOut &&
        (ref.watch(groupLeftProvider(widget.conversationId)).value ?? false);

    // Warn when the Full Node evicted messages from our mailbox.
    ref.listen(mailboxOverflowProvider, (_, next) {
      final update = next.value;
      if (update == null) return;
      if (update.channelId != null &&
          update.channelId != widget.conversationId) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Some older messages may have been lost (mailbox full).',
          ),
        ),
      );
    });

    // T111: no network orchestration here. `build()` used to re-register the
    // channel's keys on every rebuild — with a SUBSET of the arguments (no
    // session tags, no pending RGB, no display name), which the worker-respawn
    // projection then cached as the channel's whole state — and to trigger the
    // T42 mailbox top-up. Channel state now has exactly one restore entry
    // point (`MessageSyncService.registerChannel`, called on startup and when
    // a channel is created/joined), and the worker owns its own mailbox
    // redundancy in its poll cycle.

    final insets = MediaQuery.paddingOf(context);
    final topInset = insets.top;
    // The composer floats over the list and moves up by the bottom inset
    // (home indicator; gone while the keyboard is open), so the list has to.
    final bottomInset = max(insets.bottom, _GlassComposer.minBottomGap);

    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: _GlassChatTopBar(
        title: group != null
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    group.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (!isOut)
                    Text(
                      group.isAdmin && GroupRepository.isKeyChangeStuck(group)
                          ? 'Last change not sent, see group info'
                          : group.keyEpoch == 0
                          ? 'Waiting to join…'
                          : groupMembers.length == 1
                          ? '1 member'
                          : '${groupMembers.length} members',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.normal,
                      ),
                    ),
                ],
              )
            : channelAsync.when(
                data: (channel) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(channel?.label ?? "Unknown"),
                    const Text(
                      "Private Channel",
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.normal,
                      ),
                    ),
                  ],
                ),
                loading: () => const Text("Loading..."),
                error: (_, _) => const Text("Chat"),
              ),
        actions: [
          if (group != null)
            IconButton(
              icon: const Icon(Icons.info_outline),
              onPressed: () =>
                  context.push('/groups/${widget.conversationId}/info'),
            )
          else
            IconButton(
              icon: const Icon(Icons.monitor_heart_outlined),
              tooltip: 'Channel status',
              onPressed: () =>
                  context.push('/channels/${widget.conversationId}/status'),
            ),
          channelAsync.when(
            data: (channel) {
              if (channel == null) return const SizedBox.shrink();
              return IconButton(
                icon: const Icon(Icons.qr_code),
                onPressed: () {
                  // QR v4 (T44): the code carries only the 32-byte channel
                  // secret; the counterpart derives k_enc, the identity and the
                  // rendezvous keys from it, and discovers our OH via the
                  // rendezvous DHT record (no OH is embedded in the QR).
                  final jsonString = jsonEncode(<String, dynamic>{
                    'v': 4,
                    'l': channel.label,
                    'sk': channel.channelSecret,
                  });

                  if (!context.mounted) return;
                  showDialog(
                    context: context,
                    builder: (context) => ShareChannelDialog(
                      channelName: channel.label,
                      qrData: jsonString,
                    ),
                  );
                },
              );
            },
            loading: () => const SizedBox.shrink(),
            error: (_, _) => const SizedBox.shrink(),
          ),
        ],
      ),
      body: GlassBackdrop(
        // The notice takes its own room below the list: with large text it is
        // taller than the composer, whose room the list keeps free.
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                children: [
                  messagesAsync.when(
                    data: (messages) {
                      // The suggestion sits below the newest message.
                      final extra = suggestSecondAdmin ? 1 : 0;
                      if (messages.isEmpty && extra == 0) {
                        // Nothing to invite to where nothing can be written.
                        return isOut
                            ? const SizedBox.shrink()
                            : const Center(child: Text("Say hi!"));
                      }
                      return ListView.builder(
                        controller: _scroll,
                        reverse:
                            true, // Show newest at bottom (requires list to be reversed order)
                        padding: EdgeInsets.fromLTRB(
                          0,
                          topInset + 76,
                          0,
                          isOut ? 8 : bottomInset + 80,
                        ),
                        itemCount: messages.length + extra,
                        itemBuilder: (context, index) {
                          if (index < extra) {
                            return SecondAdminCard(
                              groupId: widget.conversationId,
                            );
                          }
                          final msg = messages[index - extra];
                          if (msg.type == MessageType.groupChange) {
                            return Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 24,
                                vertical: 4,
                              ),
                              child: Text(
                                groupLineText(msg.content, groupNames),
                                textAlign: TextAlign.center,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.onSurfaceVariant,
                                    ),
                              ),
                            );
                          }
                          // T114: the message says which way it went. This used
                          // to be two heuristics (status for groups, `senderId !=
                          // conversationId` for 1:1) over a field that meant three
                          // different things depending on the row (dropped, T143).
                          final isMe =
                              msg.direction == MessageDirection.outgoing;

                          final statusIcon = isMe
                              ? _statusIcon(_shownStatus(msg, isOut: isOut))
                              : null;
                          // MS08: authenticated sender name for group messages.
                          final senderName = !isMe && msg.senderMemberId != null
                              ? groupNames.of(msg.senderMemberId!)
                              : null;

                          return Align(
                            alignment: isMe
                                ? Alignment.centerRight
                                : Alignment.centerLeft,
                            child: GestureDetector(
                              onTap: isMe
                                  ? () => _showDeliveryDetails(msg)
                                  : null,
                              child: Container(
                                margin: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 4,
                                ),
                                decoration: isMe
                                    ? BoxDecoration(
                                        color: AppColors.of(context).mine,
                                        borderRadius: BorderRadius.circular(16),
                                      )
                                    : null,
                                padding: isMe
                                    ? const EdgeInsets.all(12)
                                    : EdgeInsets.zero,
                                child: isMe
                                    ? _bubbleContent(
                                        context,
                                        senderName,
                                        msg,
                                        statusIcon,
                                      )
                                    : GlassSurface(
                                        borderRadius: BorderRadius.circular(16),
                                        padding: const EdgeInsets.all(12),
                                        blurSigma: 16,
                                        tint: Theme.of(
                                          context,
                                        ).colorScheme.surfaceContainerHighest,
                                        child: _bubbleContent(
                                          context,
                                          senderName,
                                          msg,
                                          statusIcon,
                                        ),
                                      ),
                              ),
                            ),
                          );
                        },
                      );
                    },
                    loading: () =>
                        const Center(child: CircularProgressIndicator()),
                    error: (e, s) {
                      debugPrint('Loading the messages failed: $e');
                      return const Center(
                        child: Text('Could not load the messages.'),
                      );
                    },
                  ),
                  if (!isOut)
                    Positioned(
                      left: 12,
                      right: 12,
                      bottom: 0,
                      child: _GlassComposer(
                        controller: _messageController,
                        onSend: _sendMessage,
                      ),
                    ),
                ],
              ),
            ),
            if (isOut)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: _OutNotice(groupOutText(left: left)),
              ),
          ],
        ),
      ),
    );
  }
}

final messagesStreamProvider = StreamProvider.family<List<Message>, String>((
  ref,
  conversationId,
) {
  final db = ref.watch(dbProvider);
  return (db.select(db.messages)
        ..where((t) => t.conversationId.equals(conversationId))
        ..orderBy([
          (t) => drift.OrderingTerm(
            expression: t.timestamp,
            mode: drift.OrderingMode.desc,
          ),
          // Times are stored in seconds; several lines can share one.
          (t) => drift.OrderingTerm.desc(t.id),
        ]))
      .watch();
});

final channelProvider = FutureProvider.family<ChannelRow?, String>((
  ref,
  conversationId,
) async {
  final db = ref.watch(dbProvider);
  return (db.select(
    db.channels,
  )..where((t) => t.conversationId.equals(conversationId))).getSingleOrNull();
});
