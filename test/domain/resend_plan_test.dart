import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/message_lifecycle.dart';
import 'package:redpanda/domain/resend_plan.dart';
import 'package:redpanda/domain/waiting_text.dart';

final _now = DateTime(2030, 6, 30, 12);

Message _row(
  int id, {
  int status = MessageStatus.pending,
  Duration age = const Duration(hours: 1),
  int tries = 1,
  Duration? sinceTry = Duration.zero,
}) => Message(
  id: id,
  conversationId: 'c',
  content: 'm$id',
  timestamp: _now.subtract(age),
  status: status,
  type: 0,
  retryCount: tries,
  lastRetryAt: sinceTry == null ? null : _now.subtract(sinceTry),
  direction: 0,
  readState: 0,
);

void main() {
  Message fresh(int id) =>
      _row(id, tries: 0, sinceTry: null, age: Duration.zero);
  const day = Duration(days: 1);
  Message routed(int id, Duration sinceTry) =>
      _row(id, status: MessageStatus.routed, age: day * 9, sinceTry: sinceTry);
  Message givenUp(int id, {int tries = 12, Duration age = day}) =>
      _row(id, status: MessageStatus.failed, tries: tries, age: age);

  // name, rows, heard, through, sent ids, expired ids
  final table = <(String, List<Message>, bool, bool, List<int>, List<int>)>[
    ('nothing due', [_row(1), _row(2)], false, false, [], []),
    ('a new one at once', [_row(1), fresh(2)], false, false, [2], []),
    (
      'only the oldest is probed',
      [_row(2, sinceTry: day), _row(1, age: day, sinceTry: day)],
      false,
      false,
      [1],
      [],
    ),
    (
      'a newer due one waits for the oldest',
      [_row(1, age: day), _row(2, sinceTry: day)],
      false,
      false,
      [],
      [],
    ),
    (
      'a sign of life: all, oldest first',
      [_row(2), _row(1, age: day), givenUp(3), routed(4, day * 8)],
      true,
      false,
      [4, 1, 3, 2],
      [],
    ),
    (
      'got through: the pending ones follow',
      [_row(1), givenUp(3), routed(4, day * 8), _row(2)],
      false,
      true,
      [1, 2, 4],
      [],
    ),
    ('routed within the mailbox period', [routed(1, day)], true, false, [], []),
    (
      'routed after it is the probe',
      [routed(1, day * 7)],
      false,
      false,
      [1],
      [],
    ),
    ('given up: not without a sign', [givenUp(1)], false, false, [], []),
    ('too large', [givenUp(1, tries: tooLargeCount)], true, false, [], []),
    ('final before 12 tries', [givenUp(1, tries: 0)], true, false, [], []),
    ('given up too old', [givenUp(1, age: day * 31)], true, false, [], []),
    ('expired', [_row(1, age: day * 31)], true, false, [], [1]),
    (
      'clock set back',
      [_row(1, age: -day, sinceTry: -day)],
      false,
      false,
      [1],
      [],
    ),
  ];

  for (final (name, rows, heard, through, sent, expired) in table) {
    test(name, () {
      final plan = planResend(rows, _now, heard: heard, through: through);
      expect([
        for (final m in [...plan.send, ...plan.routedProbes]) m.id,
      ], sent);
      expect([for (final m in plan.expired) m.id], expired);
    });
  }

  test('the waits grow to one a day', () {
    var total = Duration.zero;
    var tries = 0;
    while (total < resendPeriod) {
      total += backoffFor(tries++);
    }
    expect(backoffFor(11), const Duration(minutes: 30));
    expect(backoffFor(12), const Duration(hours: 1));
    expect(backoffFor(1000), const Duration(days: 1));
    expect(tries, lessThan(50));
  });

  test('the time the sender names counts, unless missing or in the future', () {
    const hour = 3600000;
    const minute = 60000;
    const now = 1000 * hour;
    int at(int? sent) => placedAtMs(sentAtMs: sent, nowMs: now);
    expect(at(now - 1000), now - 1000);
    expect(at(now - 5 * hour), now - 5 * hour);
    expect(at(now - 40 * 24 * hour), now - 40 * 24 * hour);
    expect(at(1), 1);
    expect(at(now), now);
    expect(at(now + 1), now);
    expect(at(now + 2 * minute), now);
    expect(at(now + hour), now);
    expect(at(null), now);
    expect(at(0), now);
    expect(at(-1), now);
  });

  test('one routed one a day, beside the waiting one', () {
    final old = [
      routed(1, day * 9),
      routed(2, day * 9),
      _row(3, sinceTry: day),
    ];
    final plan = planResend(old, _now);
    expect([for (final m in plan.send) m.id], [3]);
    expect([for (final m in plan.routedProbes) m.id], [1, 2]);
  });

  test('what a waiting message says', () {
    Message sent(int tries, {Duration? since = Duration.zero}) =>
        _row(1, status: MessageStatus.sent, tries: tries, sinceTry: since);
    const offline = 'Will be sent when you are online';
    const again = 'Not sent yet, trying again';
    const tom = 'Will be sent when Tom is back';
    final cases = <(String, Message, bool, String?, bool, String?)>[
      ('new', fresh(1), true, 'Tom', false, 'Sending…'),
      ('new, offline', fresh(1), false, 'Tom', false, offline),
      ('tried once', _row(1), true, 'Tom', false, again),
      ('tried twice, in flight', sent(2), true, 'Tom', false, again),
      ('tried often', _row(1, tries: 3), true, 'Tom', false, tom),
      (
        'in a group',
        _row(1, tries: 3),
        true,
        null,
        false,
        'Will be sent when the others are back',
      ),
      ('given up', givenUp(1), true, 'Tom', false, tom),
      ('first time on its way', sent(0), true, 'Tom', false, null),
      ('sent to nobody', sent(3, since: null), true, 'Tom', false, null),
      ('too large', givenUp(1, tries: tooLargeCount), true, 'Tom', false, null),
      ('routed', routed(1, day), false, 'Tom', false, null),
      ('out of the group', _row(1), true, null, true, null),
    ];
    for (final (name, row, connected, contact, isOut, text) in cases) {
      expect(
        waitingText(
          row,
          now: _now,
          connected: connected,
          contact: contact,
          isOut: isOut,
        ),
        text,
        reason: name,
      );
    }
    String? unknown(Message row, {required bool showedCode}) => waitingText(
      row,
      now: _now,
      connected: true,
      contact: 'Mia',
      mailboxUnknown: true,
      showedCode: showedCode,
    );
    final tried = _row(1, tries: 5);
    expect(
      unknown(tried, showedCode: true),
      'Will be sent when Mia has scanned your code',
    );
    expect(unknown(tried, showedCode: false), again);
    expect(
      unknown(_row(1, tries: 0), showedCode: true),
      'Not confirmed yet, trying again',
    );
  });

  test('which own messages hang', () {
    final never = fresh(1);
    Message sent(int tries) =>
        _row(1, status: MessageStatus.sent, tries: tries);
    final cases = <(String, Message, bool, bool)>[
      ('never tried', never, false, false),
      ('tried once', _row(1), false, true),
      ('on its way for the first time', sent(0), false, false),
      ('on its way again', sent(3), false, true),
      (
        'sent to nobody',
        _row(1, status: MessageStatus.sent, tries: 3, sinceTry: null),
        false,
        false,
      ),
      ('given up, recent', givenUp(1), false, true),
      ('given up, old', givenUp(1, age: day * 31), false, false),
      ('too large', givenUp(1, tries: tooLargeCount), false, false),
      ('in a mailbox', routed(1, day), false, false),
      ('never tried, offline', never, true, true),
    ];
    for (final (name, row, offline, hangs) in cases) {
      expect(isHanging(row, _now, offline: offline), hangs, reason: name);
    }
  });
}
