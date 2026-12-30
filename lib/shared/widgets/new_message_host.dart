import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:redpanda/repositories/conversation_preview_repository.dart';
import 'package:redpanda/router.dart';
import 'package:redpanda/services/message_sync_service.dart';
import 'package:redpanda/shared/widgets/message_preview.dart';
import 'package:redpanda/shared/widgets/new_message_strip.dart';

/// Shows [NewMessageStrip] over every page of the app while it is open.
///
/// A message counts when [MessageSyncService.newMessages] reports it (stored
/// for the first time: no re-delivery, no own message, no ack) and its chat
/// is not the page on top. Messages that arrive close together become one
/// strip; while a strip is up, further messages are added to it. Messages
/// that arrive while the app is in the background wait for the return.
class NewMessageHost extends ConsumerStatefulWidget {
  final Widget child;

  /// How long arrivals are collected before the strip appears.
  final Duration collect;

  /// How long the strip stays after its last change.
  final Duration visible;

  /// How long the strip stays at most in one go, however many messages come.
  final Duration maxVisible;

  const NewMessageHost({
    super.key,
    required this.child,
    this.collect = const Duration(milliseconds: 500),
    this.visible = const Duration(seconds: 4),
    this.maxVisible = const Duration(seconds: 10),
  });

  @override
  ConsumerState<NewMessageHost> createState() => _NewMessageHostState();
}

class _Strip {
  final int id;
  final Set<String> chats;
  final int count;
  final String title;
  final String body;
  final bool isGroup;

  const _Strip(
    this.id,
    this.chats,
    this.count,
    this.title,
    this.body,
    this.isGroup,
  );

  /// The chat to open on tap; null when the strip stands for several chats.
  String? get conversationId => chats.length == 1 ? chats.single : null;
}

class _NewMessageHostState extends ConsumerState<NewMessageHost>
    with WidgetsBindingObserver {
  StreamSubscription<NewMessage>? _subscription;
  late final GoRouter _router;
  final _pending = <NewMessage>[];
  Timer? _collectTimer;
  Timer? _hideTimer;
  Timer? _maxTimer;
  _Strip? _strip;

  /// The messages the visible strip stands for, to show it again after a
  /// stay in the background.
  final _shown = <NewMessage>[];
  int _nextId = 0;
  bool _background = false;

  @override
  void initState() {
    super.initState();
    _router = ref.read(routerProvider);
    _subscription = ref.read(newMessagesProvider).listen(_onMessage);
    _background = _isBackground(WidgetsBinding.instance.lifecycleState);
    WidgetsBinding.instance.addObserver(this);
    _router.routerDelegate.addListener(_onRoute);
  }

  @override
  void dispose() {
    _router.routerDelegate.removeListener(_onRoute);
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_subscription?.cancel());
    _collectTimer?.cancel();
    _hideTimer?.cancel();
    _maxTimer?.cancel();
    super.dispose();
  }

  static bool _isBackground(AppLifecycleState? state) =>
      state == AppLifecycleState.paused ||
      state == AppLifecycleState.hidden ||
      state == AppLifecycleState.detached;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final wasBackground = _background;
    _background = _isBackground(state);
    if (!wasBackground && _background && _strip != null) {
      // Nobody sees the strip: show it again on return.
      _pending.insertAll(0, _shown);
      _hide();
    }
    if (wasBackground && !_background) _scheduleFlush();
  }

  /// Locations of the pages in the stack, bottom first.
  List<String> _stack() => [
    for (final match in _router.routerDelegate.currentConfiguration.matches)
      match.matchedLocation,
  ];

  /// A chat page only counts as seen while it is the page on top.
  bool _isOnTop(String conversationId) {
    final stack = _stack();
    return stack.isNotEmpty && stack.last == '/chat/$conversationId';
  }

  /// The strip goes when the chat it stands for comes into view otherwise.
  void _onRoute() {
    scheduleMicrotask(() {
      final id = _strip?.conversationId;
      if (mounted && id != null && _isOnTop(id)) _hide();
    });
  }

  void _onMessage(NewMessage message) {
    if (!_background && _isOnTop(message.conversationId)) return;
    _pending.add(message);
    _scheduleFlush();
  }

  void _scheduleFlush() {
    if (_background || _pending.isEmpty) return;
    _collectTimer ??= Timer(widget.collect, () {
      _collectTimer = null;
      // Paused meanwhile: keep them for the return.
      if (!_background) unawaited(_flush());
    });
  }

  Future<void> _flush() async {
    try {
      await _flushBatch();
    } catch (e) {
      // Never the text of a message.
      debugPrint('NewMessageHost: could not show the strip (${e.runtimeType})');
    }
  }

  Future<void> _flushBatch() async {
    final batch = [
      for (final message in _pending)
        if (!_isOnTop(message.conversationId)) message,
    ];
    _pending.clear();
    if (batch.isEmpty) return;
    final repository = ref.read(conversationPreviewRepositoryProvider);
    final labels = <String, ConversationLabel>{};
    for (final id in {for (final message in batch) message.conversationId}) {
      final label = await repository.labelOf(id);
      if (label != null) labels[id] = label;
    }
    final known = [
      for (final message in batch)
        if (labels.containsKey(message.conversationId)) message,
    ];
    if (known.isEmpty) return;
    String? detail;
    if (known.length == 1) {
      final message = known.single;
      final sender = message.senderMemberId == null
          ? null
          : await repository.memberName(
              message.conversationId,
              message.senderMemberId!,
            );
      detail = messageLine(
        text: message.content,
        fromGroupMember: message.senderMemberId != null,
        senderName: sender,
      );
    }
    if (!mounted) return;

    final previous = _strip;
    _shown.addAll(known);
    final chats = {
      ...?previous?.chats,
      for (final message in known) message.conversationId,
    };
    final count = (previous?.count ?? 0) + known.length;
    final title = chats.length > 1
        ? 'RedPanda'
        : labels[chats.single]?.title ?? previous?.title ?? 'RedPanda';
    _show(
      _Strip(
        previous?.id ?? _nextId++,
        chats,
        count,
        title,
        count == 1 ? detail! : '$count new messages',
        chats.length == 1 && (labels[chats.single]?.isGroup ?? false),
      ),
    );
  }

  void _show(_Strip strip) {
    _hideTimer?.cancel();
    _hideTimer = Timer(widget.visible, _hide);
    // Steady traffic keeps the strip up only so long.
    if (_strip == null) _maxTimer = Timer(widget.maxVisible, _hide);
    setState(() => _strip = strip);
  }

  void _hide() {
    _hideTimer?.cancel();
    _maxTimer?.cancel();
    _shown.clear();
    if (_strip != null) setState(() => _strip = null);
  }

  void _open(_Strip strip) {
    _hide();
    final conversationId = strip.conversationId;
    if (conversationId == null) {
      if (_stack().first == '/') _popTo(0);
    } else {
      _openChat(conversationId);
    }
  }

  void _popTo(int index) {
    // A dialog or sheet on top would swallow a pop: close those first.
    _router.routerDelegate.navigatorKey.currentState?.popUntil(
      (route) => route is! PopupRoute,
    );
    final pops = _stack().length - 1 - index;
    for (var i = 0; i < pops; i++) {
      _router.pop();
    }
  }

  /// Opens the chat on top of the open pages, so they stay as they are; a chat
  /// that is already open further down is returned to, never opened twice.
  /// What was typed in a chat page that is left is kept by
  /// [messageDraftsProvider].
  void _openChat(String conversationId) {
    final target = '/chat/$conversationId';
    final index = _stack().lastIndexOf(target);
    if (index >= 0) {
      _popTo(index);
    } else {
      unawaited(_router.push(target));
    }
  }

  @override
  Widget build(BuildContext context) {
    final strip = _strip;
    final still = MediaQuery.disableAnimationsOf(context);
    return Stack(
      children: [
        widget.child,
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: AnimatedSwitcher(
            duration: still ? Duration.zero : const Duration(milliseconds: 250),
            transitionBuilder: (child, animation) => still
                ? child
                : SlideTransition(
                    position: Tween(
                      begin: const Offset(0, -1),
                      end: Offset.zero,
                    ).animate(animation),
                    child: child,
                  ),
            child: strip == null
                ? const SizedBox.shrink(key: ValueKey('none'))
                : Material(
                    key: ValueKey(strip.id),
                    type: MaterialType.transparency,
                    child: Dismissible(
                      key: ValueKey('dismiss-${strip.id}'),
                      direction: DismissDirection.up,
                      onDismissed: (_) => _hide(),
                      child: NewMessageStrip(
                        title: strip.title,
                        body: strip.body,
                        conversationId: strip.conversationId,
                        isGroup: strip.isGroup,
                        onTap: () => _open(strip),
                        onDismiss: _hide,
                      ),
                    ),
                  ),
          ),
        ),
      ],
    );
  }
}
