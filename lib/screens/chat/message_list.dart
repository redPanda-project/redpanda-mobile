import 'dart:math' show max, min;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/domain/message_direction.dart';
import 'package:redpanda/screens/chat/message_bubble.dart' show clockTime;
import 'package:redpanda/screens/home/chat_time.dart';
import 'package:redpanda/shared/app_theme.dart';

/// How far from the newest message still counts as being at it.
const double _atNewest = 40;

/// What the row of a bubble and of a group line is high at least.
const double _leastBubble = 36, _leastLine = 20;

/// The messages of a chat, newest at the bottom, with a button back down.
///
/// Whoever reads further up keeps the place: what arrives from then on goes
/// into a list of its own which grows downwards, so nothing above it moves.
class MessageList extends StatefulWidget {
  final ScrollController controller;

  /// Newest first.
  final List<Message> messages;
  final GroupNames groupNames;

  /// Below the newest message.
  final Widget? footer;

  /// The bubble of `messages[index]`, with its [line] for time and state if
  /// it is the last of a run; [first] is the first of one.
  final Widget Function(int index, {required bool line, required bool first})
  bubble;

  /// What is said under an own message; null for others. A run has one.
  final String? Function(int index) state;

  /// Whether `messages[index]` always has its own line.
  final bool Function(int index) alone;

  /// How much of the top of the list lies under the bar.
  final double topInset;

  /// Called once the list stands at the newest after a jump.
  final VoidCallback onJumped;

  /// Called when other bubbles may be in view: after a scroll or a layout.
  final VoidCallback onMoved;

  const MessageList({
    super.key,
    required this.controller,
    required this.messages,
    required this.groupNames,
    required this.bubble,
    required this.state,
    required this.alone,
    this.topInset = 0,
    required this.onJumped,
    required this.onMoved,
    this.footer,
  });

  /// Whether the newest message is in view.
  static bool isAtNewest(ScrollController controller) =>
      !controller.hasClients ||
      controller.position.pixels - controller.position.minScrollExtent <=
          _atNewest;

  @override
  State<MessageList> createState() => MessageListState();
}

class MessageListState extends State<MessageList> {
  var _center = GlobalKey();
  var _below = GlobalKey();

  /// Whether the footer went away during this split.
  bool _footerHidden = false;

  /// The built bubbles of incoming messages.
  final _bubbles = <_SeeableState>{};

  /// The incoming messages with at least half of their bubble, or of the
  /// list, on screen.
  List<String> seenIds() {
    final list = context.findRenderObject();
    if (list is! RenderBox || !list.hasSize) return const [];
    final all = list.localToGlobal(Offset.zero) & list.size;
    // What is behind the bar is not seen.
    final view = Rect.fromLTRB(
      all.left,
      all.top + widget.topInset,
      all.right,
      all.bottom,
    );
    final ids = <String>[];
    for (final bubble in _bubbles) {
      final box = bubble.context.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      final shown = min(rect.bottom, view.bottom) - max(rect.top, view.top);
      if (shown > 0 && shown * 2 >= min(rect.height, view.height)) {
        ids.add(bubble.widget.messageId);
      }
    }
    return ids;
  }

  /// Which rows had their line when last built, by row id, with what was said
  /// under them and under the next newer one then.
  final _lines =
      <int, ({bool line, String? state, bool newest, String? newer})>{};

  /// From this pause on a message has its time above it.
  static const _pause = Duration(minutes: 15);

  /// Messages this far apart are not of one run.
  static const _runGap = Duration(minutes: 5);

  static bool _firstOfDay(List<Message> messages, int index) =>
      index == messages.length - 1 ||
      !DateUtils.isSameDay(
        messages[index].timestamp,
        messages[index + 1].timestamp,
      );

  static bool _paused(List<Message> messages, int index) =>
      !_firstOfDay(messages, index) &&
      messages[index].timestamp.difference(messages[index + 1].timestamp) >=
          _pause;

  /// The height of the day or time above the message of [row].
  static double _above(RenderBox row, List<Message> messages, int index) {
    if (!_firstOfDay(messages, index) && !_paused(messages, index)) return 0;
    RenderObject? box = row;
    while (box is RenderProxyBox) {
      box = box.child;
    }
    return box is RenderFlex ? box.firstChild!.size.height : 0;
  }

  /// Whether `messages[older]` and the next newer one are of one run.
  bool _sameRun(int older) {
    final a = widget.messages[older];
    final b = widget.messages[older - 1];
    return a.type != MessageType.groupChange &&
        b.type != MessageType.groupChange &&
        a.direction == b.direction &&
        a.senderMemberId == b.senderMemberId &&
        DateUtils.isSameDay(a.timestamp, b.timestamp) &&
        b.timestamp.difference(a.timestamp).abs() < _runGap &&
        !widget.alone(older) &&
        !widget.alone(older - 1) &&
        widget.state(older) == widget.state(older - 1);
  }

  /// Whether the line stands under `messages[index]`. At and above the reading
  /// place it stays as it was, or the list would jump there, but only while
  /// what it was decided by holds: else a line would be missing or claim the
  /// state of a neighbour.
  bool _lineOf(int index) {
    final message = widget.messages[index];
    final ends = index == 0 || !_sameRun(index);
    final state = widget.state(index);
    final newer = index == 0 ? null : widget.state(index - 1);
    final kept = _anchor != null && !_isNewer(message)
        ? _lines[message.id]
        : null;
    // What arrives below the newest one does not count as a change.
    final holds =
        kept != null &&
        kept.state == state &&
        (kept.newest || kept.newer == newer);
    final line = widget.alone(index) || (holds ? kept.line : ends);
    _lines[message.id] = (
      line: line,
      state: state,
      newest: index == 0,
      newer: newer,
    );
    return line;
  }

  Widget _bubble(int index) => widget.bubble(
    index,
    line: _lineOf(index),
    first: index == widget.messages.length - 1 || !_sameRun(index + 1),
  );

  /// Rows and footer of the two lists as last built.
  int _newer = 0;
  int _extra = 0;

  /// The newest message when the reader left the bottom, and the highest row
  /// id then; null while at the bottom.
  ({DateTime time, int id, int maxId})? _anchor;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onScroll);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onScroll);
    super.dispose();
  }

  /// While a jump is on its way the extents do not tell where the view is.
  bool _jumping = false;
  bool get jumping => _jumping;

  void _onScroll() {
    if (_jumping) return;
    widget.onMoved();
    final atNewest = MessageList.isAtNewest(widget.controller);
    if (!atNewest && _anchor == null && widget.messages.isNotEmpty) {
      final newest = widget.messages.first;
      // What is built now is up to date; the rest is decided anew.
      _lines.clear();
      setState(() {
        _anchor = (
          time: newest.timestamp,
          id: newest.id,
          maxId: widget.messages.fold(0, (m, r) => r.id > m ? r.id : m),
        );
      });
    } else if (atNewest && _anchor != null) {
      final position = widget.controller.position;
      // Both lists become one again; the view stays where it is.
      position.correctBy(-position.minScrollExtent);
      setState(() => _anchor = null);
      _afterFrame();
    }
  }

  void _afterFrame() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) widget.onJumped();
  });

  /// Whether `messages[index]` and the older ones are sure to fill [room];
  /// [heights] has those which are built.
  static bool _fill(
    double room,
    List<Message> messages,
    int index,
    Map<int, double> heights,
  ) {
    var filled = 0.0;
    for (var i = index; i < messages.length && filled < room; i++) {
      filled +=
          heights[i] ??
          (messages[i].type == MessageType.groupChange
              ? _leastLine
              : _leastBubble);
    }
    return filled >= room;
  }

  /// Whatever changes may lie below the reading place: the lists are split
  /// anew at the lowest message in view, which then stays where it is. If no
  /// message came or went and that one ends below the view, what changed may
  /// be its lower end: the split is above it then, and it grows downwards.
  /// Not with less than a view of older ones, which could then be scrolled
  /// past the top.
  @override
  void didUpdateWidget(MessageList oldWidget) {
    super.didUpdateWidget(oldWidget);
    final anchor = _anchor;
    if (anchor == null || !widget.controller.hasClients) return;
    final position = widget.controller.position;
    Message? read;
    var bottom = double.infinity;
    var top = double.infinity;
    final heights = <int, double>{};
    for (final (key, below) in [(_center, false), (_below, true)]) {
      final list = key.currentContext?.findRenderObject();
      if (list is! RenderSliverList) continue;
      var child = list.firstChild;
      while (child != null) {
        final data = child.parentData! as SliverMultiBoxAdaptorParentData;
        final offset = data.layoutOffset;
        final index = below
            ? _newer - 1 - data.index!
            : _newer + data.index! - _extra;
        if (offset != null && (below || data.index! >= _extra)) {
          final height = child.size.height;
          if (index >= 0) heights[index] = height;
          final edge = below ? -(offset + height) : offset;
          // Its message, not only a day or time above it, must be in view.
          if (index >= 0 &&
              index < oldWidget.messages.length &&
              edge + height - _above(child, oldWidget.messages, index) >
                  position.pixels &&
              edge < position.pixels + position.viewportDimension &&
              edge < bottom) {
            read = oldWidget.messages[index];
            bottom = edge;
            top = edge + height;
          }
        }
        child = list.childAfter(child);
      }
    }
    // The next older one is what stays then. The oldest has none.
    Message? older;
    if (read != null &&
        bottom < position.pixels &&
        listEquals(
          [for (final m in widget.messages) m.id],
          [for (final m in oldWidget.messages) m.id],
        )) {
      final id = read.id;
      final next = widget.messages.indexWhere((m) => m.id == id) + 1;
      final room = position.viewportDimension - 8 - widget.topInset;
      if (next < widget.messages.length &&
          _fill(room, widget.messages, next, heights)) {
        older = widget.messages[next];
        bottom = top;
      }
    }
    final at = older ?? read;
    // Nothing below it and the split already there: nothing to do.
    if (at == null ||
        widget.messages.isEmpty ||
        (widget.messages.first.id == at.id && anchor.id == at.id) ||
        !widget.messages.any((m) => m.id == at.id)) {
      return;
    }
    if (at.id != anchor.id) {
      // Lists which keep children would keep their old offsets too.
      _center = GlobalKey();
      _below = GlobalKey();
    }
    _anchor = (time: at.timestamp, id: at.id, maxId: anchor.maxId);
    position.correctBy(-bottom);
  }

  void jumpToNewest() {
    if (!widget.controller.hasClients) return;
    // Until the next layout the extents still tell of two lists, which would
    // read as being further up.
    widget.controller.removeListener(_onScroll);
    setState(() => _anchor = null);
    widget.controller.jumpTo(0);
    widget.controller.addListener(_onScroll);
    _afterFrame();
  }

  /// Brings the message with [rowId] into view, about in the middle.
  void jumpTo(int rowId) {
    final controller = widget.controller;
    if (!controller.hasClients) return;
    final target = widget.messages.where((m) => m.id == rowId).firstOrNull;
    if (target == null) return;
    // As in [jumpToNewest]. The lists are split at the target.
    controller.removeListener(_onScroll);
    final maxId =
        _anchor?.maxId ??
        widget.messages.fold<int>(0, (m, r) => r.id > m ? r.id : m);
    setState(() {
      _center = GlobalKey();
      _below = GlobalKey();
      _lines.clear();
      _anchor = (time: target.timestamp, id: target.id, maxId: maxId);
    });
    _jumping = true;
    controller.jumpTo(0);
    // The sizes are known after the layout only.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !controller.hasClients) {
        _jumping = false;
        return;
      }
      _middle();
      // Only once, also after two jumps in one frame.
      controller
        ..removeListener(_onScroll)
        ..addListener(_onScroll);
      // Judged after the next layout only: until then the end below the
      // target is a guess from the few bubbles built there.
      WidgetsBinding.instance
        ..addPostFrameCallback((_) {
          _jumping = false;
          if (!mounted || !controller.hasClients) return;
          _onScroll();
          _afterFrame();
        })
        ..ensureVisualUpdate();
    });
  }

  /// Moves the message at the split towards the middle, as far as there is
  /// something to show.
  void _middle() {
    final list = _center.currentContext?.findRenderObject();
    if (list is! RenderSliverList) return;
    var child = list.firstChild;
    while (child != null &&
        (child.parentData! as SliverMultiBoxAdaptorParentData).index !=
            _extra) {
      child = list.childAfter(child);
    }
    if (child == null) return;
    final offset =
        (child.parentData! as SliverMultiBoxAdaptorParentData).layoutOffset!;
    final position = widget.controller.position;
    final room = position.viewportDimension - widget.topInset;
    final height = child.size.height;
    // Of one higher than the view its start is shown.
    var to = max(offset + (height - room) / 2, offset + height - room);
    // Where the oldest ends; the extents say 0 if it ends within the view.
    final end = list.geometry!.scrollExtent + 8 + widget.topInset;
    final highest = end < position.viewportDimension
        ? end - position.viewportDimension
        : position.maxScrollExtent;
    to = max(min(to, highest), position.minScrollExtent);
    widget.controller.jumpTo(to);
  }

  bool _isNewer(Message row) {
    final anchor = _anchor;
    if (anchor == null) return false;
    final byTime = row.timestamp.compareTo(anchor.time);
    return byTime > 0 || (byTime == 0 && row.id > anchor.id);
  }

  Widget _item(BuildContext context, int index) {
    final messages = widget.messages;
    final message = messages[index];
    final colors = AppColors.of(context);
    final localizations = MaterialLocalizations.of(context);
    final firstOfDay = _firstOfDay(messages, index);
    final dayLabel = chatDayLabel(
      message.timestamp,
      DateTime.now(),
      monthDay: localizations.formatShortMonthDay,
      date: localizations.formatShortDate,
    );
    Widget line(String text) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 6),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 13, color: colors.soft),
      ),
    );
    return Column(
      key: ValueKey(message.id),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (firstOfDay)
          line('$dayLabel ${clockTime(context, message.timestamp)}')
        else if (_paused(messages, index))
          line(clockTime(context, message.timestamp)),
        if (message.type == MessageType.groupChange)
          line(groupLineText(message.content, widget.groupNames))
        else if (message.direction == MessageDirection.incoming &&
            message.messageId != null)
          _Seeable(
            messageId: message.messageId!,
            bubbles: _bubbles,
            child: _bubble(index),
          )
        else
          _bubble(index),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final messages = widget.messages;
    var newer = 0;
    while (newer < messages.length && _isNewer(messages[newer])) {
      newer++;
    }
    // Late messages sorted further up are not among them.
    final arrived = messages
        .take(newer)
        .where(
          (m) =>
              m.id > _anchor!.maxId &&
              MessageType.isFromPerson(m.type) &&
              m.direction == MessageDirection.incoming,
        )
        .length;
    // Not between what is read and what is new below it.
    // Once gone it stays gone for this split, or what is read would move.
    if (_anchor == null) {
      _footerHidden = false;
    } else if (newer > 0) {
      _footerHidden = true;
    }
    final footer = newer == 0 && !_footerHidden ? widget.footer : null;
    final extra = footer == null ? 0 : 1;
    _newer = newer;
    _extra = extra;

    int? indexOf(Key key, int Function(int) toChild) {
      final id = (key as ValueKey<int>).value;
      final index = messages.indexWhere((m) => m.id == id);
      return index < 0 ? null : toChild(index);
    }

    return Stack(
      children: [
        // A viewport that grows moves the reader without a scroll.
        NotificationListener<ScrollMetricsNotification>(
          onNotification: (_) {
            _onScroll();
            return false;
          },
          child: CustomScrollView(
            controller: widget.controller,
            reverse: true,
            center: _center,
            slivers: [
              // Before the centre: child 0 is the one next to it.
              SliverList(
                key: _below,
                delegate: SliverChildBuilderDelegate(
                  (context, i) => _item(context, newer - 1 - i),
                  childCount: newer,
                  findChildIndexCallback: (key) {
                    final child = indexOf(key, (i) => newer - 1 - i);
                    return child != null && child >= 0 ? child : null;
                  },
                ),
              ),
              SliverList(
                key: _center,
                delegate: SliverChildBuilderDelegate(
                  (context, i) =>
                      i < extra ? footer! : _item(context, newer + i - extra),
                  childCount: messages.length - newer + extra,
                  findChildIndexCallback: (key) {
                    if (key is! ValueKey<int>) return null;
                    final child = indexOf(key, (i) => i - newer + extra);
                    return child != null && child >= extra ? child : null;
                  },
                ),
              ),
              SliverPadding(padding: EdgeInsets.only(top: 8 + widget.topInset)),
            ],
          ),
        ),
        if (_anchor != null)
          Positioned(
            right: 12,
            bottom: 8,
            child: _JumpDown(count: arrived, onTap: jumpToNewest),
          ),
      ],
    );
  }
}

/// A bubble [MessageListState.seenIds] looks at.
class _Seeable extends StatefulWidget {
  final String messageId;
  final Set<_SeeableState> bubbles;
  final Widget child;

  const _Seeable({
    required this.messageId,
    required this.bubbles,
    required this.child,
  });

  @override
  State<_Seeable> createState() => _SeeableState();
}

class _SeeableState extends State<_Seeable> {
  @override
  void initState() {
    super.initState();
    widget.bubbles.add(this);
  }

  @override
  void dispose() {
    widget.bubbles.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _JumpDown extends StatelessWidget {
  final int count;
  final VoidCallback onTap;

  const _JumpDown({required this.count, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Badge(
      isLabelVisible: count > 0,
      backgroundColor: colors.accent,
      textColor: colors.onAccent,
      label: Text(
        count > 99 ? '99+' : '$count',
        semanticsLabel: count == 1 ? '1 new message' : '$count new messages',
      ),
      child: IconButton(
        tooltip: 'Jump to the newest message',
        style: IconButton.styleFrom(
          backgroundColor: colors.theirs,
          foregroundColor: colors.ink,
          minimumSize: const Size(48, 48),
          side: BorderSide(color: colors.line),
        ),
        icon: const Icon(Icons.keyboard_arrow_down),
        onPressed: onTap,
      ),
    );
  }
}
