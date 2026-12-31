import 'dart:math';

import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/message_lifecycle.dart';

/// When a message that did not get through is sent again. No I/O: rows, the
/// clock and what was heard go in, the outbox carries the answer out.

/// The first back-off step past which the waits double up to [maxBackoff].
/// Also the number of tries after which earlier versions gave up, so a
/// `failed` row with at least this count is one the app may take up again.
const int longBackoffFrom = 12;

/// The longest wait between two tries.
const Duration maxBackoff = Duration(days: 1);

/// How long after its own time a message is still tried.
const Duration resendPeriod = Duration(days: 30);

/// How long a mailbox keeps an item: a `routed` message nobody confirmed is
/// due again only after this.
const Duration mailboxPeriod = Duration(days: 7);

/// How many encryptions for waiting messages a chat allows without a
/// confirmation of the partner before a sign of life lets only one message go.
/// A gap of more than 512 counters breaks the chat for good.
const int maxUnconfirmedResends = 100;

/// From here on a member gets one old message for each sign of life of theirs.
const int resendHardStop = 200;

/// Where nothing old is sent any more until a confirmation.
const int resendEnd = 400;

/// The encryptions for waiting messages of one chat since each member (1:1:
/// '') last confirmed one.
class ResendBound {
  final Map<String, int> _counts;

  /// Those whose count limits the chain: heard from lately, or else all.
  final List<String> _alive;

  ResendBound(Iterable<String> members, Iterable<String> alive, this._counts)
    : _alive = (alive.isEmpty ? members : alive).toList(),
      _members = members.toList();

  final List<String> _members;

  /// Only one message per sign of life goes to [member].
  bool isOver(String member) => (_counts[member] ?? 0) >= maxUnconfirmedResends;

  /// Nothing old goes to [member] without a sign of life of their own.
  bool isStopped(String member) => (_counts[member] ?? 0) >= resendHardStop;

  bool get ended => _alive.any((m) => (_counts[m] ?? 0) >= resendEnd);

  /// One more encryption; it moves the chain for all members.
  void count() {
    for (final m in _members) {
      _counts[m] = (_counts[m] ?? 0) + 1;
    }
  }
}

/// Without a confirmation at most one `routed` message of a chat is sent
/// again in this time.
const Duration routedProbeEvery = Duration(days: 1);

/// `Messages.retryCount` of a `failed` row too large to send. Any count from
/// 0 up to [longBackoffFrom] also means final.
const int tooLargeCount = -1;

/// 10 s, 30 s, then 1, 2, 4 ... minutes up to 30; from [longBackoffFrom] on
/// doubling again up to [maxBackoff].
Duration backoffFor(int retryCount) {
  if (retryCount < 2) return Duration(seconds: retryCount < 1 ? 10 : 30);
  if (retryCount < longBackoffFrom) {
    return Duration(minutes: min(1 << min(retryCount - 2, 5), 30));
  }
  final minutes = 30 << min(retryCount - longBackoffFrom + 1, 6);
  return Duration(minutes: min(minutes, maxBackoff.inMinutes));
}

/// A message never tried, or one the user asked to send again.
bool isNew(Message row) =>
    row.status == MessageStatus.pending &&
    row.retryCount == 0 &&
    row.lastRetryAt == null;

bool _tooOld(Message row, DateTime now) =>
    now.difference(row.timestamp) > resendPeriod;

/// A `failed` row that takes part again when the partner shows up.
bool isRevivable(Message row, DateTime now) =>
    row.status == MessageStatus.failed &&
    row.retryCount >= longBackoffFrom &&
    !_tooOld(row, now);

/// An own message whose sending hangs, which the overview says: it has been
/// tried without getting through (also while it is being tried again), it
/// cannot even be tried ([offline]), or an earlier version had given it up and
/// it still waits.
bool isHanging(Message row, DateTime now, {required bool offline}) =>
    (row.status == MessageStatus.pending && (offline || !isNew(row))) ||
    (row.status == MessageStatus.sent &&
        row.retryCount > 0 &&
        row.lastRetryAt != null) ||
    isRevivable(row, now);

/// A last try in the future means the clock was set back: due.
bool _elapsed(DateTime? since, Duration wait, DateTime now) =>
    since == null || since.isAfter(now) || now.difference(since) >= wait;

bool _routedAgain(Message row, DateTime now) =>
    row.status == MessageStatus.routed &&
    !_tooOld(row, now) &&
    _elapsed(row.lastRetryAt ?? row.timestamp, mailboxPeriod, now);

const Duration _reconnectWait = Duration(hours: 1);

/// What to do now with the outgoing rows of ONE conversation.
class ResendPlan {
  /// Waiting longer than [resendPeriod]: to be given up.
  final List<Message> expired;

  /// To be tried in this order. After a failure only [isNew] rows of the
  /// rest are still tried.
  final List<Message> send;

  /// `routed` rows of which at most one is sent, oldest first.
  final List<Message> routedProbes;

  const ResendPlan(this.expired, this.send, this.routedProbes);
}

/// [rows] are the conversation's own `pending`, `sent`, `routed` and `failed`
/// messages.
///
/// * [heard]: the partner showed a sign of life — everything waiting goes.
/// * [through]: a message just reached a mailbox — the other `pending` ones
///   follow.
/// * Otherwise only new messages and, as a probe, the oldest waiting one at
///   its time ([probeNow], a reconnect, does not wait for that time if the
///   wait is under an hour or an hour has passed), none while one is on
///   its way (`sent`). Apart from that one `routed` message a day.
/// * [held] rows (row ids) cannot go without a sign of life and leave the
///   probe to the next one.
/// * [forced] rows (row ids) are tried whatever else holds.
ResendPlan planResend(
  Iterable<Message> rows,
  DateTime now, {
  bool heard = false,
  bool through = false,
  bool probeNow = false,
  Set<int> forced = const {},
  Set<int> held = const {},
}) {
  final sorted = rows.toList()
    ..sort((a, b) {
      final byTime = a.timestamp.compareTo(b.timestamp);
      return byTime != 0 ? byTime : a.id.compareTo(b.id);
    });
  final expired = <Message>[];
  final send = <Message>[];
  final routedProbes = <Message>[];
  var probed = sorted.any((r) => r.status == MessageStatus.sent);
  final routedProbeUsed = sorted.any(
    (r) =>
        r.status == MessageStatus.routed &&
        !_elapsed(r.lastRetryAt, routedProbeEvery, now),
  );
  for (final row in sorted) {
    final pending = row.status == MessageStatus.pending;
    if (pending && !isNew(row) && _tooOld(row, now)) {
      expired.add(row);
      continue;
    }
    final routedAgain = _routedAgain(row, now);
    final revivable = isRevivable(row, now);
    if (!pending && !routedAgain && !revivable) continue;
    // Took the place of one that was tried, and was not tried itself: it
    // waits for nobody's turn.
    final replaced = pending && row.retryCount > 0 && row.lastRetryAt == null;
    var take =
        isNew(row) ||
        replaced ||
        forced.contains(row.id) ||
        heard ||
        (through && pending);
    if (pending &&
        !isNew(row) &&
        !replaced &&
        !probed &&
        !held.contains(row.id)) {
      probed = true;
      take =
          take ||
          (probeNow &&
              (backoffFor(row.retryCount) < _reconnectWait ||
                  _elapsed(row.lastRetryAt, _reconnectWait, now))) ||
          _elapsed(row.lastRetryAt, backoffFor(row.retryCount), now);
    }
    if (take) {
      send.add(row);
    } else if (routedAgain && !routedProbeUsed) {
      routedProbes.add(row);
    }
  }
  return ResendPlan(expired, send, routedProbes);
}

/// Where an incoming message belongs in the chat: the time the sender names,
/// but never after [nowMs], the own time of receiving it, which also counts
/// if none is named. So what is written in reply stands below.
int placedAtMs({required int? sentAtMs, required int nowMs}) {
  if (sentAtMs == null || sentAtMs <= 0) return nowMs;
  return min(sentAtMs, nowMs);
}
