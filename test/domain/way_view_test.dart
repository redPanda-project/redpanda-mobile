import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/domain/message_lifecycle.dart';
import 'package:redpanda/domain/message_way.dart';
import 'package:redpanda/domain/network_view.dart';
import 'package:redpanda/domain/way_view.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

const _sent = 1000000;

String _node(int n) => n.toRadixString(16).padLeft(2, '0') * 20;

AttemptWay _way({
  int index = 0,
  String? entry,
  List<String>? stations,
  String? host,
  int? status,
  int? serverMs,
  int? answeredMs,
  int? pickedMs,
  bool bounded = false,
  bool several = false,
  bool asks = true,
  bool reply = false,
  bool? closed = false,
}) => AttemptWay(
  handedOverAtMs: _sent,
  way: MessageWay(
    index: index,
    entryId: entry ?? _node(1),
    stationIds: stations ?? [_node(2), _node(3)],
    mailboxId: '0$index' * 20,
    hostId: host,
    endsAtHost: closed,
    asksReceipt: asks,
    viaReplyPath: reply,
  ),
  status: status,
  serverTimeMs: serverMs,
  answeredAtMs: answeredMs,
  pickedUpAtMs: pickedMs,
  pickedUpBounded: pickedMs == null ? null : bounded,
  severalAttempts: several,
);

AttemptWay _stored({int index = 0, int? pickedMs, bool several = false}) =>
    _way(
      index: index,
      status: RoutingAck.statusStored,
      serverMs: _sent + 2000,
      answeredMs: _sent + 2500,
      pickedMs: pickedMs,
      several: several,
    );

WayView _view(
  List<AttemptWay> ways, {
  int status = MessageStatus.delivered,
  bool read = false,
  int after = 600000,
}) => buildWayView(
  MessageAttempt(handedOverAtMs: _sent, ways: ways),
  status: status,
  read: read,
  now: DateTime.fromMillisecondsSinceEpoch(_sent + after),
);

void main() {
  test('the headline says the times only where both are known', () {
    final picked = _stored(pickedMs: _sent + 242000);
    expect(_view([picked]).headline, 'About 2 seconds. Then 4 minutes.');
    for (final (ways, status, read, headline) in [
      ([_stored()], MessageStatus.delivered, false, 'Delivered.'),
      ([_stored()], MessageStatus.delivered, true, 'Read.'),
      ([_stored()], MessageStatus.routed, false, 'In the mailbox.'),
      ([_way()], MessageStatus.sent, false, 'On its way.'),
      ([_way()], MessageStatus.pending, false, 'Not delivered yet.'),
      ([_way()], MessageStatus.failed, false, 'Not delivered.'),
      // Picked up before it was stored: one of the clocks is wrong.
      (
        [_stored(pickedMs: _sent + 1000)],
        MessageStatus.delivered,
        false,
        'Delivered.',
      ),
    ]) {
      expect(_view(ways, status: status, read: read).headline, headline);
    }
    // A time which had to be bounded is not in the headline.
    for (final way in [
      _way(
        status: RoutingAck.statusStored,
        serverMs: _sent - 5000,
        answeredMs: _sent + 2500,
        pickedMs: _sent + 242000,
      ),
      _way(
        status: RoutingAck.statusStored,
        serverMs: _sent + 2000,
        answeredMs: _sent + 2500,
        pickedMs: _sent + 242000,
        bounded: true,
      ),
    ]) {
      expect(_view([way]).headline, 'Delivered.');
    }
  });

  test('each way has the state which is known of it', () {
    WayState state(AttemptWay way, {int after = 600000}) =>
        _view([way], after: after).columns.single.state;
    final overdue = AttemptWay.overdueAfter.inMilliseconds;
    expect(state(_way(), after: overdue), WayState.waiting);
    expect(state(_way(), after: overdue + 1), WayState.noReceipt);
    expect(state(_way()), WayState.noReceipt);
    expect(state(_way(answeredMs: _sent + 90000)), WayState.noReceipt);
    expect(state(_way(asks: false)), WayState.notAsked);
    expect(state(_stored()), WayState.stored);
    expect(state(_stored(pickedMs: _sent + 9000)), WayState.pickedUp);
    final full = _view([
      _way(status: RoutingAck.statusMailboxFull, answeredMs: _sent + 1),
    ]).columns.single;
    expect((full.state, full.refusal), (WayState.notStored, 'Mailbox full'));

    final three = _view([
      _stored(),
      _stored(index: 1, pickedMs: _sent + 242000),
      _way(index: 2),
    ]);
    expect(three.columns.map((c) => c.state), [
      WayState.spare,
      WayState.pickedUp,
      WayState.noReceipt,
    ]);
    expect(three.columns.map((c) => c.palePath), [true, false, true]);
    expect(three.subtitles, [
      'No receipt from one mailbox.',
      'The dotted lines are the receipts coming back.',
    ]);
  });

  test('stations are not strong where another attempt went there too', () {
    final column = _view([
      _stored(pickedMs: _sent + 9000, several: true),
    ]).columns.single;
    expect(column.strongCard, isTrue);
    expect(column.strongStations, isFalse);
  });

  test('a node which is entry and station stands there once', () {
    final column = _view([
      _way(entry: _node(2), stations: [_node(2)]),
    ]).columns.single;
    expect(column.chain, [_node(2)]);
  });

  test('a station says what it sees', () {
    final column = _view([
      _way(stations: [_node(2), _node(3)], host: _node(9)),
    ]).columns.single;
    String text(int position) =>
        stationCallout(column, position, contact: 'Mia', node: null).text!;
    expect(text(0), startsWith('Sees your internet address'));
    expect(text(0), contains('not for whom'.substring(1)));
    expect(text(1), startsWith('Sees only the server before it'));
    expect(text(2), startsWith('Sees mailbox numbers'));
    final reply = _view([_way(reply: true)]).columns.single;
    expect(
      stationCallout(reply, 1, contact: 'Mia', node: null).text,
      endsWith("Mia's phone chose the stations of this way."),
    );
  });

  test('what the last station sees depends on where the path ends', () {
    String last(bool? closed, {String? entry, List<String>? stations}) {
      final column = _view([
        _way(
          closed: closed,
          host: _node(9),
          entry: entry,
          stations: stations ?? [_node(2), _node(3)],
        ),
      ]).columns.single;
      return stationCallout(
        column,
        column.chain.length - 1,
        contact: 'Mia',
        node: null,
      ).text!;
    }

    expect(last(true), startsWith('Sees only the server before it'));
    expect(last(false), startsWith('Sees mailbox numbers'));
    expect(last(null), startsWith('May see mailbox numbers'));
    expect(
      last(true, entry: _node(2), stations: [_node(2)]),
      startsWith('Sees your internet address and the next station'),
    );
    expect(
      last(null, entry: _node(2), stations: [_node(2)]),
      startsWith('Sees your internet address. May see mailbox numbers'),
    );
  });

  test('no times where it is not known which copy was picked up', () {
    final view = _view([_stored(pickedMs: _sent + 242000, several: true)]);
    expect(view.headline, 'Delivered.');
    expect((view.toMailbox, view.waited), (null, null));
    final column = view.columns.single;
    for (final text in [
      stationCallout(column, 0, contact: 'Mia', node: null).text,
      mailboxCallout(
        column,
        title: 'Mailbox',
        contact: 'Mia',
        node: null,
        time: (_) => '',
      ).text,
    ]) {
      expect(text, contains('which copy was picked up is not known'));
    }
  });

  test('a time of a server which cannot be is left out', () {
    const day = 24 * 3600 * 1000;
    WayColumn stored(int ms, {int? pickedMs, bool several = false}) => _view([
      _way(
        status: RoutingAck.statusStored,
        serverMs: ms,
        answeredMs: _sent + 60000,
        pickedMs: pickedMs,
        several: several,
      ),
    ]).columns.single;
    for (final ms in [-1, 0, _sent - 1, _sent + 60001, _sent + 9 * day]) {
      final column = stored(ms);
      expect((column.state, column.storedAt), (WayState.stored, null));
    }
    expect(stored(_sent).storedAt, isNotNull);
    expect(stored(_sent + 60000).storedAt, isNotNull);
    // Picked up before it was stored, or perhaps another copy.
    const early = _sent + 20000;
    expect(stored(_sent + 30000, pickedMs: early).storedAt, isNull);
    expect(stored(_sent + 10000, pickedMs: early).storedAt, isNotNull);
    expect(
      stored(_sent + 10000, pickedMs: early, several: true).storedAt,
      isNull,
    );
    final view = _view([
      _way(
        status: RoutingAck.statusStored,
        serverMs: _sent + 30000,
        answeredMs: _sent + 60000,
        pickedMs: early,
      ),
    ]);
    expect((view.toMailbox, view.waited), (null, null));
  });

  test('a receipt without a known time has no empty value', () {
    final rows = contactCallout('Mia', read: '', delivered: '').rows;
    expect(rows, [('Read', 'Yes'), ('Delivered', 'Yes')]);
  });

  test('a mailbox it was picked up from gives no reason for a refusal', () {
    // The receipt of the first attempt was lost, the second was refused.
    final column = _view([
      _way(
        status: RoutingAck.statusMailboxFull,
        answeredMs: _sent + 1,
        pickedMs: _sent + 9000,
        several: true,
      ),
    ]).columns.single;
    expect((column.state, column.refusal), (WayState.pickedUp, null));
  });

  test('no receipt number where no receipt was asked for', () {
    final column = _view([
      _way(asks: false, pickedMs: _sent + 9000, host: _node(9)),
    ]).columns.single;
    expect(column.state, WayState.pickedUp);
    for (final text in [
      stationCallout(column, 2, contact: 'Mia', node: null).text,
      mailboxCallout(
        column,
        title: 'Mailbox',
        contact: 'Mia',
        node: null,
        time: (_) => '',
      ).text,
    ]) {
      expect(text, contains('mailbox numbers'));
      expect(text, isNot(contains('receipt')));
    }
  });

  test('a receipt without a time of the node is a receipt', () {
    final view = _view([
      _way(status: RoutingAck.statusStored, answeredMs: _sent + 2500),
    ], status: MessageStatus.routed);
    expect(view.columns.single.receipt, isTrue);
    expect(view.subtitles, ['The dotted lines are the receipts coming back.']);
  });

  test('an entry which is a later station still sees the address', () {
    final column = _view([
      _way(entry: _node(2), stations: [_node(3), _node(2), _node(4)]),
    ]).columns.single;
    expect(
      stationCallout(column, 2, contact: 'Mia', node: null).text,
      startsWith('Sees your internet address'),
    );
  });

  test('reliability is unknown without figures, an answer time only when '
      'connected', () {
    final column = _view([_way()]).columns.single;
    List<(String, String)> rows(NetworkNode? node) =>
        stationCallout(column, 0, contact: 'Mia', node: node).rows;
    expect(rows(null), [('Seen from this phone', 'Unknown')]);
    final stats = PeerStats(
      address: 'a:1',
      successCount: 20,
      averageLatencyMs: 37,
    );
    expect(rows(NetworkNode(stats, connected: true, hasMailbox: false)), [
      ('Seen from this phone', 'Very reliable'),
      ('Answers in', '37 ms'),
    ]);
    expect(
      rows(NetworkNode(stats, connected: false, hasMailbox: false)),
      hasLength(1),
    );
  });

  test('the contact and push callouts', () {
    expect(
      contactCallout('Mia', read: '2:12 PM', delivered: null).text,
      endsWith("Mia's phone chose this way. Yours does not know it."),
    );
    expect(
      contactCallout('Mia', read: null, delivered: null).text,
      'No receipt from Mia yet.',
    );
    expect(
      pushCallout.text,
      'Planned. A push will only say that something is waiting, never what or '
      'from whom.',
    );
  });
}
