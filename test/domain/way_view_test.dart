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
}) => AttemptWay(
  handedOverAtMs: _sent,
  way: MessageWay(
    index: index,
    entryId: entry ?? _node(1),
    stationIds: stations ?? [_node(2), _node(3)],
    mailboxId: '0$index' * 20,
    hostId: host,
    endsAtHost: true,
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
    expect(state(_way(), after: 99000), WayState.waiting);
    expect(state(_way(), after: 101000), WayState.noReceipt);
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

  test('reliability is unknown without figures, an answer time only when '
      'connected', () {
    final column = _view([_way()]).columns.single;
    List<(String, String)> rows(NetworkNode? node) =>
        stationCallout(column, 0, contact: 'Mia', node: node).rows;
    expect(rows(null), [('This server', 'Unknown')]);
    final stats = PeerStats(
      address: 'a:1',
      successCount: 20,
      averageLatencyMs: 37,
    );
    expect(rows(NetworkNode(stats, connected: true, hasMailbox: false)), [
      ('This server', 'Very reliable'),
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
