import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:redpanda/database/counterpart_oh.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/domain/waiting_text.dart';
import 'package:redpanda/repositories/channel_repository.dart';
import 'package:redpanda/repositories/chat_state_repository.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/repositories/message_repository.dart';
import 'package:redpanda/repositories/profile_repository.dart';
import 'package:redpanda/router.dart';
import 'package:redpanda/screens/chat/chat_composer.dart';
import 'package:redpanda/screens/chat/chat_header.dart';
import 'package:redpanda/screens/chat/delivery_sheet.dart';
import 'package:redpanda/screens/chat/message_bubble.dart';
import 'package:redpanda/screens/chat/message_list.dart';
import 'package:redpanda/screens/chat/share_qr_dialog.dart';
import 'package:redpanda/screens/contact/change_name_dialog.dart';
import 'package:redpanda/screens/group/group_actions.dart';
import 'package:redpanda/screens/pairing/words_screen.dart';
import 'package:redpanda/services/contact_code_service.dart';
import 'package:redpanda/services/message_sync_service.dart';
import 'package:redpanda/services/outbox_service.dart';
import 'package:redpanda/services/pairing_service.dart';
import 'package:redpanda/shared/app_theme.dart';
import 'package:redpanda/shared/page_on_top.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart'
    show ConnectionStatus;

class ChatScreen extends ConsumerStatefulWidget {
  final String conversationId;

  const ChatScreen({super.key, required this.conversationId});

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen>
    with WidgetsBindingObserver {
  static const _draftDelay = Duration(milliseconds: 500);

  final _messageController = TextEditingController();
  final _scroll = ScrollController();
  final _list = GlobalKey<MessageListState>();
  late final GoRouter _router;
  late final ChatStateRepository _chatState;

  /// The composer's text as last seen, whether it was changed since this page
  /// opened and whether that is still to be stored.
  String _lastText = '';
  bool _typed = false;
  bool _draftDirty = false;
  Timer? _draftTimer;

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
    _chatState = ref.read(chatStateRepositoryProvider);
    _messageController.addListener(_onText);
    unawaited(_loadDraft());
    _router = ref.read(routerProvider);
    _router.routerDelegate.addListener(_onRoute);
    WidgetsBinding.instance.addObserver(this);
    _scroll.addListener(_markReadIfSeen);
  }

  Future<void> _loadDraft() async {
    try {
      final draft = await _chatState.draftOf(widget.conversationId);
      // What was typed meanwhile wins.
      if (!mounted || _typed || draft == null) return;
      _lastText = draft;
      _messageController.text = draft;
    } catch (e) {
      debugPrint('Loading the draft failed (${e.runtimeType})');
    }
  }

  void _onText() {
    final text = _messageController.text;
    if (text == _lastText) return;
    _lastText = text;
    _typed = true;
    _draftDirty = true;
    _draftTimer?.cancel();
    _draftTimer = Timer(_draftDelay, _flushDraft);
  }

  void _flushDraft() {
    _draftTimer?.cancel();
    if (!_draftDirty) return;
    _draftDirty = false;
    _storeDraft(_messageController.text);
  }

  // Only the type of a failure is printed: its text would quote the draft.
  void _storeDraft(String text) => unawaited(
    _chatState.setDraft(widget.conversationId, text).catchError((Object e) {
      debugPrint('Storing the draft failed (${e.runtimeType})');
    }),
  );

  void _onRoute() => scheduleMicrotask(() {
    if (!mounted) return;
    if (!isOnTop(_router, '/chat/${widget.conversationId}')) _flushDraft();
    _markReadIfSeen();
  });

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _flushDraft();
    _markReadIfSeen();
  }

  /// Messages count as read while they are in view: this page on top, the app
  /// in the foreground and the list at the newest one.
  void _markReadIfSeen() {
    if (!mounted || _latestId <= _readId) return;
    if (isInBackground(WidgetsBinding.instance.lifecycleState)) return;
    if (!isOnTop(_router, '/chat/${widget.conversationId}')) return;
    if (!MessageList.isAtNewest(_scroll)) return;
    final before = _readId;
    final shown = _latestId;
    _readId = shown;
    unawaited(
      _chatState.markRead(widget.conversationId, upTo: shown).catchError((
        Object e,
      ) {
        // Tried again with the next look at the list.
        if (_readId == shown) _readId = before;
        debugPrint('Marking as read failed (${e.runtimeType})');
      }),
    );
  }

  @override
  void dispose() {
    unawaited(_attemptSubscription.cancel());
    _flushDraft();
    _messageController.removeListener(_onText);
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
    _draftTimer?.cancel();
    _draftDirty = false;
    _storeDraft('');
    _list.currentState?.jumpToNewest();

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
  /// text under the message and the retry queue are for.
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

  Future<void> _showQrCode(ChannelRow channel) async {
    final ownName = await ref.read(profileRepositoryProvider).ownName();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => ShareChannelDialog(
        channelName: channel.label,
        qrData: contactCode(ownName, channel.channelSecret ?? ''),
      ),
    );
  }

  bool _removingContact = false;

  Future<void> _removeContact(String name) async {
    if (_removingContact) return;
    final remove = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text('Remove $name?'),
        content: const Text(
          'All messages with this contact are deleted from this phone. To '
          'chat again, one of you has to scan a new code.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (remove != true || !mounted) return;
    // This page is left while the removal ends.
    final messenger = ScaffoldMessenger.of(context);
    _removingContact = true;
    try {
      await ref
          .read(messageSyncServiceProvider)
          .removeContact(widget.conversationId);
    } catch (e) {
      debugPrint('Removing the contact failed (${e.runtimeType})');
      messenger.showSnackBar(
        const SnackBar(content: Text('Could not remove the contact.')),
      );
    } finally {
      _removingContact = false;
    }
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

  @override
  Widget build(BuildContext context) {
    final id = widget.conversationId;
    final messagesAsync = ref.watch(messagesStreamProvider(id));
    final messages = messagesAsync.value ?? const <Message>[];
    final channel = ref.watch(channelRowProvider(id)).value;
    _latestId = messages.fold(0, (m, row) => row.id > m ? row.id : m);
    if (_latestId > _readId) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _markReadIfSeen());
    }

    // MS08: this conversation may be a group instead of a 1:1 channel.
    final group = ref
        .watch(groupsProvider)
        .value
        ?.where((g) => g.groupId == id)
        .firstOrNull;
    final groupMembers = group != null
        ? ref.watch(groupMembersProvider(id)).value ?? const []
        : const <GroupMemberRow>[];
    final groupNames =
        (group != null ? ref.watch(groupNamesProvider(id)).value : null) ??
        GroupNames(
          myMemberId: group?.myMemberId ?? '',
          members: {
            for (final member in groupMembers)
              member.memberId: member.displayName,
          },
        );

    final pairing = ref.watch(pairingViewProvider(id)).value;
    final isOut = group?.isOut ?? false;
    final suggestSecondAdmin =
        group != null &&
        (ref.watch(suggestSecondAdminProvider(group.groupId)).value ?? false);
    final left = isOut && (ref.watch(groupLeftProvider(id)).value ?? false);

    // Unknown counts as connected: nothing is claimed before it is known.
    final connection = ref.watch(connectionStatusProvider).value;
    final connected =
        connection == null || connection == ConnectionStatus.connected;

    // Warn when the Full Node evicted messages from our mailbox.
    ref.listen(mailboxOverflowProvider, (_, next) {
      final update = next.value;
      if (update == null) return;
      if (update.channelId != null && update.channelId != id) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Some older messages may have been lost (mailbox full).',
          ),
        ),
      );
    });

    // The contact was removed: nothing of this page is kept.
    ref.listen(channelRowProvider(id), (previous, next) {
      if (previous?.value == null || !next.hasValue || next.value != null) {
        return;
      }
      _draftTimer?.cancel();
      _draftDirty = false;
      _router.go('/');
    });

    // T111: no network orchestration here. Channel state has one restore entry
    // point (`MessageSyncService.registerChannel`), and the worker owns its own
    // mailbox redundancy in its poll cycle.

    // Nothing heard of the contact of a 1:1 chat yet.
    final mailboxUnknown =
        group == null &&
        channel != null &&
        knownCounterpartMailboxes(channel).isEmpty &&
        !messages.any((m) => m.direction == MessageDirection.incoming);

    final now = DateTime.now();
    final waiting = [
      for (final msg in messages)
        msg.direction == MessageDirection.outgoing &&
                msg.type == MessageType.text
            ? waitingText(
                msg,
                now: now,
                connected: connected,
                contact: group == null
                    ? channel?.label ?? 'your contact'
                    : null,
                mailboxUnknown: mailboxUnknown,
                showedCode: channel?.authPrivateKey != null,
                isOut: isOut,
              )
            : null,
    ];

    final String? status;
    if (group != null) {
      status = isOut
          ? null
          : group.isAdmin && GroupRepository.isKeyChangeStuck(group)
          ? 'Last change not sent, see group info'
          : group.keyEpoch == 0
          ? 'Waiting to join…'
          : groupMembers.length == 1
          ? '1 member'
          : '${groupMembers.length} members';
    } else if (channel == null) {
      status = null;
    } else {
      status = switch (connection) {
        ConnectionStatus.offline || ConnectionStatus.disconnected => 'Offline',
        ConnectionStatus.connecting || null => 'Connecting…',
        ConnectionStatus.connected =>
          mailboxUnknown ? 'Waiting for your contact' : 'Connected',
      };
    }

    void openInfo() => context.push('/groups/$id/info');
    final textScaler = MediaQuery.textScalerOf(context);
    final above =
        MediaQuery.paddingOf(context).top + ChatHeader.heightFor(textScaler);

    return Scaffold(
      backgroundColor: AppColors.of(context).wall,
      appBar: ChatHeader(
        conversationId: id,
        name: group?.label ?? channel?.label ?? '',
        isGroup: group != null,
        status: status,
        textScaler: textScaler,
        onTap: group != null ? openInfo : null,
        menu: {
          if (group != null) 'Group info': openInfo,
          if (group == null && channel != null) ...{
            'QR code': () => _showQrCode(channel),
            'Change name': () => showChangeNameDialog(
              context,
              ref.read(channelRepositoryProvider),
              id,
              channel.label,
            ),
            if (pairing != null && pairing is! PairingNone)
              'Compare words': () => context.push('/channels/$id/words'),
            'Status': () => context.push('/channels/$id/status'),
            'Connection doctor': () => context.push('/channels/$id/doctor'),
            'Remove contact': () => _removeContact(channel.label),
          },
        },
      ),
      bottomNavigationBar: ChatBottomBar(
        above: above,
        child: isOut
            ? OutNotice(groupOutText(left: left))
            : ChatComposer(
                controller: _messageController,
                onSend: _sendMessage,
              ),
      ),
      body: messagesAsync.when(
        data: (_) {
          if (messages.isEmpty && !suggestSecondAdmin) {
            // Nothing to invite to where nothing can be written.
            return isOut
                ? const SizedBox.shrink()
                : const Center(child: Text('Say hi!'));
          }
          return MessageList(
            key: _list,
            controller: _scroll,
            onJumped: _markReadIfSeen,
            messages: messages,
            groupNames: groupNames,
            footer: suggestSecondAdmin ? SecondAdminCard(groupId: id) : null,
            bubble: (index) {
              final msg = messages[index];
              // T114: the message says which way it went.
              final isMine = msg.direction == MessageDirection.outgoing;
              final text = waiting[index];
              return MessageBubble(
                message: msg,
                isMine: isMine,
                // MS08: authenticated sender name for group messages.
                senderName: !isMine && msg.senderMemberId != null
                    ? groupNames.of(msg.senderMemberId!)
                    : null,
                waiting: text,
                // Once per run of messages waiting for the same.
                showWaiting: index == 0 || waiting[index - 1] != text,
                onTap: isMine
                    ? () => showDeliveryDetails(
                        context,
                        msg,
                        isOut: isOut,
                        waiting: text,
                        onRetry: () => _retryNow(msg.id),
                      )
                    : null,
              );
            },
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, s) {
          debugPrint('Loading the messages failed (${e.runtimeType})');
          return const Center(child: Text('Could not load the messages.'));
        },
      ),
    );
  }
}
