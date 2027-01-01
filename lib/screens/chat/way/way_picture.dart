import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart';
import 'package:redpanda/domain/network_view.dart';
import 'package:redpanda/domain/way_view.dart';
import 'package:redpanda/screens/chat/way/way_bubble.dart';
import 'package:redpanda/screens/chat/way/way_lines.dart';
import 'package:redpanda/shared/app_theme.dart';

/// One step of the message; [time] is null where it is not known.
typedef WayTick = ({
  String label,
  IconData icon,
  bool read,
  bool reached,
  String? time,
});

/// The way of an own message as a picture: the message below, a column for each
/// way, the contact on top. A tap on a part says what it is.
class WayPicture extends StatefulWidget {
  final WayView view;
  final String contact;

  /// Whether the words were compared; null where there are none to compare.
  final bool? wordsCompared;
  final VoidCallback onCompare;
  final String text;
  final String written;
  final String? readAt;
  final String? deliveredAt;

  /// What is said of a photo whose message arrived, but not all of which.
  final String? photoState;

  /// The contact confirmed the message of such a photo.
  final bool messageOnly;
  final List<WayTick> ticks;

  /// What is known of a node, by its id.
  final NetworkNode? Function(String id) node;
  final String Function(DateTime) time;

  const WayPicture({
    super.key,
    required this.view,
    required this.contact,
    required this.wordsCompared,
    required this.onCompare,
    required this.text,
    required this.written,
    required this.readAt,
    required this.deliveredAt,
    this.photoState,
    this.messageOnly = false,
    required this.ticks,
    required this.node,
    required this.time,
  });

  @override
  State<WayPicture> createState() => _WayPictureState();
}

/// A part which can be tapped: its kind, way and place in the way.
typedef _Part = (String, int, int);

const _margin = 14.0;

class _WayPictureState extends State<WayPicture>
    with SingleTickerProviderStateMixin {
  late final _motion = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 3),
  );
  bool _started = false;
  _Part? _open;

  final _area = GlobalKey();
  final _contact = GlobalKey();
  final _push = GlobalKey();
  final _message = GlobalKey();
  final _cards = List.generate(3, (_) => GlobalKey());
  final _nodes = <(int, int), GlobalKey>{};

  GlobalKey _node(int way, int position) =>
      _nodes.putIfAbsent((way, position), GlobalKey.new);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _motion.value = 1;
    } else if (!_started) {
      _motion.forward();
    }
    _started = true;
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  AppColors get _colors => AppColors.of(context);
  List<WayColumn> get _columns => widget.view.columns;

  double _textWidth(String text, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  TextStyle get _small => Theme.of(context).textTheme.bodySmall!;
  TextStyle get _strong => _small.copyWith(fontWeight: FontWeight.bold);

  String _cardTitle(int i) =>
      _columns.length == 1 ? 'Mailbox' : 'Mailbox ${i + 1}';

  @override
  Widget build(BuildContext context) => Semantics(
    // The order when read aloud is within the picture.
    container: true,
    explicitChildNodes: true,
    child: _layout(),
  );

  Widget _layout() => LayoutBuilder(
    builder: (context, constraints) {
      final inner = constraints.maxWidth - 2 * _margin;
      // The longest pieces which must not break.
      final needed =
          [
            _textWidth('Mailbox 2', _strong),
            _textWidth('Spare copy', _small),
            _textWidth('No receipt', _small),
            _textWidth('Picked up', _small),
            _textWidth('12:59 PM', _small),
          ].reduce((a, b) => a > b ? a : b) +
          20;
      final stacked = _columns.length > 1 && inner / _columns.length < needed;
      final pushAside = _textWidth('Planned', _strong) + 18 <= inner / 4;
      return CustomPaint(
        key: _area,
        painter: WayLinesPainter(
          lines: _lines(stacked, pushAside),
          area: _area,
          motion: _motion,
          accent: _colors.accent,
          soft: _colors.soft,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: _margin),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _top(pushAside),
              ..._calloutFor((p) => p.$1 == 'contact' || p.$1 == 'push'),
              if (stacked) ..._stacked() else ..._sideBySide(inner),
              const SizedBox(height: 44),
              Center(child: _own(inner)),
              ..._calloutFor((p) => p.$1 == 'own'),
              const SizedBox(height: 8),
              _hint(),
              const SizedBox(height: 16),
              _ticks(),
              const SizedBox(height: 16),
              ..._words(),
            ],
          ),
        ),
      );
    },
  );

  List<WayLine> _lines(bool stacked, bool pushAside) {
    final lines = <WayLine>[];
    WayLine? receipt;
    for (var i = 0; i < _columns.length; i++) {
      final column = _columns[i];
      final kind = column.missing
          ? LineKind.missing
          : column.palePath
          ? LineKind.pale
          : column.strongStations
          ? LineKind.strong
          : LineKind.plain;
      final card = _cards[i];
      // Stacked blocks have no lines to what is above or below them, and
      // without a known entry none says where the copy was handed over.
      var below = stacked || column.entryId == null ? null : _message;
      for (var p = 0; p < column.chain.length; p++) {
        final node = _node(i, p);
        if (below != null) {
          lines.add(
            WayLine(below, node, kind, start: 0.06 * p, end: 0.2 + 0.08 * p),
          );
        }
        below = node;
      }
      // In a block the card is above the nodes, as in a column.
      if (below != null) {
        lines.add(WayLine(below, card, kind, start: 0.3, end: 0.5));
      }
      // Nothing is drawn to the contact from where nothing was stored.
      if (!stacked && !column.missing) {
        lines.add(
          WayLine(
            card,
            _contact,
            column.strongCard ? LineKind.strong : LineKind.idle,
            shape: LineShape.fan,
            start: 0.45,
            end: 0.65,
          ),
        );
      }
      if (column.missing) {
        lines.add(
          WayLine(card, null, LineKind.missing, shape: LineShape.border),
        );
      }
      if (column.receipt) {
        receipt ??= WayLine(
          card,
          _message,
          LineKind.receipt,
          shape: LineShape.fromCard,
          start: 0.65,
          end: 0.9,
        );
      }
    }
    if (receipt != null) lines.add(receipt);
    if (widget.deliveredAt != null || widget.readAt != null) {
      lines.add(
        WayLine(
          _contact,
          _message,
          LineKind.receipt,
          shape: LineShape.fromContact,
          start: 0.7,
          end: 1,
        ),
      );
    }
    lines.add(WayLine(_push, null, LineKind.push, shape: LineShape.border));
    if (pushAside) {
      lines.add(
        WayLine(_push, _contact, LineKind.push, shape: LineShape.across),
      );
    }
    return lines;
  }

  /// A tappable part. [order] is the place when read aloud: along the way from
  /// this phone to the contact.
  Widget _part(
    _Part part, {
    required String label,
    required double order,
    required Widget child,
    Key? key,
  }) => Semantics(
    key: key,
    container: true,
    button: true,
    label: label,
    sortKey: OrdinalSortKey(order),
    onTap: () => _toggle(part),
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onTap: () => _toggle(part),
      child: ExcludeSemantics(child: child),
    ),
  );

  void _toggle(_Part part) =>
      setState(() => _open = _open == part ? null : part);

  /// Of one height, whether it says that they were compared or leads there.
  Widget _wordsLine(bool compared) {
    final color = compared ? _colors.ok : _colors.accent;
    final line = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Center(
        widthFactor: 1,
        heightFactor: 1,
        child: Text.rich(
          TextSpan(
            children: [
              if (compared)
                WidgetSpan(
                  child: ExcludeSemantics(
                    child: Icon(Icons.lock_outline, size: 14, color: color),
                  ),
                ),
              TextSpan(text: compared ? ' Words compared' : 'Not compared yet'),
            ],
          ),
          textAlign: TextAlign.center,
          style: _strong.copyWith(color: color),
        ),
      ),
    );
    return Semantics(
      container: true,
      button: compared ? null : true,
      sortKey: const OrdinalSortKey(10001),
      child: compared
          ? line
          : GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onCompare,
              child: line,
            ),
    );
  }

  Widget _top(bool pushAside) {
    // An empty time: reached, at a time which is not known.
    final reached = widget.readAt != null
        ? 'Read ${widget.readAt}'.trim()
        : widget.deliveredAt != null
        ? 'Delivered ${widget.deliveredAt}'.trim()
        : widget.photoState ?? 'No receipt yet';
    final contact = Container(
      key: _contact,
      decoration: BoxDecoration(
        color: _colors.field,
        borderRadius: BorderRadius.circular(18),
      ),
      padding: EdgeInsets.fromLTRB(
        12,
        8,
        12,
        widget.wordsCompared == null ? 8 : 0,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _part(
            ('contact', 0, 0),
            label: '${widget.contact}, $reached',
            order: 10000,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    widget.contact,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    reached,
                    textAlign: TextAlign.center,
                    style: _small.copyWith(color: _colors.soft),
                  ),
                ],
              ),
            ),
          ),
          if (widget.wordsCompared != null) _wordsLine(widget.wordsCompared!),
        ],
      ),
    );
    final push = _part(
      ('push', 0, 0),
      key: _push,
      label: 'Push, planned',
      order: 10002,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48, minWidth: 64),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Push', style: _strong.copyWith(color: _colors.soft)),
              Text('Planned', style: _small.copyWith(color: _colors.soft)),
            ],
          ),
        ),
      ),
    );
    if (!pushAside) {
      return Column(
        children: [
          Align(alignment: Alignment.centerRight, child: push),
          const SizedBox(height: 8),
          Center(child: contact),
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Spacer(),
        Expanded(flex: 2, child: Center(child: contact)),
        Expanded(
          child: Align(alignment: Alignment.topRight, child: push),
        ),
      ],
    );
  }

  /// A few words right of the line of the way [way], or nothing where there
  /// is no room for them beside it.
  Widget _span(double inner, int way, String? text) {
    const gap = SizedBox(height: 46);
    if (text == null || way < 0) return gap;
    final column = inner / _columns.length;
    final left = (way + 0.5) * column + 12;
    // Up to the line of the next way, or to the edge.
    final room = way < _columns.length - 1
        ? column - 18
        : column / 2 - 12 + _margin;
    if (_textWidth(text, _strong) > room) return gap;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 46),
      child: Padding(
        padding: EdgeInsets.only(left: left, top: 24, bottom: 4),
        // The headline says both times.
        child: ExcludeSemantics(
          child: OverflowBar(
            children: [
              Text(
                text,
                softWrap: false,
                style: _strong.copyWith(color: _colors.accent),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _sideBySide(double inner) {
    final picked = _columns.indexWhere((c) => c.strongCard);
    final waited = widget.view.waited;
    final toMailbox = widget.view.toMailbox;
    final cards = IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < _columns.length; i++)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: _card(i),
              ),
            ),
        ],
      ),
    );
    return [
      _span(
        inner,
        picked,
        waited == null ? null : 'waited ${shortDuration(waited)}',
      ),
      // One card does not take the whole width.
      _columns.length == 1
          ? Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: MediaQuery.textScalerOf(context).scale(200),
                ),
                child: cards,
              ),
            )
          : cards,
      ..._calloutFor((p) => p.$1 == 'card'),
      _span(
        inner,
        picked,
        toMailbox == null ? null : '${shortDuration(toMailbox)} to here',
      ),
      Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (var i = 0; i < _columns.length; i++) Expanded(child: _chain(i)),
        ],
      ),
      ..._calloutFor((p) => p.$1 == 'node'),
    ];
  }

  /// One block for each way where columns would not fit.
  List<Widget> _stacked() => [
    for (var i = 0; i < _columns.length; i++) ...[
      const SizedBox(height: 28),
      _card(i),
      ..._calloutFor((p) => p.$1 == 'card' && p.$2 == i),
      if (_columns[i].chain.isNotEmpty) const SizedBox(height: 18),
      _chain(i),
      ..._calloutFor((p) => p.$1 == 'node' && p.$2 == i),
    ],
  ];

  Widget _card(int i) {
    final column = _columns[i];
    final strong = column.strongCard;
    final ink = strong ? _colors.onAccent : _colors.ink;
    final soft = strong ? _colors.onAccent : _colors.soft;
    // A time goes to the next line as a whole.
    String time(DateTime at) => widget.time(at).replaceAll(' ', '\u00a0');
    final lines = [
      if (column.storedAt != null) 'Stored ${time(column.storedAt!)}',
      if (column.pickedUpAt != null)
        'Picked up ${time(column.pickedUpAt!)}'
      else if (column.state != WayState.stored || column.storedAt == null)
        column.stateText,
    ];
    return _part(
      ('card', i, 0),
      key: _cards[i],
      label: [_cardTitle(i), ...lines].join(', '),
      order: (i + 1) * 100 + 99,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
        decoration: BoxDecoration(
          color: strong
              ? _colors.accent
              : column.missing
              ? null
              : _colors.field,
          borderRadius: BorderRadius.circular(14),
          // Always there, so all cards are of one size.
          border: Border.all(
            color: column.missing
                ? Colors.transparent
                : _colors.accent.withValues(alpha: column.quiet ? 0.35 : 1),
          ),
        ),
        child: Column(
          children: [
            Icon(
              Icons.mail_outline,
              color: strong
                  ? ink
                  : column.missing
                  ? _colors.soft
                  : _colors.accent,
            ),
            Text(
              _cardTitle(i),
              textAlign: TextAlign.center,
              style: _strong.copyWith(color: ink),
            ),
            for (final line in lines)
              Text(
                line,
                textAlign: TextAlign.center,
                style: _small.copyWith(color: soft),
              ),
          ],
        ),
      ),
    );
  }

  /// The nodes of one way, the entry at the bottom.
  Widget _chain(int i) {
    final column = _columns[i];
    final strong = column.strongStations;
    final pale = column.palePath || column.missing;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var p = column.chain.length - 1; p >= 0; p--) ...[
          _part(
            ('node', i, p),
            label:
                '${_cardTitle(i)} way, '
                '${column.chain[p] == column.entryId ? 'entry' : 'station'}'
                ' ${nodeName(column.chain[p])}',
            order: (i + 1) * 100.0 + p,
            child: ConstrainedBox(
              key: _node(i, p),
              constraints: const BoxConstraints(minWidth: 56, minHeight: 48),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: strong
                          ? _colors.accent.withValues(alpha: 0.16)
                          : _colors.field,
                    ),
                    child: Icon(
                      Icons.dns_outlined,
                      size: 18,
                      color: pale
                          ? _colors.soft.withValues(alpha: 0.6)
                          : _colors.accent,
                    ),
                  ),
                  Text(
                    nodeName(column.chain[p]),
                    style: pale
                        ? _small.copyWith(color: _colors.soft)
                        : _strong.copyWith(color: _colors.ink),
                  ),
                ],
              ),
            ),
          ),
          if (p > 0) const SizedBox(height: 18),
        ],
      ],
    );
  }

  Widget _own(double inner) => _part(
    ('own', 0, 0),
    key: _message,
    label: 'Your message, written ${widget.written}',
    order: 2,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: inner * 0.75, minHeight: 48),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        decoration: BoxDecoration(
          color: _colors.mine,
          borderRadius: BorderRadius.circular(22),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              widget.text,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: _colors.onMine),
            ),
            Text(
              widget.written,
              textAlign: TextAlign.center,
              style: _small.copyWith(color: _colors.onMine),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _ticks() => Semantics(
    sortKey: const OrdinalSortKey(10003),
    explicitChildNodes: true,
    child: Wrap(
      alignment: WrapAlignment.spaceEvenly,
      spacing: 12,
      runSpacing: 8,
      children: [
        for (final tick in widget.ticks)
          MergeSemantics(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ExcludeSemantics(
                  child: Icon(
                    tick.icon,
                    size: 20,
                    color: !tick.reached
                        ? _colors.soft.withValues(alpha: 0.4)
                        : tick.read
                        ? _colors.read
                        : _colors.ink,
                  ),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tick.label,
                        style: tick.reached
                            ? _strong
                            : _small.copyWith(color: _colors.soft),
                      ),
                      if (!tick.reached || tick.time != null)
                        Text(
                          tick.time ??
                              (tick.read ? 'No read receipt' : 'Not yet'),
                          style: _small.copyWith(color: _colors.soft),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    ),
  );

  List<Widget> _words() => [
    Semantics(
      header: true,
      sortKey: const OrdinalSortKey(1),
      child: Text(
        // A break between the sentences, none between number and unit.
        widget.view.headline
            .replaceFirst('. Then', '.\nThen')
            .replaceAllMapped(RegExp(r'(\d) '), (m) => '${m[1]}\u00a0'),
        textAlign: TextAlign.center,
        style: Theme.of(
          context,
        ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold),
      ),
    ),
    for (final (i, line) in widget.view.subtitles.indexed)
      Semantics(
        sortKey: OrdinalSortKey(1.1 + i / 10),
        child: Text(
          line,
          textAlign: TextAlign.center,
          style: TextStyle(color: _colors.soft),
        ),
      ),
  ];

  // Read aloud each part says that it is a button.
  Widget _hint() => ExcludeSemantics(
    child: Text(
      'Tap any part of the picture.',
      textAlign: TextAlign.center,
      style: _small.copyWith(color: _colors.soft),
    ),
  );

  /// The open callout, if it belongs here.
  List<Widget> _calloutFor(bool Function(_Part) here) {
    final part = _open;
    if (part == null || !here(part)) return const [];
    final (kind, way, position) = part;
    // The way shown may have changed under an open callout.
    if ((kind == 'node' || kind == 'card') && way >= _columns.length ||
        kind == 'node' && position >= _columns[way].chain.length) {
      return const [];
    }
    final callout = switch (kind) {
      'contact' => contactCallout(
        widget.contact,
        read: widget.readAt,
        delivered: widget.deliveredAt,
        messageOnly: widget.messageOnly,
      ),
      'push' => pushCallout,
      'card' => mailboxCallout(
        _columns[way],
        title: _cardTitle(way),
        contact: widget.contact,
        node: _columns[way].hostId == null
            ? null
            : widget.node(_columns[way].hostId!),
        time: widget.time,
      ),
      'node' => stationCallout(
        _columns[way],
        position,
        contact: widget.contact,
        node: widget.node(_columns[way].chain[position]),
      ),
      _ => ownCallout,
    };
    return [
      const SizedBox(height: 8),
      WayBubble(
        callout,
        // Read right after the part it is about.
        order: switch (kind) {
          'node' => (way + 1) * 100.0 + position + 0.5,
          'card' => (way + 1) * 100.0 + 99.5,
          'own' => 2.5,
          'push' => 10002.5,
          _ => 10001.5,
        },
        onClose: () => _toggle(part),
      ),
      const SizedBox(height: 8),
    ];
  }
}
