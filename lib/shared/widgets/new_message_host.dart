import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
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
/// strip.
class NewMessageHost extends ConsumerStatefulWidget {
  final Widget child;

  /// How long arrivals are collected before the strip appears.
  final Duration collect;

  /// How long the strip stays.
  final Duration visible;

  const NewMessageHost({
    super.key,
    required this.child,
    this.collect = const Duration(milliseconds: 500),
    this.visible = const Duration(seconds: 4),
  });

  @override
  ConsumerState<NewMessageHost> createState() => _NewMessageHostState();
}

class _Strip {
  final int id;

  /// The chat to open on tap; null when the strip stands for several chats.
  final String? conversationId;
  final String title;
  final String body;

  const _Strip(this.id, this.conversationId, this.title, this.body);
}

class _NewMessageHostState extends ConsumerState<NewMessageHost> {
  StreamSubscription<NewMessage>? _subscription;
  final _pending = <NewMessage>[];
  Timer? _collectTimer;
  Timer? _hideTimer;
  _Strip? _strip;
  int _nextId = 0;

  @override
  void initState() {
    super.initState();
    _subscription = ref.read(newMessagesProvider).listen(_onMessage);
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    _collectTimer?.cancel();
    _hideTimer?.cancel();
    super.dispose();
  }

  /// Locations of the pages in the stack, bottom first.
  List<String> _stack() => [
    for (final match
        in ref.read(routerProvider).routerDelegate.currentConfiguration.matches)
      match.matchedLocation,
  ];

  /// A chat page only counts as seen while it is the page on top.
  bool _isOnTop(String conversationId) {
    final stack = _stack();
    return stack.isNotEmpty && stack.last == '/chat/$conversationId';
  }

  void _onMessage(NewMessage message) {
    if (_isOnTop(message.conversationId)) return;
    _pending.add(message);
    _collectTimer ??= Timer(widget.collect, _flush);
  }

  Future<void> _flush() async {
    _collectTimer = null;
    final batch = [
      for (final message in _pending)
        if (!_isOnTop(message.conversationId)) message,
    ];
    _pending.clear();
    if (batch.isEmpty) return;
    final repository = ref.read(conversationPreviewRepositoryProvider);
    final chats = {for (final message in batch) message.conversationId};
    final title = chats.length == 1
        ? await repository.labelOf(chats.single)
        : null;
    String body;
    if (batch.length == 1) {
      final message = batch.single;
      if (title == null) return;
      final sender = message.senderMemberId == null
          ? null
          : await repository.memberName(
              message.conversationId,
              message.senderMemberId!,
            );
      body = messageLine(
        text: message.content,
        fromGroupMember: message.senderMemberId != null,
        senderName: sender,
      );
    } else {
      body = '${batch.length} new messages';
    }
    if (!mounted) return;
    _show(
      _Strip(
        _nextId++,
        chats.length == 1 ? chats.single : null,
        title?.title ?? 'RedPanda',
        body,
      ),
    );
  }

  void _show(_Strip strip) {
    _hideTimer?.cancel();
    _hideTimer = Timer(widget.visible, _hide);
    setState(() => _strip = strip);
  }

  void _hide() {
    _hideTimer?.cancel();
    if (_strip != null) setState(() => _strip = null);
  }

  void _open(_Strip strip) {
    _hide();
    final conversationId = strip.conversationId;
    if (conversationId == null) {
      unawaited(_goHome());
    } else {
      unawaited(_openChat(conversationId));
    }
  }

  Future<void> _goHome() async {
    if (_stack().length > 1) ref.read(routerProvider).go('/');
  }

  /// Opens the chat with at most one chat page in the stack: from the
  /// overview it is pushed, from anywhere else the stack is reset to the
  /// overview first.
  Future<void> _openChat(String conversationId) async {
    final router = ref.read(routerProvider);
    if (_stack().length != 1 || _stack().single != '/') {
      final atHome = Completer<void>();
      void check() {
        final stack = _stack();
        if (stack.length == 1 && stack.single == '/' && !atHome.isCompleted) {
          atHome.complete();
        }
      }

      router.routerDelegate.addListener(check);
      router.go('/');
      try {
        await atHome.future.timeout(const Duration(seconds: 2));
      } on TimeoutException {
        return;
      } finally {
        router.routerDelegate.removeListener(check);
      }
    }
    unawaited(router.push('/chat/$conversationId'));
  }

  @override
  Widget build(BuildContext context) {
    final strip = _strip;
    return Stack(
      children: [
        widget.child,
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            transitionBuilder: (child, animation) => SlideTransition(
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
                        onTap: () => _open(strip),
                      ),
                    ),
                  ),
          ),
        ),
      ],
    );
  }
}
