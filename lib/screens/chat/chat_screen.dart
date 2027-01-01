import 'dart:async';
import 'dart:math' show max, min;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:redpanda/database/counterpart_oh.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/aurora_look.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/domain/waiting_text.dart';
import 'package:redpanda/repositories/channel_repository.dart';
import 'package:redpanda/repositories/chat_state_repository.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/repositories/message_repository.dart';
import 'package:redpanda/repositories/picture_repository.dart';
import 'package:redpanda/screens/chat/picture_box.dart';
import 'package:redpanda/screens/chat/picture_draft.dart';
import 'package:redpanda/screens/chat/picture_providers.dart';
import 'package:redpanda/screens/chat/picture_view.dart';
import 'package:redpanda/services/picture_service.dart';
import 'package:redpanda/repositories/profile_repository.dart';
import 'package:redpanda/repositories/reaction_repository.dart';
import 'package:redpanda/repositories/sign_repository.dart';
import 'package:redpanda/router.dart';
import 'package:redpanda/screens/chat/chat_composer.dart';
import 'package:redpanda/screens/chat/chat_header.dart';
import 'package:redpanda/screens/chat/delivery_sheet.dart';
import 'package:redpanda/screens/chat/message_bubble.dart';
import 'package:redpanda/screens/chat/message_list.dart';
import 'package:redpanda/screens/chat/message_menu.dart';
import 'package:redpanda/screens/chat/reply.dart';
import 'package:redpanda/screens/chat/share_qr_dialog.dart';
import 'package:redpanda/screens/contact/change_name_dialog.dart';
import 'package:redpanda/screens/contact/remove_contact_dialog.dart';
import 'package:redpanda/screens/group/group_actions.dart';
import 'package:redpanda/screens/home/chat_time.dart';
import 'package:redpanda/screens/pairing/aurora_sky.dart';
import 'package:redpanda/screens/pairing/words_screen.dart';
import 'package:redpanda/services/contact_code_service.dart';
import 'package:redpanda/services/message_sync_service.dart';
import 'package:redpanda/services/outbox_service.dart';
import 'package:redpanda/services/pairing_service.dart';
import 'package:redpanda/services/sign_service.dart';
import 'package:redpanda/shared/app_theme.dart';
import 'package:redpanda/shared/page_on_top.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart'
    show ConnectionStatus, MessageBody, Reaction, ReactionKind;

/// The time the header of a chat counts its days from.
final chatClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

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
  late final SignService _signs;

  /// Whether this is a 1:1 chat, and whether the signs were told it is shown.
  bool _oneToOne = false;
  bool _shown = false;

  /// Looks at the bubbles in view at most this often.
  static const _lookEvery = Duration(milliseconds: 250);
  Timer? _lookTimer;
  final _reported = <String>{};

  /// What was in view at the last look: a bubble counts at the second one in
  /// a row, so what flies by does not.
  Set<String> _inView = {};

  /// Renews the day in the header.
  Timer? _midnight;

  /// The picture above the composer.
  late final PictureDraft _picture;

  /// Whether a picture is shown in full, which covers the messages.
  bool _viewing = false;

  /// The message the next one answers. Not stored: it goes with the page.
  Message? _replyTo;

  void _reply(Message? message) => setState(() => _replyTo = message);

  @override
  void initState() {
    super.initState();
    _picture = PictureDraft(
      widget.conversationId,
      ref.read(picturePickerProvider),
      ref.read(picturePreparerProvider),
    );
    unawaited(_picture.restore());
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
    _signs = ref.read(signServiceProvider);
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
    _reportShown();
  });

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _flushDraft();
      _inView = {};
    }
    _markReadIfSeen();
    if (state == AppLifecycleState.resumed) {
      _lookSoon();
      // Timers may have slept over midnight.
      setState(() {});
    }
  }

  /// Tells the signs when this chat opens, is covered or comes back. A dialog
  /// or sheet above it is no page and keeps it open.
  void _reportShown() {
    if (!mounted) return;
    final shown =
        _oneToOne && isOnTop(_router, '/chat/${widget.conversationId}');
    if (shown != _shown) {
      _shown = shown;
      _inView = {};
      unawaited(
        shown
            ? _signs.chatShown(widget.conversationId)
            : _signs.chatHidden(widget.conversationId),
      );
    }
    _lookSoon();
  }

  void _lookSoon() {
    if (_shown) _lookTimer ??= Timer(_lookEvery, _reportSeen);
  }

  /// The incoming messages on screen were seen by the reader.
  void _reportSeen() {
    _lookTimer = null;
    if (!mounted || !_shown || _viewing) return;
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    if (!isOnTop(_router, '/chat/${widget.conversationId}')) return;
    final before = _inView;
    _inView = {...?_list.currentState?.seenIds()};
    final ids = [
      for (final id in _inView)
        if (before.contains(id) && _reported.add(id)) id,
    ];
    // What came into view since the last look gets its second one.
    if (_inView.any((id) => !_reported.contains(id))) _lookSoon();
    if (ids.isNotEmpty) unawaited(_signs.seen(widget.conversationId, ids));
  }

  /// Messages count as read while they are in view: this page on top, the app
  /// in the foreground and the list at the newest one.
  void _markReadIfSeen() {
    if (!mounted || _latestId <= _readId || _viewing) return;
    if (isInBackground(WidgetsBinding.instance.lifecycleState)) return;
    if (!isOnTop(_router, '/chat/${widget.conversationId}')) return;
    // [MessageList.onJumped] looks again after a jump.
    if (_list.currentState?.jumping ?? false) return;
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
    _lookTimer?.cancel();
    _midnight?.cancel();
    if (_shown) unawaited(_signs.chatHidden(widget.conversationId));
    _messageController.removeListener(_onText);
    _messageController.dispose();
    _picture.dispose();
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
    if (_picture.preparing) return;
    final jpeg = _picture.jpeg;
    if (jpeg != null) return _sendPicture(jpeg, content);
    if (content.isEmpty) return;
    final replyTo = _replyTo?.messageId;
    _reply(null);
    _messageController.clear();
    _draftTimer?.cancel();
    _draftDirty = false;
    _storeDraft('');
    _list.currentState?.jumpToNewest();

    // T143: no sender id — an outgoing row's author is the local user by
    // definition (Messages.direction), so the user row is not looked up.
    await ref
        .read(outboxServiceProvider)
        .enqueue(
          conversationId: widget.conversationId,
          body: MessageBody(text: content, replyTo: replyTo),
        );
  }

  /// Picture and caption go as one message.
  Future<void> _sendPicture(Uint8List jpeg, String caption) async {
    if (captionTooLong(caption)) return;
    final pictures = ref.read(pictureServiceProvider);
    final typed = _messageController.text;
    final reply = _replyTo;
    _reply(null);
    _picture.drop();
    _messageController.clear();
    _draftTimer?.cancel();
    _draftDirty = false;
    _storeDraft('');
    _list.currentState?.jumpToNewest();
    try {
      await pictures.send(
        widget.conversationId,
        jpeg,
        caption,
        replyTo: reply?.messageId,
      );
    } catch (e) {
      debugPrint('Sending the picture failed (${e.runtimeType})');
      if (!mounted) return _storeDraft(typed);
      // Before what was typed meanwhile.
      final since = _messageController.text;
      _messageController.text = [
        typed,
        since,
      ].where((t) => t.isNotEmpty).join(' ');
      _picture.putBack(jpeg);
      // With its picture, unless something else is answered by now.
      if (identical(_picture.jpeg, jpeg)) _reply(_replyTo ?? reply);
    }
  }

  void _react(String target, ReactionKind kind) => unawaited(
    ref
        .read(outboxServiceProvider)
        .react(widget.conversationId, target, kind)
        .then<void>(
          (_) {},
          onError: (Object e) {
            debugPrint('Reacting failed (${e.runtimeType})');
          },
        ),
  );

  Future<void> _choosePicture() async {
    final source = await choosePictureSource(context);
    if (source != null && mounted) await _picture.pick(source);
  }

  Future<void> _viewPicture(
    String file,
    String label,
    void Function(BuildContext) onInfo,
  ) async {
    final bytes = await ref.read(pictureReaderProvider)(file);
    if (!mounted || _viewing) return;
    // The file is gone: the box says so, the details stay reachable.
    if (bytes == null) return onInfo(context);
    _viewing = true;
    // A page, not a dialog, so that the drag from the left edge leaves it.
    await Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        builder: (_) => PictureView(
          bytes: bytes,
          label: label,
          saver: ref.read(gallerySaverProvider),
          onInfo: onInfo,
        ),
      ),
    );
    _viewing = false;
    if (!mounted) return;
    _markReadIfSeen();
    _lookSoon();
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

  /// "Online", when the contact was last there, or nothing.
  String? _presenceLine(ContactPresence? presence, SignSwitches? switches) {
    _midnight?.cancel();
    if (presence == null || !(switches?.showOnline ?? false)) return null;
    if (presence.online) return 'Online';
    final last = presence.lastOnline;
    if (last == null) return null;
    final now = ref.read(chatClockProvider)();
    _midnight = Timer(
      DateTime(now.year, now.month, now.day + 1).difference(now),
      () => setState(() {}),
    );
    return lastOnlineLabel(last, now, clock: (t) => clockTime(context, t));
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
    final remove = await confirmRemoveContact(context, name);
    if (!remove || !mounted) return;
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
    // A picture without a free place does not go yet.
    final inLine = requeued && await _waitsForPlace(messageRowId);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            inLine
                ? _waitingForPlace
                : requeued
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

  static const _waitingForPlace = 'Waiting for earlier photos';

  static bool _placesTaken(Iterable<PictureRow> rows) =>
      rows.where((r) => r.outgoing && r.state == SendState.sending).length >=
      picturePlaces;

  Future<bool> _waitsForPlace(int messageRowId) async {
    final message = await ref
        .read(messageRepositoryProvider)
        .getMessage(messageRowId);
    if (message?.type != MessageType.picture) return false;
    final rows = await ref.read(
      chatPicturesProvider(widget.conversationId).future,
    );
    return rows[(message!.messageId ?? '', true)]?.state == SendState.waiting &&
        !await PictureRepository(
          ref.read(dbProvider),
        ).placeFree(message, DateTime.now());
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

    final oneToOne =
        ref.watch(groupsProvider).hasValue && group == null && channel != null;
    _oneToOne = oneToOne;
    // After the layout: what is on screen is known then.
    WidgetsBinding.instance.addPostFrameCallback((_) => _reportShown());
    final switches = ref.watch(signSwitchesProvider);
    final presence = oneToOne
        ? ref.watch(contactPresenceProvider(id)).value
        : null;
    bool readByContact(Message msg) =>
        oneToOne &&
        (switches?.readReceipts ?? false) &&
        msg.direction == MessageDirection.outgoing &&
        msg.readState == ReadState.readByContact;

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

    final pictures = ref.watch(chatPicturesProvider(id)).value;
    PictureRow? sentPicture(Message msg) =>
        msg.direction == MessageDirection.outgoing &&
            msg.type == MessageType.picture
        ? (pictures?[(msg.messageId ?? '', true)])
        : null;
    // As they read here: a picture is delivered once the contact has all of it.
    final shown = [
      for (final msg in messages) shownState(msg, sentPicture(msg)),
    ];
    bool wasRead(int index) =>
        readByContact(messages[index]) &&
        (sentPicture(messages[index])?.state ?? SendState.complete) ==
            SendState.complete;
    final reactions = ref.watch(reactionsProvider(id)).value;

    String? waitingFor(Message msg) =>
        msg.direction == MessageDirection.outgoing &&
            MessageType.isFromPerson(msg.type) &&
            !readByContact(msg)
        ? waitingText(
            msg,
            now: DateTime.now(),
            connected: connected,
            contact: group == null ? channel?.label ?? 'your contact' : null,
            mailboxUnknown: mailboxUnknown,
            showedCode: channel?.authPrivateKey != null,
            isOut: isOut,
          )
        : null;
    // With the pictures as [held] now: an open sheet asks again.
    String? lineOf(Message msg, Map<(String, bool), PictureRow>? held) {
      final line = waitingFor(msg);
      final waits = held?[(msg.messageId ?? '', true)]?.state;
      return line != null &&
              connected &&
              waits == SendState.waiting &&
              _placesTaken(held!.values)
          ? _waitingForPlace
          : line;
    }

    final waiting = [for (final msg in messages) lineOf(msg, pictures)];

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
          mailboxUnknown
              ? 'Waiting for your contact'
              : _presenceLine(presence, switches),
      };
    }

    // What a quote can show: the messages of people in this chat.
    final byNetworkId = {
      for (final msg in messages)
        if (MessageType.isFromPerson(msg.type) && msg.messageId != null)
          msg.messageId!: msg,
    };
    Quote quoteOf(Message msg) => (
      name: msg.direction == MessageDirection.outgoing
          ? 'You'
          : msg.senderMemberId != null
          ? groupNames.of(msg.senderMemberId!)
          : channel?.label ?? '',
      text: msg.type == MessageType.picture ? 'Photo' : msg.content,
    );
    bool canAnswer(Message msg) =>
        !isOut && Reaction.isMessageId(msg.messageId ?? '');

    void openInfo() => context.push('/groups/$id/info');
    final height = ChatHeader.heightFor(context, status);
    final above = MediaQuery.paddingOf(context).top + height;
    final words = group == null && pairing is PairingWords ? pairing : null;
    final look = words == null ? null : AuroraLook.from(words.light);
    final dark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: AppColors.of(context).bg,
      extendBodyBehindAppBar: true,
      appBar: ChatHeader(
        name: group?.label ?? channel?.label ?? '',
        status: status,
        height: height,
        onTap: group != null
            ? openInfo
            : words == null
            ? null
            : () => context.push(
                '/channels/$id/${words.compared ? 'light' : 'words'}',
              ),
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
            : ListenableBuilder(
                listenable: Listenable.merge([_picture, _messageController]),
                builder: (context, _) => LayoutBuilder(
                  builder: (context, constraints) {
                    final reply = _replyTo;
                    final only = reply == null && _picture.isEmpty;
                    // One line of the field stays, whatever is above it.
                    final line =
                        MediaQuery.textScalerOf(context).scale(17) * 1.3;
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          flex: only ? 0 : 1,
                          child: SingleChildScrollView(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (reply != null)
                                  ReplyPreview(
                                    quote: quoteOf(reply),
                                    onCancel: () => _reply(null),
                                  ),
                                PicturePreview(
                                  draft: _picture,
                                  caption: _messageController,
                                ),
                              ],
                            ),
                          ),
                        ),
                        // Laid out first, so it has what it needs and what is
                        // above it scrolls in the rest.
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: only
                                ? constraints.maxHeight
                                : min(
                                    constraints.maxHeight,
                                    max(line + 26, constraints.maxHeight - 56),
                                  ),
                          ),
                          child: ChatComposer(
                            controller: _messageController,
                            onSend:
                                _picture.preparing ||
                                    _picture.jpeg != null &&
                                        captionTooLong(_messageController.text)
                                ? null
                                : _sendMessage,
                            onPicture: oneToOne ? _choosePicture : null,
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
      ),
      // Under the bar, whose height the body learns as padding.
      body: Builder(
        builder: (context) {
          final top = MediaQuery.paddingOf(context).top;
          final content = messagesAsync.when(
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
                topInset: top,
                onJumped: _markReadIfSeen,
                onMoved: _lookSoon,
                messages: messages,
                groupNames: groupNames,
                footer: suggestSecondAdmin
                    ? SecondAdminCard(groupId: id)
                    : null,
                state: (index) => MessageBubble.stateOf(
                  shown[index],
                  waiting: waiting[index],
                  read: wasRead(index),
                ),
                alone: (index) => MessageBubble.standsAlone(
                  shown[index],
                  waiting: waiting[index],
                ),
                bubble: (index, {required line, required first}) {
                  final msg = shown[index];
                  // T114: the message says which way it went.
                  final isMine = msg.direction == MessageDirection.outgoing;
                  final text = waiting[index];
                  final read = wasRead(index);
                  // The message arrived, the picture did not.
                  final photoLost =
                      msg.status == MessageStatus.failed &&
                      messages[index].status == MessageStatus.delivered;
                  // Only a message the outbox still has goes again.
                  final stored = messages[index].status;
                  final retry =
                      stored == MessageStatus.pending ||
                      stored == MessageStatus.failed;
                  void details(BuildContext context) => showDeliveryDetails(
                    context,
                    msg,
                    isOut: isOut,
                    waiting: (row) =>
                        lineOf(row, ref.read(chatPicturesProvider(id)).value),
                    onRetry: () => _retryNow(msg.id),
                    read: read,
                    retry: retry,
                    photoLost: photoLost,
                    now: ref.read(chatClockProvider)(),
                  );
                  final picture = msg.type == MessageType.picture && oneToOne
                      ? PictureShown.of(
                          msg,
                          outgoing: isMine,
                          pictures: pictures,
                        )
                      : null;
                  final label = [
                    isMine ? 'Your photo' : 'Photo from ${channel?.label}',
                    if (msg.content.isNotEmpty) msg.content,
                  ].join(', ');
                  final file = picture?.name;
                  final row = messages[index];
                  final answer = canAnswer(row) ? () => _reply(row) : null;
                  final target = byNetworkId[row.replyTo];
                  final said = reactions?[row.messageId];
                  return MessageBubble(
                    reactions: reactions == null
                        ? null
                        : said ?? const MessageReactions({}, null),
                    message: msg,
                    isMine: isMine,
                    // MS08: authenticated sender name for group messages.
                    senderName: !isMine && msg.senderMemberId != null
                        ? groupNames.of(msg.senderMemberId!)
                        : null,
                    showName: first,
                    waiting: text,
                    read: read,
                    photoLost: photoLost,
                    line: line,
                    picture: picture == null
                        ? null
                        : PictureBox(
                            shown: picture,
                            label: label,
                            color: isMine
                                ? AppColors.of(context).onMine
                                : AppColors.of(context).ink,
                          ),
                    onTap: file == null
                        ? () => details(context)
                        : () => _viewPicture(file, label, details),
                    onLongPress: () => showMessageMenu(
                      context,
                      text: row.content,
                      onReply: answer,
                      onInfo: () => details(context),
                      own: said?.own,
                      // What can be answered can be reacted to.
                      onReact: answer == null
                          ? null
                          : (kind) => _react(row.messageId!, kind),
                    ),
                    onReply: answer,
                    quote: row.replyTo == null
                        ? null
                        : target == null
                        ? missingQuote
                        : quoteOf(target),
                    onQuoteTap: target == null
                        ? null
                        : () => _list.currentState?.jumpTo(target.id),
                  );
                },
              );
            },
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, s) {
              debugPrint('Loading the messages failed (${e.runtimeType})');
              return const Center(child: Text('Could not load the messages.'));
            },
          );
          return Stack(
            children: [
              if (look != null)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: max(210, top + 100),
                  child: AuroraSky.breath(
                    look: look,
                    // Faint enough for 4.5:1 under the texts of the bar, and
                    // from its lower edge on for the small ones of the list.
                    strength: dark ? chatLightDark : chatLightLight,
                    under: dark ? chatLightUnderDark : chatLightUnderLight,
                    edge: top,
                  ),
                ),
              Positioned.fill(
                child: _FadeUnderBar(top: top, child: content),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// How dense the light behind the head of a chat gets at most.
const chatLightLight = 0.30;
const chatLightDark = 0.42;

/// And from the lower edge of the bar on: grey, blue and red small text keeps
/// 4.5:1 over it whatever its colour.
const chatLightUnderLight = 0.10;
const chatLightUnderDark = 0.20;

/// How much of the list still shows through the texts of the bar.
const chatFadeUnderBar = 0.1;

/// Lets what scrolls under the bar fade out, so that the bar stays readable.
class _FadeUnderBar extends StatelessWidget {
  final double top;
  final Widget child;

  const _FadeUnderBar({required this.top, required this.child});

  @override
  Widget build(BuildContext context) => ShaderMask(
    blendMode: BlendMode.dstIn,
    shaderCallback: (bounds) {
      double at(double y) =>
          bounds.height <= 0 ? 0 : (y / bounds.height).clamp(0, 1);
      return LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: [0, at(top - 6), at(top + 6)],
        colors: [
          const Color(0x00000000),
          const Color.from(alpha: chatFadeUnderBar, red: 0, green: 0, blue: 0),
          const Color(0xFF000000),
        ],
      ).createShader(bounds);
    },
    child: child,
  );
}
