import 'package:redpanda/domain/message_lifecycle.dart';
import 'package:redpanda/domain/message_way.dart';
import 'package:redpanda/domain/network_view.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

/// What the picture of a message's way says. No I/O. Node ids are in here, so
/// nothing has a `toString`.

enum WayState {
  waiting,
  noReceipt,
  notAsked,
  stored,
  spare,
  pickedUp,
  notStored,
}

/// One way, as one column of the picture.
class WayColumn {
  final WayState state;

  /// The nodes from this phone to the mailbox: the entry first, each once,
  /// without the host.
  final List<String> chain;
  final String? entryId;
  final String? hostId;

  /// See `MessageWay.endsAtHost`.
  final bool? endsAtHost;
  final bool viaReplyPath;
  final bool asksReceipt;

  /// The mailbox said "stored", with or without a time.
  final bool receipt;

  /// Why the node did not store it.
  final String? refusal;

  /// When the node says it stored it. Null where that cannot be: before the
  /// handing over, after the receipt or the pick-up, or perhaps of another copy
  /// than the one picked up.
  final DateTime? storedAt;

  /// Null too where the time had to be bounded: nobody reported that one.
  final DateTime? pickedUpAt;

  /// Several attempts went to this mailbox: its stations are not known to be
  /// the ones of the copy picked up.
  final bool severalAttempts;

  /// Another mailbox is the one it was picked up from.
  final bool pale;

  const WayColumn({
    required this.state,
    required this.chain,
    required this.entryId,
    required this.hostId,
    required this.endsAtHost,
    required this.viaReplyPath,
    required this.asksReceipt,
    required this.receipt,
    required this.refusal,
    required this.storedAt,
    required this.pickedUpAt,
    required this.severalAttempts,
    required this.pale,
  });

  bool get strongCard => state == WayState.pickedUp;
  bool get strongStations => strongCard && !severalAttempts;

  /// Nothing is known of a copy which asked for no receipt, unless it is the
  /// one picked up.
  bool get quiet => pale || state == WayState.notAsked;
  bool get palePath => quiet || (strongCard && severalAttempts);
  bool get missing =>
      state == WayState.noReceipt || state == WayState.notStored;

  /// What a node which gets the mailbox number sees of it.
  String get _numbers =>
      'mailbox numbers${asksReceipt ? ', also the one for the receipt' : ''}';

  String get _unsure => severalAttempts && state == WayState.pickedUp
      ? ' Sent more than once; which copy was picked up is not known.'
      : '';

  String get stateText => switch (state) {
    WayState.waiting => 'Waiting',
    WayState.noReceipt => 'No receipt',
    WayState.notAsked => 'Sent',
    WayState.stored => 'Stored',
    WayState.spare => 'Spare copy',
    WayState.pickedUp => 'Picked up',
    WayState.notStored => 'Not stored',
  };
}

/// What the picture needs of the message itself.
typedef WayMessage = ({
  String conversationId,
  String? messageId,
  bool ownText,
  bool ownPhoto,
  String text,
  DateTime written,
  int status,
  DateTime? routedAt,
  DateTime? deliveredAt,
  DateTime? readAt,
  bool readByContact,
});

class WayView {
  final List<WayColumn> columns;
  final String headline;
  final List<String> subtitles;

  /// From handing over to the mailbox it was picked up from, and from there
  /// to the pick-up. Null where not known.
  final Duration? toMailbox;
  final Duration? waited;

  const WayView({
    required this.columns,
    required this.headline,
    required this.subtitles,
    required this.toMailbox,
    required this.waited,
  });

  WayView withHeadline(String headline) => WayView(
    columns: columns,
    headline: headline,
    subtitles: subtitles,
    toMailbox: toMailbox,
    waited: waited,
  );
}

DateTime _at(int ms) => DateTime.fromMillisecondsSinceEpoch(ms);

/// [status] is the one of the message, [read] whether the contact read it.
/// [delivered] comes back from the contact, so its line is part of the
/// subtitle.
///
/// Of a [photo] only the mailboxes of its message are shown, with no servers,
/// and no times of it in the headline; [pieces] is how many the photo has.
WayView buildWayView(
  MessageAttempt attempt, {
  required int status,
  required bool read,
  required DateTime now,
  bool photo = false,
  int? pieces,
}) {
  final handed = attempt.handedOverAtMs;
  final somewherePicked = attempt.ways.any((w) => w.pickedUpAtMs != null);
  final columns = <WayColumn>[
    for (final w in attempt.ways.take(3))
      _column(w, now.millisecondsSinceEpoch, somewherePicked, photo),
  ];

  Duration? toMailbox;
  Duration? waited;
  for (final c in columns) {
    final stored = c.storedAt;
    if (photo || c.state != WayState.pickedUp || stored == null) continue;
    toMailbox = stored.difference(_at(handed));
    waited = c.pickedUpAt?.difference(stored);
    break;
  }

  final delivered = read || status == MessageStatus.delivered;
  final String headline;
  if (toMailbox != null && waited != null) {
    // Two clocks are in play.
    headline =
        'About ${longDuration(toMailbox)}. Then ${longDuration(waited)}.';
  } else if (read) {
    headline = 'Read.';
  } else {
    headline = switch (status) {
      MessageStatus.delivered => 'Delivered.',
      MessageStatus.routed =>
        photo ? 'Its message is in the mailbox.' : 'In the mailbox.',
      MessageStatus.sent => 'On its way.',
      MessageStatus.failed => 'Not delivered.',
      _ => 'Not delivered yet.',
    };
  }

  final silent = columns.where((c) => c.state == WayState.noReceipt).length;
  return WayView(
    columns: columns,
    headline: headline,
    subtitles: [
      if (photo)
        'Shown are the mailboxes of the message which announces '
            'the photo. The servers are not shown.',
      if (pieces != null)
        'The photo itself travels separately, in $pieces '
            '${pieces == 1 ? 'piece' : 'pieces'}.',
      if (silent > 0)
        columns.length == 1
            ? 'No receipt from the mailbox.'
            : silent == columns.length
            ? 'No receipt from any mailbox.'
            : silent == 1
            ? 'No receipt from one mailbox.'
            : 'No receipt from two mailboxes.',
      if (delivered || columns.any((c) => c.receipt))
        'The dotted lines are the receipts coming back.',
    ],
    toMailbox: toMailbox,
    waited: waited,
  );
}

WayColumn _column(AttemptWay w, int nowMs, bool picked, bool noServers) {
  final way = w.way;
  final handed = w.handedOverAtMs;
  final pickedAt = w.pickedUpAtMs;
  final bounded = w.pickedUpBounded ?? false;
  final claimed = w.stored ? w.serverTimeMs : null;
  final possible =
      claimed != null &&
      claimed >= handed &&
      claimed <= (w.answeredAtMs ?? nowMs) &&
      (pickedAt == null ||
          !w.severalAttempts && (bounded || claimed <= pickedAt));
  final WayState state;
  if (w.pickedUpAtMs != null) {
    state = WayState.pickedUp;
  } else if (w.stored) {
    state = picked ? WayState.spare : WayState.stored;
  } else if (w.status != null) {
    state = WayState.notStored;
  } else if (!way.asksReceipt) {
    state = WayState.notAsked;
  } else if (w.noReceipt(nowMs)) {
    state = WayState.noReceipt;
  } else {
    state = WayState.waiting;
  }
  final entry = noServers ? null : way.entryId;
  return WayColumn(
    state: state,
    chain: [
      if (entry != null &&
          (way.stationIds.isEmpty || way.stationIds.first != entry))
        entry,
      if (!noServers) ...way.stationIds,
    ],
    entryId: entry,
    hostId: noServers ? null : way.hostId,
    endsAtHost: way.endsAtHost,
    viaReplyPath: way.viaReplyPath,
    asksReceipt: way.asksReceipt,
    receipt: w.stored,
    // With a pick-up it is of another attempt.
    refusal: switch (pickedAt == null ? w.status : null) {
      RoutingAck.statusMailboxFull => 'Mailbox full',
      RoutingAck.statusHandleExpired => 'Mailbox expired',
      RoutingAck.statusRejected => 'Refused',
      _ => null,
    },
    storedAt: possible ? _at(claimed) : null,
    pickedUpAt: pickedAt == null || bounded ? null : _at(pickedAt),
    severalAttempts: w.severalAttempts,
    pale: picked && w.pickedUpAtMs == null,
  );
}

/// [d] in its unit, rounded.
(int, int) _span(Duration d) {
  final seconds = d.inSeconds;
  if (seconds < 60) return (seconds, 0);
  final minutes = (seconds / 60).round();
  if (minutes < 60) return (minutes, 1);
  final hours = (seconds / 3600).round();
  if (hours < 24) return (hours, 2);
  return ((seconds / 86400).round(), 3);
}

String longDuration(Duration d) {
  final (n, unit) = _span(d);
  if (unit == 0 && n < 1) return 'under a second';
  final word = const ['second', 'minute', 'hour', 'day'][unit];
  return '$n $word${n == 1 ? '' : 's'}';
}

String shortDuration(Duration d) {
  final (n, unit) = _span(d);
  if (unit == 0 && n < 1) return 'under 1 s';
  return '$n ${const ['s', 'min', 'h', 'd'][unit]}';
}

/// The name of a node, as on the network page.
String nodeName(String hexId) =>
    NodeId.fromHex(hexId).toBase58().substring(0, 4);

/// The few lines a tap on a part of the picture shows.
class Callout {
  final String title;
  final List<(String, String)> rows;
  final String? text;

  const Callout(this.title, {this.rows = const [], this.text});
}

List<(String, String)> _serverRows(NetworkNode? node) => [
  ('Seen from this phone', node?.reliability ?? 'Unknown'),
  if (node != null &&
      node.connected &&
      node.stats.averageLatencyMs < unknownLatencyMs)
    ('Answers in', '${node.stats.averageLatencyMs} ms'),
];

/// The node at [position] of the chain of [column], counted from this phone.
Callout stationCallout(
  WayColumn column,
  int position, {
  required String contact,
  required NetworkNode? node,
}) {
  final id = column.chain[position];
  final entry = id == column.entryId;
  final last = position == column.chain.length - 1;
  // The node of the mailbox gets its number; else the last of a path which
  // does not end there.
  final gets = id == column.hostId || last && column.endsAtHost == false;
  final may = !gets && last && column.endsAtHost == null;
  final String sees;
  if (gets) {
    sees = entry
        ? 'Sees your internet address and ${column._numbers}. No names, no '
              'text.'
        : 'Sees ${column._numbers}. No names, no text.';
  } else if (may) {
    sees = entry
        ? 'Sees your internet address. May see ${column._numbers}. No names, '
              'no text.'
        : 'May see ${column._numbers}. No names, no text.';
  } else {
    sees = entry
        ? 'Sees your internet address and the next station. Not the text, not '
              'for whom.'
        : 'Sees only the server before it and the one after it. Not the text.';
  }
  return Callout(
    '${entry ? 'Entry' : 'Station'}, node ${nodeName(id)}',
    rows: _serverRows(node),
    text:
        '$sees'
        '${column.viaReplyPath ? " $contact's phone chose the stations of this way." : ''}'
        '${column._unsure}',
  );
}

Callout mailboxCallout(
  WayColumn column, {
  required String title,
  required String contact,
  required NetworkNode? node,
  required String Function(DateTime) time,
}) {
  final host = column.hostId;
  final stored = column.storedAt;
  final picked = column.pickedUpAt;
  return Callout(
    host == null ? title : '$title, node ${nodeName(host)}',
    rows: [
      if (stored != null) ('Stored', time(stored)),
      if (picked != null) ('Picked up by $contact', time(picked)),
      if (picked == null) ('State', column.stateText),
      if (column.refusal != null) ('Reason', column.refusal!),
      if (host != null) ..._serverRows(node),
      ('Can it read this?', 'No'),
    ],
    text:
        '${column.receipt ? 'This server says it stored it. ' : ''}'
        '${column.state == WayState.notAsked ? 'This copy asked for no receipt, so nothing is known about it. ' : ''}'
        'A mailbox sees ${column._numbers}. No names, no text.'
        '${column._unsure}',
  );
}

Callout contactCallout(
  String contact, {
  required String? read,
  required String? delivered,
  bool messageOnly = false,
}) => Callout(
  contact,
  rows: [
    if (read != null) ('Read', read.isEmpty ? 'Yes' : read),
    if (delivered != null) ('Delivered', delivered.isEmpty ? 'Yes' : delivered),
  ],
  text: messageOnly
      ? "$contact's phone confirmed the message, not the whole photo."
      : delivered == null && read == null
      ? 'No receipt from $contact yet.'
      : "The receipt comes back from $contact's phone. $contact's phone chose "
            'this way. Yours does not know it.',
);

const pushCallout = Callout(
  'Push',
  text:
      'Planned. A push will only say that something is waiting, never what or '
      'from whom.',
);

const ownCallout = Callout(
  'Your phone',
  text: 'It wrote the message and handed over each copy.',
);
