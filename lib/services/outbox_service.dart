import 'dart:async';

import 'package:drift/drift.dart' as drift;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hex/hex.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/domain/resend_plan.dart' as resend;
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/repositories/message_repository.dart';
import 'package:redpanda/repositories/message_way_repository.dart';
import 'package:redpanda/repositories/picture_repository.dart';
import 'package:redpanda/repositories/reaction_repository.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

/// Why a delivery attempt did not hand the message to the network.
enum DeliveryFailure {
  /// MS08: the fan-out reached some, but not all, group members.
  groupPartial,

  /// BAD_REQUEST — over the per-item size limit; retrying cannot help.
  tooLarge,

  /// The recipient's mailbox is full (reject-new), reported by the R-ACK.
  mailboxFull,

  /// Any other deposit failure (e.g. no route could be built).
  depositRejected,

  /// The channel's partner mailbox is not known yet (REDPANDAJ-2DR).
  unknownCounterpart,

  /// Anything else (not connected, socket error, isolate timeout …).
  transport,
}

/// The outcome of ONE delivery attempt for ONE message (T112).
///
/// The outbox emits these for every attempt it makes, successful or not, and
/// once more when the R-ACK of a 1:1 send reports a full mailbox.
/// It is what makes the send path observable from outside without giving anyone
/// else a way into it: the chat screen renders a snackbar for the attempt
/// the user just triggered instead of running the send itself.
@immutable
class DeliveryAttempt {
  /// `Messages.id` of the row the attempt was made for.
  final int messageRowId;

  final String conversationId;

  /// The row's backoff step at attempt time: `retryCount + 1`.
  ///
  /// NOT a count of network attempts — re-queues advance `retryCount` too.
  /// What it does say reliably is `attempt == 1`: the very first attempt of
  /// a message, or the first after the user reset it with
  /// [OutboxService.retryNow]. That is the one the composer reports.
  final int attempt;

  /// Null when the message was handed to the network.
  final DeliveryFailure? failure;

  /// MS08: number of members the fan-out did not reach
  /// ([DeliveryFailure.groupPartial] only).
  final int unreachedMembers;

  const DeliveryAttempt({
    required this.messageRowId,
    required this.conversationId,
    required this.attempt,
    this.failure,
    this.unreachedMembers = 0,
  });

  bool get succeeded => failure == null;

  @override
  String toString() =>
      'DeliveryAttempt(row $messageRowId, attempt $attempt, '
      '${failure?.name ?? 'ok'})';
}

/// The app's outbox: the ONE component that hands a message to the network
/// (T112).
///
/// Before this, the send attempt existed twice — `chat_screen._sendMessage`
/// for the composer and `SendRetryQueue.retryPending` for every later
/// attempt — with two different policies for the same failures (the queue
/// applied the QUOTA_EXCEEDED penalty and the retry cap, the screen did
/// not), and the UI reached into the network client, the message repository
/// and the group repository to do it
/// (`DDD_ARCHITEKTUR_REVIEW_2026-08-31.md` §6 P1, `mobile-opus.md` §4/§6.1).
/// Now the UI only [enqueue]s and this class owns send, retry, backoff,
/// every failure policy and every ACK transition.
///
/// When a message is tried again is decided by [resend.planResend]: a new one
/// at once; while nothing gets through only the oldest waiting one of a chat,
/// at its back-off times, up to [resend.resendPeriod] after its own time; on
/// a sign of life of the partner ([onSignOfLife]) everything waiting, oldest
/// first. A message which reached a mailbox (R-ACK `stored`) takes the other
/// waiting ones with it. After [resend.maxUnconfirmedResends] encryptions for
/// waiting messages without a confirmation of the partner, a sign of life lets
/// one message go; from [resend.resendHardStop] on only a sign of life of that
/// very member does, and at [resend.resendEnd] nothing old is sent. Nothing
/// is tried while not connected.
///
/// T164: a negative R-ACK or R-ACK timeout ([onRoutingAck]) re-sends a 1:1
/// message at once, at most [maxImmediateAckRetries] times.
///
/// This is deliberately NOT part of `MessageSyncService`'s persistence chain
/// (T110): that chain serializes every state write, and a send attempt can
/// block for seconds on the network. The two meet only where they must —
/// the chain routes ACK updates into [onRoutingAck]/[onChannelAck] so the
/// lifecycle stays owned by one class.
class OutboxService {
  final MessageRepository _messages;
  final RedPandaClient _client;
  final GroupRepository _groups;
  late final _reactions = ReactionRepository(_messages.database);

  /// How long a change of a group can still lose.
  static const Duration removalCanLose = Duration(days: 7);

  /// Periodic tick. Lowered from 60s to 10s to match the 10s first backoff —
  /// a 60s tick would make the first fast retry no faster than one full
  /// minute. Each pass is a cheap indexed DB query (getPendingMessages on
  /// status=pending) and overlapping passes are skipped (see [runPass]),
  /// so ticking every 10s is safe.
  static const Duration checkInterval = Duration(seconds: 10);

  /// Safety-net threshold for [MessageRepository.requeueStaleSent] (TD002/
  /// T51): well above the R-ACK timeout (90s, RedPandaLightClient.ackTimeout)
  /// so a normally tag-tracked send always gets its own timeout requeue via
  /// [onRoutingAck] first — this only catches sends that got no ack tag at
  /// all and would otherwise stay `sent` for the rest of the running session
  /// (no self-heal without an app restart).
  static const Duration staleSentThreshold = Duration(minutes: 3);

  /// T164: how many times ONE 1:1 message may be re-sent immediately after a
  /// negative R-ACK (HANDLE_EXPIRED, REJECTED, unknown status) or an R-ACK
  /// timeout, per process. Beyond that the re-queue falls back to the normal
  /// [backoffFor] window — this is what keeps "send, negative R-ACK, send
  /// again at once" from becoming a send loop: a node that rejects in
  /// milliseconds would otherwise burn counters of the chat's ratchet
  /// within seconds.
  /// Two is a judgement call, not a measurement: the testnet losses (lab
  /// 2026-11-22) were single sends whose re-send takes a different route
  /// (the reply block is single-use), so one or two fresh routes should
  /// cover the transient case; a third consecutive negative R-ACK points at
  /// persistent trouble, where the schedule's spacing is what matters.
  static const int maxImmediateAckRetries = 2;

  Timer? _timer;
  bool _passInProgress = false;
  Future<void>? _passFuture;
  bool _rerunRequested = false;
  bool _rerunIgnoresBackoff = false;
  StreamSubscription<ConnectionStatus>? _connectionSub;

  /// Conversations whose partner was heard since the last pass, with the
  /// group members concerned (null: the 1:1 partner, or all members).
  final Map<String, Set<String?>> _heard = {};

  /// Conversations in which a message reached a mailbox since the last pass,
  /// as [_heard].
  final Map<String, Set<String?>> _through = {};

  /// Per (conversation id, network message id) of a group message: when which
  /// member was last sent a copy the network took, and how often.
  final Map<(String, String), Map<String, (DateTime, int)>> _sentTo = {};

  /// Per conversation: the oldest picture message which found no place in the
  /// running pass.
  final Map<String, int> _noPlace = {};

  /// The row being sent: its try is not noted in it yet.
  int? _sending;

  /// Row ids the user asked to send again: not new messages.
  final Set<int> _asked = {};

  /// Per (conversation id, network message id) of a 1:1 message: first sent as
  /// a new one by this process, so its immediate re-sends pass the bound.
  final Set<(String, String)> _fresh = {};

  /// How often the connection was lost.
  int _cuts = 0;

  /// T164: (conversation id, network message id) of messages the next pass
  /// attempts regardless of their backoff window (negative R-ACK / timeout).
  final Set<(String, String)> _flushMessages = {};

  /// T164: immediate re-sends already granted per (conversation id, network
  /// message id) of a 1:1 message — the [maxImmediateAckRetries] budget. In
  /// memory, per process. Dropped once the message is done (`routed`,
  /// `delivered`, `failed`) or the user resets it ([retryNow]). Group
  /// messages never get an entry (see [onRoutingAck]).
  final Map<(String, String), int> _immediateAckRetries = {};
  ConnectionStatus? _lastSeenStatus;

  /// Set by the first [start]: the next pass begins with
  /// [recoverAfterRestart]. Running the recovery inside the pass (instead of
  /// next to it) serializes it with the first send attempts, so it can never
  /// flip a row back to `pending` that this process has just sent. Cleared
  /// only once the recovery succeeded; until then no pass sends anything.
  bool _started = false;
  bool _recoveryDue = false;
  bool _disposed = false;
  final _attemptController = StreamController<DeliveryAttempt>.broadcast();

  /// The sent pictures: a picture message needs a place and its reference.
  final PictureRepository? _pictures;

  OutboxService(this._messages, this._client, this._groups, {this._pictures});

  /// Drops what is remembered about a removed conversation.
  void forgetConversation(String conversationId) {
    _heard.remove(conversationId);
    _through.remove(conversationId);
    _sentTo.removeWhere((key, _) => key.$1 == conversationId);
    _fresh.removeWhere((key) => key.$1 == conversationId);
    _flushMessages.removeWhere((key) => key.$1 == conversationId);
    _immediateAckRetries.removeWhere((key, _) => key.$1 == conversationId);
  }

  /// Number of messages this outbox keeps immediate-retry bookkeeping for
  /// (T164 review L2: must not grow with every message ever sent).
  @visibleForTesting
  int get trackedAckStates => _immediateAckRetries.length;

  /// Every attempt this outbox makes, in order, plus the full-mailbox reports
  /// of [onRoutingAck]. Broadcast and lossy by design: a report is for who
  /// listens when it is made and is not kept. The message row holds the
  /// status, not the reason.
  Stream<DeliveryAttempt> get attempts => _attemptController.stream;

  /// The pass currently running (including a rerun it may still trigger), or
  /// a completed future when the outbox is idle. [enqueue] and [retryNow]
  /// kick a pass without waiting for it, so this is how a test — or anything
  /// that wants to observe the result rather than the queueing — waits for
  /// the attempt to have happened.
  Future<void> get settled => _passFuture ?? Future<void>.value();

  /// The clock of the resend rules.
  DateTime now() => _messages.now();

  /// Starts the schedule. The first call also queues [recoverAfterRestart]
  /// ahead of the first pass (TD137) — this is the process start. Not when a
  /// pass already ran: rows it sent carry live ack tags and must stay `sent`.
  /// A no-op after [dispose].
  void start() {
    if (_disposed) return;
    if (!_started) {
      _started = true;
      _recoveryDue = _passFuture == null;
    }
    final ways = MessageWayRepository(_messages.database);
    unawaited(ways.purgeIfDue(_messages.now()));
    _timer ??= Timer.periodic(checkInterval, (_) {
      unawaited(ways.purgeIfDue(_messages.now()));
      unawaited(
        runPass().catchError(
          (Object e) => debugPrint('OutboxService: retry pass failed: $e'),
        ),
      );
    });
    // T27: on (re)connect, re-send pending messages immediately instead of
    // waiting out their backoff window — a message that failed because the
    // device was offline is deliverable the moment the connection is back
    // (before this, an airplane-mode send waited up to a full backoff
    // window of minutes after reconnecting).
    _connectionSub ??= _client.connectionStatus.listen((status) {
      final wasConnected = _lastSeenStatus == ConnectionStatus.connected;
      _lastSeenStatus = status;
      if (wasConnected && status != ConnectionStatus.connected) _cuts++;
      if (status == ConnectionStatus.connected && !wasConnected) {
        unawaited(
          runPass(ignoreBackoff: true).catchError(
            (Object e) =>
                debugPrint('OutboxService: reconnect pass failed: $e'),
          ),
        );
      }
    });
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    unawaited(_connectionSub?.cancel());
    _connectionSub = null;
    _lastSeenStatus = null;
  }

  /// Without a schedule ([start]) nothing is known, and sends are tried.
  bool get _connected =>
      !_started || _lastSeenStatus == ConnectionStatus.connected;

  static String _newMessageId() => HEX.encode(crypto.random.bytes(16));

  /// Stops the schedule and releases the attempt stream. A pass still in
  /// flight ends after its current attempt and runs no rerun; the returned
  /// future waits for that, so a caller that awaits it can close the message
  /// repository and the network client afterwards. (A torn-down provider
  /// scope does not await it — the early end of the pass is what keeps it
  /// off a closed database there.)
  Future<void> dispose() async {
    _disposed = true;
    stop();
    _heard.clear();
    _through.clear();
    _flushMessages.clear();
    try {
      await settled;
    } catch (e) {
      debugPrint('OutboxService: pass failed while disposing: $e');
    }
    await _attemptController.close();
  }

  /// Re-queues every message the previous process left `sent` (TD137).
  ///
  /// Ack tags live only in memory, so a message handed to the network but
  /// not R-ACKed before the last shutdown can never be confirmed or timed
  /// out — it would stay `sent` forever. The re-send reuses the stable
  /// network message id, so receivers that already got it deduplicate it.
  /// Runs once, as the first step of the first pass after [start]; returns
  /// the number of re-queued messages.
  @visibleForTesting
  Future<int> recoverAfterRestart() async {
    final count = await _messages.requeueStuckSent();
    if (count > 0) {
      debugPrint('OutboxService: re-queued $count stuck sent message(s)');
    }
    return count;
  }

  /// See [resend.backoffFor].
  static Duration backoffFor(int retryCount) => resend.backoffFor(retryCount);

  /// When the backoff window for [msg] ends. Null when it has no previous
  /// attempt — it is due immediately. The one place that turns a row's
  /// backoff bookkeeping into a time (TD136): the UI reads this instead of
  /// re-deriving it. Only the oldest waiting message of a chat is tried then.
  static DateTime? nextAttemptAt(Message msg) =>
      msg.lastRetryAt?.add(backoffFor(msg.retryCount));

  /// True if the backoff window for [msg] has elapsed.
  static bool isDue(Message msg, DateTime now) {
    final next = nextAttemptAt(msg);
    return next == null || !now.isBefore(next);
  }

  /// Queues a locally composed message and kicks a send pass. The ONLY way
  /// into the send path from the app — the composer does not send.
  ///
  /// Returns the `Messages.id` of the queued row. The returned future
  /// completes once the row exists, NOT once it was delivered: delivery is
  /// the outbox's business and is reported through [attempts] and the row's
  /// status.
  Future<int> enqueue({
    required String conversationId,
    required MessageBody body,
  }) async {
    // Stored before the first try: a try that times out here may still have
    // sent, and the next one has to use the same id.
    final messageId = _newMessageId();
    final rowId = await _messages.insertOutgoing(
      conversationId: conversationId,
      body: body,
      messageId: messageId,
    );
    final group = await _groups.getGroup(conversationId);
    if (group != null) {
      await _noteRecipients(group, rowId, messageId, _messages.now());
    }
    _kickSend();
    return rowId;
  }

  /// Says [kind] to the message [targetId] of the chat; the kind already said
  /// takes it back. False if nothing was done.
  Future<bool> react(
    String conversationId,
    String targetId,
    ReactionKind kind,
  ) async {
    final done = await _messages.transaction(() async {
      final target = await _messages.getByNetworkId(conversationId, targetId);
      if (target == null ||
          !MessageType.isFromPerson(target.type) ||
          !Reaction.isMessageId(targetId)) {
        return false;
      }
      final group = await _groups.getGroup(conversationId);
      if (group == null
          ? !await _messages.hasChannel(conversationId)
          : group.isOut) {
        return false;
      }
      final previous = await _reactions.find(
        conversationId,
        targetId,
        ownReactor,
      );
      final said = previous?.kind ?? ReactionKind.none.index;
      final next = said == kind.index ? ReactionKind.none : kind;
      if (next.index == said) return false;
      final now = _messages.now();
      final id = _newMessageId();
      // What replaces a try without a confirmation is not new: it counts for
      // the bound of the chat and waits at it.
      var tried = false;
      for (final old in await _messages.carriers(conversationId, targetId)) {
        tried |=
            old.status != MessageStatus.delivered &&
            (old.retryCount != 0 ||
                old.lastRetryAt != null ||
                old.id == _sending);
        await _discard(old);
      }
      // Newer than the last one, also with the clock set back.
      var sentAtMs = now.millisecondsSinceEpoch;
      if (previous != null && previous.sentAtMs >= sentAtMs) {
        sentAtMs = previous.sentAtMs + 1;
      }
      await _reactions.write(
        ReactionRow(
          conversationId: conversationId,
          targetId: targetId,
          memberId: ownReactor,
          kind: next.index,
          sentAtMs: sentAtMs,
          reactionId: id,
          arrivedAt: now,
        ),
      );
      final rowId = await _messages.insertCarrier(
        conversationId: conversationId,
        targetId: targetId,
        reactionId: id,
        retryCount: tried ? 1 : 0,
      );
      if (group != null) await _noteRecipients(group, rowId, id, now);
      return true;
    });
    if (done) _kickSend();
    return done;
  }

  void _kickSend() {
    unawaited(
      runPass().catchError(
        (Object e) => debugPrint('OutboxService: send pass failed: $e'),
      ),
    );
  }

  /// Notes who gets the own group message of the row [rowId], while that is
  /// there. With nobody to send it to it is done, if [waiting].
  Future<void> _noteRecipients(
    GroupChannelRow group,
    int rowId,
    String messageId,
    DateTime writtenAt, {
    bool waiting = true,
  }) => _messages.transaction(() async {
    if (await _messages.getMessage(rowId) == null) return;
    if (await _groups.noteRecipients(
          conversationId: group.groupId,
          messageId: messageId,
          ownMemberId: group.myMemberId,
          writtenAt: writtenAt,
        ) &&
        waiting) {
      await _messages.markSentToNobody(rowId);
    }
  });

  Future<void> _discard(Message row) async {
    await _messages.deleteWithReceipts(row);
    _forget(row.conversationId, row.messageId);
  }

  /// What the carrier [row] says. Without that it is removed.
  Future<ReactionRow?> _carried(Message row) => _messages.transaction(() async {
    final own = await _reactions.find(
      row.conversationId,
      row.replyTo ?? '',
      ownReactor,
    );
    final reaction = own?.reactionId == row.messageId ? own : null;
    if (reaction == null) await _discard(row);
    return reaction;
  });

  /// Stores the receipt of a member while the own message is there.
  Future<void> _markReceipt(
    String conversationId,
    String messageId,
    String memberId, {
    bool delivered = false,
  }) => _messages.transaction(() async {
    if (!await _messages.isOwnMessage(conversationId, messageId)) return;
    await _groups.markReceipt(
      conversationId: conversationId,
      messageId: messageId,
      memberId: memberId,
      routed: true,
      delivered: delivered,
    );
  });

  /// "Send again now" from the UI: clears the backoff bookkeeping of a
  /// pending/failed message and attempts it immediately.
  ///
  /// Returns false when the message was NOT re-queued because it moved on
  /// while the user was looking at it (an ACK confirmed it) or because it
  /// [isHeldBack] — the caller must not claim it is sending again.
  Future<bool> retryNow(int messageRowId) async {
    if (await isHeldBack(messageRowId)) return false;
    final bool requeued;
    final pictures = _pictures;
    if (pictures == null) {
      requeued = await _messages.resetForImmediateRetry(messageRowId);
    } else {
      // Together: a failed message would end its picture again.
      requeued = await pictures.transaction(() async {
        if (!await _messages.resetForImmediateRetry(messageRowId)) return false;
        final row = await _messages.getMessage(messageRowId);
        if (row?.type == MessageType.picture) {
          await pictures.renew(row!, _messages.now());
        }
        return true;
      });
    }
    if (!requeued) return false;
    _asked.add(messageRowId);
    // T164 review R8: the user starts the message over — including its
    // immediate re-send budget, like its backoff. The row is already reset
    // at this point, so a failing read here must not keep the pass from
    // being kicked (or turn the user's retry into an error): the budget
    // then simply stays as it was.
    try {
      final row = await _messages.getMessage(messageRowId);
      if (row != null) _forget(row.conversationId, row.messageId);
    } catch (e) {
      debugPrint('OutboxService: manual retry could not reset the budget: $e');
    }
    unawaited(
      runPass().catchError(
        (Object e) => debugPrint('OutboxService: manual retry failed: $e'),
      ),
    );
    return true;
  }

  /// Whether this old message is not sent now because of the bound: the chat
  /// is at [resend.resendEnd], or all who miss it are at
  /// [resend.resendHardStop].
  Future<bool> isHeldBack(int messageRowId) async {
    final row = await _messages.getMessage(messageRowId);
    if (row == null || resend.isNew(row)) return false;
    if (row.status != MessageStatus.pending &&
        row.status != MessageStatus.failed) {
      return false;
    }
    final group = await _groups.getGroup(row.conversationId);
    final chain = await _chain(row.conversationId, group);
    final bound = await _messages.resendBound(row.conversationId, chain);
    if (bound.ended) return true;
    final missing = await _missing(row, group);
    return missing.isNotEmpty && missing.every(bound.isStopped);
  }

  /// Whether one who misses the message was heard from since its last try.
  Future<bool> heardSinceLastTry(int messageRowId) async {
    final row = await _messages.getMessage(messageRowId);
    if (row == null) return false;
    final group = await _groups.getGroup(row.conversationId);
    return _messages.heardSince(
      row.conversationId,
      await _missing(row, group),
      row.lastRetryAt ?? row.timestamp,
    );
  }

  /// Who has not confirmed [row] (1:1: '').
  Future<Iterable<String>> _missing(
    Message row,
    GroupChannelRow? group,
  ) async => group == null
      ? const ['']
      : (await _groups.unconfirmedMembers(
          conversationId: row.conversationId,
          messageId: row.messageId ?? '',
          ownMemberId: group.myMemberId,
        )).all;

  /// Whom an encryption of the chat moves the chain for.
  Future<List<String>> _chain(
    String conversationId,
    GroupChannelRow? group,
  ) async => group == null
      ? const ['']
      : [
          for (final m in await _groups.getMembers(conversationId))
            if (m.memberId != group.myMemberId) m.memberId,
        ];

  /// One pass over all pending messages: sweeps stale `sent` rows back into
  /// the queue, then attempts every message whose backoff window elapsed.
  ///
  /// Passes never overlap — a pass requested while one is running is
  /// deferred to a rerun right after it, so a message enqueued during a
  /// slow pass still goes out immediately (the composer used to bypass the
  /// queue for exactly that reason) without two passes racing over the same
  /// row.
  ///
  /// [ignoreBackoff] tries the oldest waiting message of every chat without
  /// waiting for its time (used on reconnect).
  Future<void> runPass({bool ignoreBackoff = false}) {
    if (_passInProgress) {
      _rerunRequested = true;
      _rerunIgnoresBackoff = _rerunIgnoresBackoff || ignoreBackoff;
      // The in-flight loop will do the rerun, so its future is also the
      // answer to "when is what I just asked for done?".
      return _passFuture!;
    }
    // Set here, not inside the loop: `_passInProgress` and `_passFuture` must
    // become visible together, and nothing between these two statements can
    // re-enter runPass (`_passLoop` only awaits DB and network work).
    _passInProgress = true;
    return _passFuture = _passLoop(ignoreBackoff);
  }

  Future<void> _passLoop(bool ignoreBackoff) async {
    try {
      var ignore = ignoreBackoff;
      while (true) {
        _rerunRequested = false;
        _rerunIgnoresBackoff = false;
        await _pass(ignoreBackoff: ignore);
        if (!_rerunRequested || _disposed) break;
        ignore = _rerunIgnoresBackoff;
      }
    } finally {
      _passInProgress = false;
      _rerunRequested = false;
      _rerunIgnoresBackoff = false;
    }
  }

  Future<void> _pass({required bool ignoreBackoff}) async {
    _noPlace.clear();
    if (_recoveryDue) {
      // A failure aborts the pass BEFORE anything is sent and leaves the
      // recovery due, so the next pass retries it. Sending first and
      // recovering later would re-queue rows this process just sent.
      await recoverAfterRestart();
      _recoveryDue = false;
    }
    // TD002/T51: pull back anything stuck `sent` without an ack tag before
    // looking at the waiting rows, so a message this sweep just requeued is
    // picked up by the very same pass instead of waiting another tick.
    // T164: take the targeted requests BEFORE reading the rows — the
    // re-queue that asked for them has already been written, so this pass
    // sees the row. Requests that arrive later stay for the rerun.
    // Removed from the queue only once the rows were read: a failing read
    // must not swallow a request whose budget is already spent (T164 review
    // L1).
    final heard = {for (final e in _heard.entries) e.key: Set.of(e.value)};
    final through = {for (final e in _through.entries) e.key: Set.of(e.value)};
    final flushMessages = Set.of(_flushMessages);
    final cuts = _cuts;
    await _messages.requeueStaleSent(olderThan: staleSentThreshold);
    final rows = <Message>[];
    for (final row in await _messages.getUnsettledMessages()) {
      // Before anything is noted or counted for it.
      if (row.type == MessageType.reaction && await _carried(row) == null) {
        continue;
      }
      rows.add(row);
    }
    // Without a connection all of this stays for the pass which has one.
    if (_connected) {
      _taken(_heard, heard);
      _taken(_through, through);
      _flushMessages.removeAll(flushMessages);
    }

    final conversations = <String, List<Message>>{};
    for (final row in rows) {
      (conversations[row.conversationId] ??= []).add(row);
    }
    // Per conversation: the members over the bound who got their free message.
    final spent = <String, Set<String>>{};
    for (final entry in conversations.entries) {
      if (_disposed) return;
      await _passConversation(
        entry.key,
        entry.value,
        heard: heard[entry.key],
        through: through[entry.key],
        probeNow: ignoreBackoff,
        spent: spent[entry.key] = {},
        forced: {
          for (final row in entry.value)
            if (flushMessages.contains((entry.key, row.messageId))) row.id,
        },
      );
    }
    // A pass the connection was lost in keeps what set it off, except a sign
    // whose free message is used.
    if (!_connected || cuts != _cuts) {
      for (final e in heard.entries) {
        final used = spent[e.key] ?? const {};
        final left = used.isEmpty
            ? e.value
            : e.value.where((m) => m != null && !used.contains(m)).toSet();
        if (left.isNotEmpty) (_heard[e.key] ??= {}).addAll(left);
      }
      for (final e in through.entries) {
        (_through[e.key] ??= {}).addAll(e.value);
      }
    }
  }

  static void _taken(
    Map<String, Set<String?>> queue,
    Map<String, Set<String?>> taken,
  ) {
    for (final e in taken.entries) {
      queue[e.key]?.removeAll(e.value);
      if (queue[e.key]?.isEmpty ?? false) queue.remove(e.key);
    }
  }

  Future<void> _passConversation(
    String conversationId,
    List<Message> rows, {
    required Set<String?>? heard,
    required Set<String?>? through,
    required bool probeNow,
    required Set<int> forced,
    required Set<String> spent,
  }) async {
    final now = _messages.now();
    // Removed from the group or left: nothing is sent there. The removal
    // may still lose, so the message waits as long as that can happen.
    final group = await _groups.getGroup(conversationId);
    if (group?.isOut ?? false) {
      for (final msg in rows) {
        if (msg.status == MessageStatus.pending &&
            now.difference(msg.timestamp) > removalCanLose) {
          await _messages.markFinal(msg.id, 0);
          _forget(conversationId, msg.messageId);
        }
      }
      return;
    }
    // Messages written before recipients were noted get them now, so that
    // whoever joins from here on is not among them.
    if (group != null) {
      final noted = await _groups.notedMessages(
        conversationId: conversationId,
        ownMemberId: group.myMemberId,
      );
      for (final msg in rows) {
        final id = await _messageId(msg);
        if (noted.contains(id)) continue;
        await _noteRecipients(
          group,
          msg.id,
          id,
          msg.timestamp,
          waiting: msg.status == MessageStatus.pending,
        );
      }
    }
    final chain = await _chain(conversationId, group);
    final bound = await _messages.resendBound(conversationId, chain);
    // Rows only members over the bound still miss, up to the first other one:
    // that one is the probe.
    final held = <int>{};
    if (_connected && group != null && chain.any(bound.isOver)) {
      final waiting =
          [
            for (final m in rows)
              if (m.status == MessageStatus.pending &&
                  !resend.isNew(m) &&
                  now.difference(m.timestamp) <= resend.resendPeriod)
                m,
          ]..sort((a, b) {
            final byTime = a.timestamp.compareTo(b.timestamp);
            return byTime != 0 ? byTime : a.id.compareTo(b.id);
          });
      for (final msg in waiting) {
        final missing = await _groups.unconfirmedMembers(
          conversationId: conversationId,
          messageId: await _messageId(msg),
          ownMemberId: group.myMemberId,
        );
        if (missing.all.isEmpty || !missing.all.every(bound.isOver)) break;
        held.add(msg.id);
      }
    }
    final plan = resend.planResend(
      rows,
      now,
      heard: heard != null,
      through: through != null,
      probeNow: probeNow,
      forced: forced,
      held: held,
    );
    for (final msg in plan.expired) {
      await _messages.giveUp(msg.id);
      _forget(conversationId, msg.messageId);
    }
    if (!_connected) return;
    // The members a sign came from; null stands for all.
    final only = {...?heard, ...?through};
    final onlyMembers = only.isEmpty || only.contains(null)
        ? null
        : only.nonNulls.toSet();

    final queue = [...plan.send, ...plan.routedProbes];
    final probes = {for (final m in plan.routedProbes) m.id};
    final done = <int>{};
    var probeSent = false;
    var failed = false;
    // Over the bound a sign of life lets one message go.
    var oneFree = heard != null;
    final released = heard == null
        ? const <String>{}
        : group == null
        ? const {''}
        : heard.nonNulls.toSet();
    // What the user writes during a long run goes before the rest of it.
    Future<void> sendNew() async {
      for (final msg in await _messages.getNewMessages(conversationId)) {
        if (_disposed || !_connected || _asked.contains(msg.id)) continue;
        if (!done.add(msg.id)) continue;
        final result = await _send(
          msg,
          group,
          bound: bound,
          oneFree: false,
          released: const {},
          onlyMembers: null,
          forced: true,
        );
        if (result == _Outcome.failed) failed = true;
      }
    }

    for (final msg in queue) {
      if (_disposed || !_connected) break;
      final isNew = resend.isNew(msg) && !_asked.contains(msg.id);
      // At the bound without a sign: nothing to read for a whole backlog.
      if (!isNew &&
          group == null &&
          !oneFree &&
          !_asked.contains(msg.id) &&
          !forced.contains(msg.id) &&
          bound.isOver('')) {
        continue;
      }
      if (!isNew) await sendNew();
      if (done.contains(msg.id)) continue;
      if (failed && !isNew) continue;
      if (probes.contains(msg.id) && probeSent) continue;
      final result = await _send(
        msg,
        group,
        bound: bound,
        oneFree: oneFree,
        released: released,
        onlyMembers: onlyMembers,
        forced: forced.contains(msg.id),
        onLimited: (over) {
          oneFree = false;
          spent.addAll(over);
        },
      );
      if (result == null) continue;
      done.add(msg.id);
      if (probes.contains(msg.id)) probeSent = true;
      // A message too large says nothing about the others.
      if (result == _Outcome.failed) failed = true;
    }
  }

  /// The id of [msg], given to it now if an earlier version has not.
  Future<String> _messageId(Message msg) async {
    final known = msg.messageId;
    if (known != null && known.isNotEmpty) return known;
    final id = _newMessageId();
    await _messages.setNetworkMessageId(msg.id, id);
    return (await _messages.getMessage(msg.id))?.messageId ?? id;
  }

  /// Sends [planned] if there is something to do and the bound allows it;
  /// null if nothing was tried.
  Future<_Outcome?> _send(
    Message planned,
    GroupChannelRow? group, {
    required resend.ResendBound bound,
    required bool oneFree,
    required Set<String> released,
    required Set<String>? onlyMembers,
    required bool forced,
    void Function(Iterable<String> over)? onLimited,
  }) async {
    // Set before the row is read; passes never overlap.
    _sending = planned.id;
    try {
      return await _sendRow(
        planned,
        group,
        bound: bound,
        oneFree: oneFree,
        released: released,
        onlyMembers: onlyMembers,
        forced: forced,
        onLimited: onLimited,
      );
    } finally {
      _sending = null;
    }
  }

  Future<_Outcome?> _sendRow(
    Message planned,
    GroupChannelRow? group, {
    required resend.ResendBound bound,
    required bool oneFree,
    required Set<String> released,
    required Set<String>? onlyMembers,
    required bool forced,
    void Function(Iterable<String> over)? onLimited,
  }) async {
    // Without a key nothing can be encrypted.
    if (group != null && group.keyEpoch == 0) return null;
    // T164 review L3: the snapshot may be seconds old by now (an earlier
    // attempt of this pass blocked on the network) — an ACK that confirmed
    // the row meanwhile means there is nothing left to send.
    var current = await _messages.getMessage(planned.id);
    if (current == null || current.status != planned.status) return null;
    ReactionRow? reaction;
    if (current.type == MessageType.reaction) {
      reaction = await _carried(current);
      if (reaction == null) return null;
    }
    final conversationId = current.conversationId;
    final asked = _asked.contains(current.id);
    final isNew = resend.isNew(current) && !asked;
    if (!isNew && bound.ended) return null;
    final messageId = await _messageId(current);
    final fresh = forced && _fresh.contains((conversationId, messageId));
    // "Send again" goes past the bound, up to the hard stop.
    final limited = !isNew && !asked && !fresh;
    bool stopped(String member) =>
        !isNew &&
        !fresh &&
        bound.isStopped(member) &&
        !(oneFree && released.contains(member));
    if (group == null && stopped('')) return null;
    current = current.copyWith(messageId: drift.Value(messageId));

    final chain = await _chain(conversationId, group);
    Set<String>? members;
    var completes = true;
    if (group != null) {
      final unconfirmed = await _groups.unconfirmedMembers(
        conversationId: conversationId,
        messageId: messageId,
        ownMemberId: group.myMemberId,
      );
      // Those with a copy in their mailbox are asked again only about a
      // `routed` message, after the mailbox period.
      var targets = current.status == MessageStatus.routed
          ? unconfirmed.all.difference(unconfirmed.notDeposited)
          : unconfirmed.all;
      if (targets.isEmpty) {
        // Confirmed by all who are to get it, or none of them is there any
        // more. A group no member of which is known yet waits.
        if (current.status == MessageStatus.pending &&
            unconfirmed.all.isEmpty &&
            chain.isNotEmpty) {
          final recipients = await _groups.recipients(
            conversationId: conversationId,
            messageId: messageId,
            ownMemberId: group.myMemberId,
          );
          if (recipients.isEmpty) {
            await _messages.markFinal(current.id, 0);
          } else {
            // The last one missing is gone: no mailbox took anything now.
            await _messages.markRoutedByNetworkId(
              conversationId,
              messageId,
              timed: false,
            );
          }
        }
        return null;
      }
      if (!isNew && !forced && onlyMembers != null) {
        targets = targets.intersection(onlyMembers);
      }
      // Whom the network took a copy for is left out for a while.
      final sentTo = _sentTo[(conversationId, messageId)] ?? const {};
      final now = _messages.now();
      final recent = {
        for (final e in sentTo.entries)
          if (!forced &&
              !e.value.$1.isAfter(now) &&
              now.difference(e.value.$1) <
                  resend.backoffFor(resend.longBackoffFrom - 1 + e.value.$2))
            e.key,
      };
      targets = targets.difference(recent);
      targets = targets.where((m) => !stopped(m)).toSet();
      // A member over the bound does not hold back the others.
      final over = limited && !oneFree
          ? targets.where(bound.isOver).toSet()
          : const <String>{};
      targets = targets.difference(over);
      if (targets.isEmpty) return null;
      members = targets;
      completes = unconfirmed.notDeposited.every(
        (m) => targets.contains(m) || recent.contains(m),
      );
    }
    if (limited && !oneFree && (members ?? chain).any(bound.isOver)) {
      return null;
    }
    // Without a place it stays as it is: not tried, nothing counted.
    if (current.type == MessageType.picture &&
        !(await _pictures?.claim(
              current,
              _messages.now(),
              full: _noPlace[conversationId],
              onFull: () => _noPlace[conversationId] = current!.id,
            ) ??
            true)) {
      return null;
    }
    if (limited) {
      // A run under the bound has used its sign of life as well.
      onLimited?.call((members ?? chain).where(bound.isOver));
    }
    // A routed message keeps its status; one given up earlier waits again.
    if (current.status == MessageStatus.routed) {
      await _messages.markRoutedRetry(current.id);
    } else if (current.status == MessageStatus.failed) {
      await _messages.updateMessageStatus(current.id, MessageStatus.pending);
    }
    if (isNew && group == null) _fresh.add((conversationId, messageId));
    final result = await _attempt(
      current,
      chain: chain,
      counts: !isNew,
      members: members,
      completes: completes,
      reaction: reaction,
    );
    if (!isNew) bound.count();
    _asked.remove(current.id);
    return result;
  }

  /// Drops the T164 bookkeeping of a message that is done.
  void _forget(String conversationId, String? messageIdHex) {
    if (messageIdHex == null || messageIdHex.isEmpty) return;
    _immediateAckRetries.remove((conversationId, messageIdHex));
    _fresh.remove((conversationId, messageIdHex));
    _sentTo.remove((conversationId, messageIdHex));
  }

  /// Kicks a pass without waiting for it: the callers sit in
  /// `MessageSyncService`'s persistence chain, which must not block on a
  /// network send. [settled] is how a test waits for it.
  void _kick() {
    unawaited(
      runPass().catchError(
        (Object e) => debugPrint('OutboxService: targeted pass failed: $e'),
      ),
    );
  }

  /// The partner of [conversationId] is there — in a group the member
  /// [memberId]: everything waiting for them goes out now, oldest first.
  ///
  /// Only what is new may count (a message not yet stored, a first
  /// confirmation, a changed mailbox): a re-sent copy of something known
  /// would let two apps wake each other for ever.
  void onSignOfLife(String conversationId, {String? memberId}) {
    if (_disposed) return;
    (_heard[conversationId] ??= {}).add(memberId);
    _kick();
  }

  /// A new message of the partner, in a group of [memberId].
  Future<void> onMessageFrom(String conversationId, {String? memberId}) async {
    final group = await _groups.getGroup(conversationId);
    if (group == null) {
      await _messages.noteHeard(conversationId, '');
    } else if (memberId != null) {
      await _messages.noteHeard(conversationId, memberId);
    }
    onSignOfLife(conversationId, memberId: memberId);
  }

  /// The counterpart's mailbox set changed (first learned via rendezvous, or
  /// moved via in-band `oh_update`). The client emits this only when the set
  /// actually changes, so it cannot drive a loop by itself.
  Future<void> onCounterpartOhUpdate(CounterpartOhUpdate update) async {
    if (update.descriptors.isEmpty) return;
    onSignOfLife(update.channelId);
    await _messages.noteHeard(update.channelId, '');
  }

  /// Re-queues a sent message after negative routing feedback and — while
  /// its [maxImmediateAckRetries] budget lasts — attempts it right away over
  /// fresh hops (T164). Without budget the normal backoff from now applies,
  /// as before T164. 1:1 messages only.
  Future<void> _requeueAfterNegativeAck(RoutingAckUpdate update) async {
    final requeued = await _messages.requeueSentByNetworkId(
      update.channelId,
      update.messageIdHex,
    );
    if (requeued == null) return;
    final key = (update.channelId, update.messageIdHex);
    final granted = _immediateAckRetries[key] ?? 0;
    if (granted >= maxImmediateAckRetries) {
      debugPrint(
        'OutboxService: immediate re-send budget used up for '
        '${update.messageIdHex} — normal backoff',
      );
      return;
    }
    _immediateAckRetries[key] = granted + 1;
    if (_disposed) return;
    _flushMessages.add(key);
    _kick();
  }

  /// ONE delivery attempt for [msg], plus the ONE policy for what each
  /// failure means. Every branch either moves the message on in the
  /// lifecycle or records a retry attempt — nothing is left in limbo.
  ///
  /// [members] limits a group send. [completes] is false when members that
  /// have no copy yet are left out, so the row stays as it is. With [counts]
  /// the try counts towards the bound of the chat, whose members are [chain].
  Future<_Outcome> _attempt(
    Message msg, {
    required List<String> chain,
    required bool counts,
    Set<String>? members,
    bool completes = true,
    ReactionRow? reaction,
  }) async {
    final attemptNo = msg.retryCount + 1;
    DeliveryFailure? failure;
    var unreached = 0;
    final sentTo = <String>{...?members};
    // Counted before the try: it may encrypt and never return.
    if (counts) await _messages.noteResend(msg.conversationId, chain);
    Future<void> takeBack() async {
      if (counts) await _messages.takeBackResend(msg.conversationId, chain);
    }

    try {
      // The stable network message id of the row makes re-sends deduplicate
      // at the receiver.
      await _client.sendMessage(
        msg.conversationId,
        reaction == null
            ? messageBodyOf(msg, picture: await _pictures?.referenceOf(msg))
            : MessageBody(
                text: '',
                reaction: Reaction(
                  target: reaction.targetId,
                  kind: ReactionKind.values[reaction.kind],
                ),
              ),
        messageId: msg.messageId,
        // The row of a reaction has only seconds.
        sentAtMs: reaction?.sentAtMs ?? msg.timestamp.millisecondsSinceEpoch,
        onlyMemberIds: members,
      );
      if (msg.status != MessageStatus.routed) {
        // Without all who miss it the message stays, its turn used.
        completes
            ? await _messages.markSent(msg.id)
            : await _messages.markRetryAttempt(msg.id);
      }
    } on GroupSendException catch (e) {
      // MS08: some members were not reached — normal backoff.
      sentTo.removeAll(e.failedMemberIds);
      await _messages.markRetryAttempt(msg.id);
      failure = DeliveryFailure.groupPartial;
      unreached = e.failedMemberIds.length;
    } on GroupNotRegisteredException {
      // Thrown before the chain moves.
      await _messages.markRetryAttempt(msg.id);
      failure = DeliveryFailure.transport;
      // The client says this of any id it holds nothing of; only a group's
      // try is taken back.
      if (await _groups.isGroup(msg.conversationId)) await takeBack();
      sentTo.clear();
    } on UnknownCounterpartException catch (e) {
      // The counterpart's OH is still unknown — normal backoff; the message
      // becomes sendable once it is (see redpanda_light_client.dart sendMessage /
      // REDPANDAJ-2DR).
      debugPrint(
        'OutboxService: message ${msg.id} deferred, counterpart mailbox '
        'unknown for channel ${e.channelId}',
      );
      await _messages.markRetryAttempt(msg.id);
      failure = DeliveryFailure.unknownCounterpart;
      // Thrown before the chain moves.
      await takeBack();
      sentTo.clear();
    } on DepositException catch (e) {
      sentTo.clear();
      // MS02b: why the deposit was not made.
      if (e.isBadRequest) {
        // Item exceeds the per-item size limit (64 KiB) — re-sending the
        // same payload can never succeed.
        await _messages.markFinal(msg.id, resend.tooLargeCount);
        _forget(msg.conversationId, msg.messageId);
        failure = DeliveryFailure.tooLarge;
      } else {
        // e.g. no route could be built — normal backoff, routing may recover.
        await _messages.markRetryAttempt(msg.id);
        failure = DeliveryFailure.depositRejected;
      }
    } catch (_) {
      sentTo.clear();
      // It may have been encrypted, also when the connection went meanwhile.
      await _messages.markRetryAttempt(msg.id);
      failure = DeliveryFailure.transport;
    }
    if (sentTo.isNotEmpty &&
        failure != DeliveryFailure.tooLarge &&
        // Not for a row replaced meanwhile.
        await _messages.getMessage(msg.id) != null) {
      final record = _sentTo[(msg.conversationId, msg.messageId!)] ??= {};
      for (final member in sentTo) {
        record[member] = (_messages.now(), (record[member]?.$2 ?? 0) + 1);
      }
    }
    _report(msg, attemptNo, failure, unreachedMembers: unreached);
    return switch (failure) {
      null => _Outcome.sent,
      DeliveryFailure.tooLarge => _Outcome.tooLarge,
      _ => _Outcome.failed,
    };
  }

  void _report(
    Message msg,
    int attempt,
    DeliveryFailure? failure, {
    int unreachedMembers = 0,
  }) {
    // A reaction is not reported: nobody waits for it.
    if (_attemptController.isClosed || msg.type == MessageType.reaction) return;
    _attemptController.add(
      DeliveryAttempt(
        messageRowId: msg.id,
        conversationId: msg.conversationId,
        attempt: attempt,
        failure: failure,
        unreachedMembers: unreachedMembers,
      ),
    );
  }

  /// Applies routing-layer delivery feedback (MS06): an R-ACK confirms the
  /// message reached the recipient's OH mailbox (`routed`); HANDLE_EXPIRED,
  /// REJECTED, an unknown status or a timeout re-queue the message and
  /// (T164) re-send it at once over fresh hops — the node scorer already
  /// penalized the old ones on timeout — within [maxImmediateAckRetries];
  /// MAILBOX_FULL re-queues with the normal backoff and, for a 1:1 message,
  /// is reported through [attempts]. The immediate re-send applies to 1:1
  /// messages only; group messages always take the backoff.
  ///
  /// T112: called from `MessageSyncService`'s persistence chain, which owns
  /// the subscription — but the transition itself belongs here, with the
  /// rest of the delivery lifecycle.
  Future<void> onRoutingAck(RoutingAckUpdate update) async {
    // MS08 (Decision 13): group deliveries ack per member — aggregate to
    // `routed` only once every other member's mailbox confirmed.
    final memberIdHex = update.memberIdHex;
    if (memberIdHex != null) {
      // Nothing is stored or re-queued for a group that was left.
      final group = await _groups.getGroup(update.channelId);
      if (group == null) return;
      if (update.timedOut || update.status != RoutingAck.statusStored) {
        _sentTo[(update.channelId, update.messageIdHex)]?.remove(memberIdHex);
        // T164 deliberately stops at 1:1: a group fan-out gets one R-ACK per
        // member, so feedback for an earlier attempt can meet a later one,
        // and the R-ACK does not say which attempt it describes. Telling
        // them apart needs the send time from the client (review round 2);
        // until then a group message keeps the pre-T164 behaviour — re-queue
        // with the normal backoff.
        await _messages.requeueSentByNetworkId(
          update.channelId,
          update.messageIdHex,
        );
        return;
      }
      final first =
          await _messages.isUnconfirmed(
            update.channelId,
            update.messageIdHex,
          ) &&
          (await _groups.unconfirmedMembers(
            conversationId: update.channelId,
            messageId: update.messageIdHex,
            ownMemberId: group.myMemberId,
          )).notDeposited.contains(memberIdHex);
      await _markReceipt(update.channelId, update.messageIdHex, memberIdHex);
      if (first) _onStored(update.channelId, memberIdHex);
      final complete = await _groups.allMembersConfirmed(
        conversationId: update.channelId,
        messageId: update.messageIdHex,
        ownMemberId: group.myMemberId,
        delivered: false,
      );
      // A repeated confirmation tells nothing new, so it gives no time.
      if (complete) {
        await _messages.markRoutedByNetworkId(
          update.channelId,
          update.messageIdHex,
          timed: first,
        );
      }
      return;
    }

    if (update.timedOut) {
      // T164: a timeout is treated like a negative R-ACK. 90 s of silence
      // already exceed the early backoff steps; the hops were scored down,
      // so the re-send takes a fresh route; and if only the R-ACK was lost,
      // the duplicate costs one deposit — the receiver drops it by message
      // id. On the testnet a timeout has so far always meant a lost message.
      debugPrint(
        'OutboxService: no R-ACK for ${update.messageIdHex} — '
        're-queueing for fresh hops',
      );
      await _requeueAfterNegativeAck(update);
      return;
    }
    switch (update.status) {
      case RoutingAck.statusStored:
        _forget(update.channelId, update.messageIdHex);
        if (await _messages.markRoutedByNetworkId(
          update.channelId,
          update.messageIdHex,
        )) {
          await MessageWayRepository(_messages.database).requeueIfAbandoned(
            update.channelId,
            update.messageIdHex,
            now: _messages.now(),
          );
          _onStored(update.channelId, null);
        }
        break;
      case RoutingAck.statusMailboxFull:
        // Reject-new (MS02b): retrying immediately cannot succeed; the
        // normal backoff applies via the re-queue.
        debugPrint(
          'OutboxService: recipient mailbox full for ${update.messageIdHex}',
        );
        final sent = await _messages.requeueSentByNetworkId(
          update.channelId,
          update.messageIdHex,
        );
        // Only when this R-ACK re-queued the message (not a late or repeated
        // one). The R-ACK carries no attempt number: it is taken from the
        // row's current backoff step.
        if (sent != null) {
          _report(sent, sent.retryCount + 1, DeliveryFailure.mailboxFull);
        }
        break;
      case RoutingAck.statusHandleExpired:
      case RoutingAck.statusRejected:
      default:
        debugPrint(
          'OutboxService: deposit failed for ${update.messageIdHex} '
          '(status ${update.status})',
        );
        // T164: re-send now over fresh hops (bounded by
        // maxImmediateAckRetries) instead of after the backoff window.
        await _requeueAfterNegativeAck(update);
        break;
    }
  }

  /// A message reached a mailbox: what else waits for it follows.
  void _onStored(String conversationId, String? memberId) {
    if (_disposed) return;
    (_through[conversationId] ??= {}).add(memberId);
    _kick();
  }

  /// Applies an application-layer delivery confirmation (Channel-ACK, MS06).
  ///
  /// True for the first confirmation of an own message of a 1:1 chat.
  Future<bool> onChannelAck(ChannelAckUpdate update) async {
    // Only a first confirmation is a sign of life: a second copy of a
    // message is confirmed again.
    // MS08 (Decision 13): group acks aggregate per member — `delivered`
    // only once ALL other members confirmed. Acks are broadcast, so this
    // also fires for messages we merely received; those rows are excluded
    // by markDeliveredByNetworkId (status `received`).
    final memberIdHex = update.memberIdHex;
    // A repeated confirmation of a member gives no time.
    var timed = true;
    if (memberIdHex != null) {
      final group = await _groups.getGroup(update.channelId);
      if (group == null) return false;
      await _messages.noteHeard(update.channelId, memberIdHex);
      if (await _messages.isOwnMessage(update.channelId, update.messageIdHex)) {
        await _messages.noteConfirmed(update.channelId, memberIdHex);
      }
      final first =
          await _messages.isUnconfirmed(
            update.channelId,
            update.messageIdHex,
          ) &&
          (await _groups.unconfirmedMembers(
            conversationId: update.channelId,
            messageId: update.messageIdHex,
            ownMemberId: group.myMemberId,
          )).all.contains(memberIdHex);
      await _markReceipt(
        update.channelId,
        update.messageIdHex,
        memberIdHex,
        delivered: true,
      );
      if (first) onSignOfLife(update.channelId, memberId: memberIdHex);
      timed = first;
      final complete = await _groups.allMembersConfirmed(
        conversationId: update.channelId,
        messageId: update.messageIdHex,
        ownMemberId: group.myMemberId,
        delivered: true,
      );
      if (!complete) return false;
    }
    // T164: a delivered 1:1 message is done. (Group messages carry no
    // budget; review round 1 H1 was about resetting it on ONE member's ack.)
    _forget(update.channelId, update.messageIdHex);
    if (memberIdHex == null) {
      await _messages.noteConfirmed(update.channelId, '');
    }
    final first =
        memberIdHex == null &&
        await _messages.isUnconfirmed(update.channelId, update.messageIdHex);
    await _messages.markDeliveredByNetworkId(
      update.channelId,
      update.messageIdHex,
      timed: timed,
    );
    if (first) {
      await _messages.noteHeard(update.channelId, '');
      onSignOfLife(update.channelId);
    }
    return first;
  }
}

enum _Outcome { sent, failed, tooLarge }

final outboxServiceProvider = Provider<OutboxService>((ref) {
  final outbox = OutboxService(
    ref.watch(messageRepositoryProvider),
    ref.watch(redPandaClientProvider),
    ref.watch(groupRepositoryProvider),
    pictures: PictureRepository(ref.watch(dbProvider)),
  );
  // The timer, the connection subscription and the attempt stream outlive
  // nothing: when the scope goes, so do they.
  ref.onDispose(() => unawaited(outbox.dispose()));
  return outbox;
});
