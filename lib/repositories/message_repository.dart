import 'dart:math';

import 'package:drift/drift.dart' as drift;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/domain/message_direction.dart';
import 'package:redpanda/domain/message_lifecycle.dart';
import 'package:redpanda/domain/resend_plan.dart';
import 'package:redpanda/repositories/sign_repository.dart' show ReadState;
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

// T112: the status constants and the lifecycle rule live in the domain file
// now; re-exported here so the ~20 existing `MessageStatus` importers keep
// working and the state machine is available wherever a status is written.
export 'package:redpanda/domain/message_lifecycle.dart'
    show MessageStatus, MessageLifecycle;

// T114: direction is a property of the message, not something the UI derives
// from the former sender id/status. Re-exported here for the same reason as the status.
export 'package:redpanda/domain/message_direction.dart' show MessageDirection;

/// The body a stored row holds.
MessageBody messageBodyOf(Message row, {PictureReference? picture}) =>
    MessageBody(text: row.content, picture: picture, replyTo: row.replyTo);

/// The columns a body is stored in.
({int type, String content, String? replyTo}) _bodyColumns(MessageBody body) =>
    (
      type: body.picture == null ? MessageType.text : MessageType.picture,
      content: body.text,
      replyTo: switch (body.replyTo) {
        final id? when Reaction.isMessageId(id) => id,
        _ => null,
      },
    );

/// Data access for chat messages: pending-send queries, retry bookkeeping
/// and deduplicated inserts of fetched messages.
class MessageRepository {
  final AppDatabase _db;

  /// The clock of every time this repository stamps; tests set it.
  final DateTime Function() now;

  MessageRepository(this._db, {DateTime Function()? now})
    : now = now ?? DateTime.now;

  /// Inserts a locally composed outgoing message with status pending.
  /// Returns the database row id.
  ///
  /// Returns 0, storing nothing, for a removed chat.
  Future<int> insertOutgoing({
    required String conversationId,
    required MessageBody body,
    String? messageId,
  }) {
    final columns = _bodyColumns(body);
    return _db.transaction(() async {
      if (await _isRemoved(conversationId)) return 0;
      return _db
          .into(_db.messages)
          .insert(
            MessagesCompanion.insert(
              conversationId: conversationId,
              content: columns.content,
              timestamp: now(),
              status: MessageStatus.pending,
              type: columns.type,
              direction: const drift.Value(MessageDirection.outgoing),
              messageId: drift.Value(messageId),
              replyTo: drift.Value(columns.replyTo),
            ),
          );
    });
  }

  AppDatabase get database => _db;

  Future<T> transaction<T>(Future<T> Function() action) =>
      _db.transaction(action);

  /// Whether [conversationId] is a 1:1 chat which is there.
  Future<bool> hasChannel(String conversationId) async =>
      await (_db.select(_db.channels)
            ..where((c) => c.conversationId.equals(conversationId)))
          .getSingleOrNull() !=
      null;

  /// The rows which carry an own reaction to [targetId].
  Future<List<Message>> carriers(String conversationId, String targetId) =>
      (_db.select(_db.messages)..where(
            (t) =>
                t.conversationId.equals(conversationId) &
                t.type.equals(MessageType.reaction) &
                t.replyTo.equals(targetId),
          ))
          .get();

  /// Queues the row which sends the own reaction [reactionId] to [targetId];
  /// what it says stays in [Reactions].
  Future<int> insertCarrier({
    required String conversationId,
    required String targetId,
    required String reactionId,
    required int retryCount,
  }) => _db
      .into(_db.messages)
      .insert(
        MessagesCompanion.insert(
          conversationId: conversationId,
          content: '',
          timestamp: now(),
          status: MessageStatus.pending,
          type: MessageType.reaction,
          direction: const drift.Value(MessageDirection.outgoing),
          messageId: drift.Value(reactionId),
          replyTo: drift.Value(targetId),
          retryCount: drift.Value(retryCount),
        ),
      );

  /// Removes [row] with its receipts.
  Future<void> deleteWithReceipts(Message row) => _db.transaction(() async {
    await (_db.delete(_db.messages)..where((t) => t.id.equals(row.id))).go();
    await (_db.delete(_db.messageWays)..where(
          (t) =>
              t.conversationId.equals(row.conversationId) &
              t.messageId.equals(row.messageId ?? ''),
        ))
        .go();
    await (_db.delete(_db.messageReceipts)..where(
          (t) =>
              t.conversationId.equals(row.conversationId) &
              t.messageId.equals(row.messageId ?? ''),
        ))
        .go();
  });

  /// Chats this device removed in this run of the app.
  final Set<String> _removed = {};

  void noteRemoved(String conversationId) => _removed.add(conversationId);

  /// Removed and not added again.
  Future<bool> _isRemoved(String conversationId) async =>
      _removed.contains(conversationId) &&
      await (_db.select(_db.channels)
                ..where((c) => c.conversationId.equals(conversationId)))
              .getSingleOrNull() ==
          null;

  /// Inserts a fetched message unless one with the same sender [messageId]
  /// already exists **in the same [conversationId]**. Returns true if the
  /// message was stored.
  ///
  /// Dedup is scoped per conversation: the sender chooses the 16-byte
  /// message_id, which is only unique within a channel. An empty [messageId]
  /// is treated as never-seen and always inserted, so a malformed item (one
  /// whose decrypted message id is empty) can never black-hole the channel by
  /// matching every later message.
  ///
  /// Check and insert run in a transaction so concurrent handlers cannot
  /// race past the exists-check and misreport an ignored insert as new.
  Future<bool> insertIncomingIfNew({
    required String messageId,
    required String conversationId,
    required MessageBody body,
    required DateTime timestamp,
    String? senderMemberId,
    DateTime? arrivedAt,
  }) {
    // Pictures are 1:1 only.
    final columns = _bodyColumns(
      senderMemberId == null
          ? body
          : MessageBody(text: body.text, replyTo: body.replyTo),
    );
    return _db.transaction(() async {
      if (messageId.isNotEmpty) {
        final exists = await messageExists(
          messageId,
          conversationId: conversationId,
        );
        if (exists) return false;
      }

      await _db
          .into(_db.messages)
          .insert(
            MessagesCompanion.insert(
              conversationId: conversationId,
              content: columns.content,
              timestamp: timestamp,
              status: MessageStatus.received,
              type: columns.type,
              direction: const drift.Value(MessageDirection.incoming),
              replyTo: drift.Value(columns.replyTo),
              // Store NULL (not empty string) for empty ids so the unique
              // index never groups malformed items together.
              messageId: drift.Value(messageId.isEmpty ? null : messageId),
              // MS08: authenticated sender attribution for group messages;
              // null means the 1:1 counterpart (T143, see Messages).
              senderMemberId: drift.Value(senderMemberId),
              arrivedAt: drift.Value(arrivedAt ?? now()),
            ),
            mode: drift.InsertMode.insertOrIgnore,
          );
      return true;
    });
  }

  /// True if a message with the given sender [messageId] already exists in
  /// [conversationId]. An empty [messageId] is never considered to exist.
  Future<bool> messageExists(String messageId, {String? conversationId}) async {
    if (messageId.isEmpty) return false;
    final row =
        await (_db.select(_db.messages)
              ..where(
                (t) => conversationId == null
                    ? t.messageId.equals(messageId)
                    : t.messageId.equals(messageId) &
                          t.conversationId.equals(conversationId),
              )
              ..limit(1))
            .getSingleOrNull();
    return row != null;
  }

  /// The row with `Messages.id` [id], or null.
  Future<Message?> getMessage(int id) {
    return (_db.select(
      _db.messages,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
  }

  /// The message of [conversationId] with the network id [messageId], or null.
  Future<Message?> getByNetworkId(String conversationId, String messageId) =>
      (_db.select(_db.messages)..where(
            (t) =>
                t.conversationId.equals(conversationId) &
                t.messageId.equals(messageId),
          ))
          .getSingleOrNull();

  /// All messages still waiting to be sent (status pending).
  Future<List<Message>> getPendingMessages() {
    return (_db.select(
      _db.messages,
    )..where((t) => t.status.equals(MessageStatus.pending))).get();
  }

  /// Persists the stable network-level message id assigned to an outgoing
  /// message on its first send attempt, so retries reuse the same id (the
  /// receiver deduplicates on it). No-op if already set, to keep the id stable.
  Future<void> setNetworkMessageId(int id, String messageId) async {
    await (_db.update(_db.messages)
          ..where((t) => t.id.equals(id) & t.messageId.isNull()))
        .write(MessagesCompanion(messageId: drift.Value(messageId)));
  }

  /// Moves message [id] to [status], if [MessageLifecycle] allows it.
  ///
  /// T112: the ONE place a message's status changes by row id. It reads the
  /// current status, checks the transition against the state machine and
  /// writes with the SQL guard derived from the very same table — an
  /// illegal transition is logged and skipped instead of silently
  /// downgrading a message (a Channel-ACK landing between a successful
  /// deposit and `markSent` used to turn `delivered` back into `sent`).
  ///
  /// Returns true if the row was written.
  Future<bool> updateMessageStatus(
    int id,
    int status, {
    drift.Value<DateTime?> lastRetryAt = const drift.Value.absent(),
    drift.Value<int> retryCount = const drift.Value.absent(),
  }) async {
    final msg = await (_db.select(
      _db.messages,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    if (msg == null) return false;
    if (!MessageLifecycle.check(msg.status, status, 'message $id')) {
      return false;
    }
    final written =
        await (_db.update(_db.messages)..where(
              // Second line of defence: the row may have moved on between
              // the read above and this write (the persistence chain and a
              // send pass run concurrently). Same rule, same table.
              (t) =>
                  t.id.equals(id) &
                  t.status.isIn(MessageLifecycle.sourcesOf(status)),
            ))
            .write(
              MessagesCompanion(
                status: drift.Value(status),
                lastRetryAt: lastRetryAt,
                retryCount: retryCount,
              ),
            );
    return written > 0;
  }

  /// Fails a message for good; [retryCount] says why (see [tooLargeCount]).
  Future<void> markFinal(int id, int retryCount) async {
    await updateMessageStatus(
      id,
      MessageStatus.failed,
      retryCount: drift.Value(retryCount),
    );
  }

  /// Gives up a message that waited too long. Its count stays at least
  /// [longBackoffFrom], so it is taken up again should the clock have been
  /// wrong.
  Future<void> giveUp(int id) async {
    final msg = await getMessage(id);
    if (msg == null || msg.status != MessageStatus.pending) return;
    await markFinal(id, max(msg.retryCount, longBackoffFrom));
  }

  /// Notes a new try of a `routed` message; the status stays.
  Future<void> markRoutedRetry(int id) async {
    await _db.customUpdate(
      'UPDATE messages SET retry_count = retry_count + 1 WHERE id = ? '
      'AND status = ?',
      variables: [
        drift.Variable<int>(id),
        const drift.Variable<int>(MessageStatus.routed),
      ],
      updates: {_db.messages},
    );
    await (_db.update(_db.messages)..where(
          (t) => t.id.equals(id) & t.status.equals(MessageStatus.routed),
        ))
        .write(MessagesCompanion(lastRetryAt: drift.Value(now())));
  }

  /// Whether the outgoing message with [messageIdHex] still waits for the
  /// partner's confirmation.
  Future<bool> isUnconfirmed(String conversationId, String messageIdHex) async {
    final rows =
        await (_db.select(_db.messages)..where(
              (t) =>
                  t.conversationId.equals(conversationId) &
                  t.messageId.equals(messageIdHex) &
                  t.status.isIn([
                    MessageStatus.pending,
                    MessageStatus.sent,
                    MessageStatus.routed,
                    MessageStatus.failed,
                  ]),
            ))
            .get();
    return rows.isNotEmpty;
  }

  /// Marks a message written while there was nobody to send it to: `sent`
  /// without a time, which is never re-queued.
  Future<void> markSentToNobody(int id) async {
    await updateMessageStatus(
      id,
      MessageStatus.sent,
      lastRetryAt: const drift.Value(null),
    );
  }

  /// Every own message the outbox may still have to do something with:
  /// what waits or is on its way, and what may be sent again by its age.
  Future<List<Message>> getUnsettledMessages() {
    final cutoff = now().subtract(resendPeriod + const Duration(days: 1));
    return (_db.select(_db.messages)..where(
          (t) =>
              t.direction.equals(MessageDirection.outgoing) &
              (t.status.equals(MessageStatus.pending) |
                  (t.status.equals(MessageStatus.sent) &
                      t.lastRetryAt.isNotNull()) |
                  (t.status.isIn([MessageStatus.routed, MessageStatus.failed]) &
                      t.timestamp.isBiggerThanValue(cutoff))),
        ))
        .get();
  }

  /// Messages of [conversationId] never tried, oldest first.
  Future<List<Message>> getNewMessages(String conversationId) {
    return (_db.select(_db.messages)
          ..where(
            (t) =>
                t.conversationId.equals(conversationId) &
                t.direction.equals(MessageDirection.outgoing) &
                t.status.equals(MessageStatus.pending) &
                t.retryCount.equals(0) &
                t.lastRetryAt.isNull(),
          )
          ..orderBy([(t) => drift.OrderingTerm.asc(t.id)]))
        .get();
  }

  /// Whether [messageIdHex] is an own message of [conversationId].
  Future<bool> isOwnMessage(String conversationId, String messageIdHex) async {
    final rows =
        await (_db.select(_db.messages)
              ..where(
                (t) =>
                    t.conversationId.equals(conversationId) &
                    t.messageId.equals(messageIdHex) &
                    t.direction.equals(MessageDirection.outgoing),
              )
              ..limit(1))
            .get();
    return rows.isNotEmpty;
  }

  // What bounds the resends of a chat is kept in [ChainCounters]. The member
  // of a 1:1 chat is ''.

  Future<List<ChainCounterRow>> _counters(String conversationId) => (_db.select(
    _db.chainCounters,
  )..where((t) => t.conversationId.equals(conversationId))).get();

  /// Changes the rows there are of [conversationId], of [members] if given,
  /// which count [atLeast] resends.
  Future<void> _updateCounters(
    String conversationId,
    drift.Insertable<ChainCounterRow> change, {
    Iterable<String>? members,
    int atLeast = 0,
  }) {
    final update = _db.update(_db.chainCounters)
      ..where((t) => t.conversationId.equals(conversationId))
      ..where((t) => t.resends.isBiggerOrEqualValue(atLeast));
    if (members != null) update.where((t) => t.memberId.isIn(members));
    return update.write(change);
  }

  /// How far the resends of a chat with [members] have gone. Members not
  /// heard from in the last [resendPeriod] do not limit the chain, unless
  /// none was.
  Future<ResendBound> resendBound(
    String conversationId,
    Iterable<String> members,
  ) async {
    final rows = await _counters(conversationId);
    final since = now().subtract(resendPeriod).millisecondsSinceEpoch;
    final alive = {
      for (final r in rows)
        if ((r.heardAt ?? 0) > since) r.memberId,
    };
    return ResendBound(members, members.where(alive.contains), {
      for (final r in rows) r.memberId: r.resends,
    });
  }

  /// One more such encryption; it moves the chain for all of [members].
  Future<void> noteResend(String conversationId, Iterable<String> members) {
    return _db.transaction(() async {
      if (await _isRemoved(conversationId)) return;
      for (final member in members) {
        await _db
            .into(_db.chainCounters)
            .insert(
              ChainCountersCompanion.insert(
                conversationId: conversationId,
                memberId: member,
                resends: const drift.Value(1),
              ),
              onConflict: drift.DoUpdate(
                (old) => ChainCountersCompanion.custom(
                  resends: old.resends + const drift.Constant(1),
                ),
              ),
            );
      }
    });
  }

  /// Takes back a [noteResend] for a try which encrypted nothing.
  Future<void> takeBackResend(String conversationId, Iterable<String> members) {
    return _db.transaction(() async {
      if (await _isRemoved(conversationId)) return;
      await _updateCounters(
        conversationId,
        ChainCountersCompanion.custom(
          resends: _db.chainCounters.resends - const drift.Constant(1),
        ),
        members: members,
        atLeast: 1,
      );
    });
  }

  /// How many such encryptions are counted for [memberId].
  Future<int> resendCount(String conversationId, String memberId) async {
    for (final row in await _counters(conversationId)) {
      if (row.memberId == memberId) return row.resends;
    }
    return 0;
  }

  /// [memberId] got the encryption counted as number [upTo]: only what came
  /// after it may still be missing. A count below [upTo] started anew since
  /// and stays.
  Future<void> confirmResends(
    String conversationId,
    String memberId,
    int upTo,
  ) {
    return _db.transaction(() async {
      if (upTo <= 0 || await _isRemoved(conversationId)) return;
      await _updateCounters(
        conversationId,
        ChainCountersCompanion.custom(
          resends: _db.chainCounters.resends - drift.Constant(upTo),
        ),
        members: [memberId],
        atLeast: upTo,
      );
    });
  }

  /// Whether one of [members] was heard from after [time].
  Future<bool> heardSince(
    String conversationId,
    Iterable<String> members,
    DateTime time,
  ) async {
    final since = time.millisecondsSinceEpoch;
    return (await _counters(
      conversationId,
    )).any((r) => (r.heardAt ?? 0) > since && members.contains(r.memberId));
  }

  /// [memberId] confirmed an own message: what they miss starts anew.
  Future<void> noteConfirmed(String conversationId, String memberId) =>
      _updateCounters(
        conversationId,
        const ChainCountersCompanion(resends: drift.Value(0)),
        members: [memberId],
      );

  /// The own chain of the group starts anew: nothing is missed on it.
  Future<void> clearResends(String conversationId) => _updateCounters(
    conversationId,
    const ChainCountersCompanion(resends: drift.Value(0)),
  );

  /// Told whenever a 1:1 contact was heard from.
  void Function(String conversationId)? onHeard;

  /// [memberId] is alive.
  Future<void> noteHeard(String conversationId, String memberId) async {
    await _db.transaction(() async {
      if (await _isRemoved(conversationId)) return;
      final at = drift.Value(now().millisecondsSinceEpoch);
      await _db
          .into(_db.chainCounters)
          .insert(
            ChainCountersCompanion.insert(
              conversationId: conversationId,
              memberId: memberId,
              heardAt: at,
            ),
            onConflict: drift.DoUpdate(
              (_) => ChainCountersCompanion(heardAt: at),
            ),
          );
    });
    if (memberId.isEmpty) onHeard?.call(conversationId);
  }

  /// Marks a message `sent` and stamps [Messages.lastRetryAt] with the
  /// current time (TD002/T51): [requeueStaleSent] uses that stamp as "since
  /// when has this been sitting in `sent`" — without it, a message that
  /// succeeded on its very first attempt would have a null `lastRetryAt` and
  /// never qualify for the staleness sweep. Use this instead of
  /// [updateMessageStatus] for every sent-transition.
  Future<void> markSent(int id) async {
    await updateMessageStatus(
      id,
      MessageStatus.sent,
      lastRetryAt: drift.Value(now()),
    );
  }

  /// Puts the own messages of [conversationId] which were handed to the
  /// network and not confirmed back to new, to be sent again at once: the
  /// contact may no longer be able to read them. The one exception to
  /// [MessageLifecycle].
  Future<void> requeueUnconfirmed(String conversationId) async {
    await (_db.update(_db.messages)..where(
          (t) =>
              t.conversationId.equals(conversationId) &
              t.direction.equals(MessageDirection.outgoing) &
              (t.status.equals(MessageStatus.routed) |
                  (t.status.equals(MessageStatus.sent) &
                      t.lastRetryAt.isNotNull())),
        ))
        .write(
          const MessagesCompanion(
            status: drift.Value(MessageStatus.pending),
            retryCount: drift.Value(0),
            lastRetryAt: drift.Value(null),
            routedAt: drift.Value(null),
          ),
        );
  }

  /// Safety net (TD002/T51): re-queues messages that have sat in `sent` for
  /// longer than [olderThan] for a fresh send attempt.
  ///
  /// Delivery feedback for a sent message normally comes from the R-ACK
  /// timeout path (MessageSyncService.handleRoutingAckUpdate via
  /// RedPandaLightClient's in-memory AckTagStore, ~90s) — but a send that
  /// got no ack tag at all (no own OH mailbox yet at send time, or an
  /// oversized payload — see RedPandaLightClient._buildReturnPath) produces
  /// no timeout event and no ack, ever. Without this sweep such a message
  /// stays `sent` for the rest of the running session; only the next app
  /// restart's [requeueStuckSent] would catch it. [olderThan] must stay well
  /// above the R-ACK timeout so a normally tag-tracked send always gets its
  /// own timeout requeue first — this only catches what falls through that
  /// net.
  ///
  /// Increments `retryCount` like [requeueSentByNetworkId] does, so a
  /// permanently ack-less send (e.g. a channel whose partner never has an
  /// OH) does not get resent every 3 minutes forever without backoff — once
  /// `retryCount` climbs, [OutboxService.backoffFor] pushes it out past the
  /// sweep's own cadence.
  ///
  /// Deliberately does **not** touch `lastRetryAt`: the field stays at its
  /// old (>= [olderThan] ago) value, so [OutboxService.isDue] sees a stale
  /// timestamp against the *new*, higher `retryCount` — a message with a
  /// low retryCount is still due immediately (same-pass resend, the
  /// intended fast heal), while one whose retryCount already climbed into
  /// the backoff tail waits out that window before the pending pass picks
  /// it up again, same as a normal failed-attempt backoff.
  ///
  /// Returns the number of re-queued messages.
  Future<int> requeueStaleSent({
    Duration olderThan = const Duration(minutes: 3),
  }) async {
    final cutoff = now().subtract(olderThan);
    final stale =
        await (_db.select(_db.messages)..where(
              (t) =>
                  t.status.equals(MessageStatus.sent) &
                  t.lastRetryAt.isSmallerOrEqualValue(cutoff),
            ))
            .get();
    if (stale.isEmpty) return 0;

    var requeued = 0;
    await _db.transaction(() async {
      for (final msg in stale) {
        // T112: still `sent` at write time — an ACK that landed between the
        // select above and this write must not be pulled back to pending.
        requeued +=
            await (_db.update(_db.messages)..where(
                  (t) =>
                      t.id.equals(msg.id) & t.status.equals(MessageStatus.sent),
                ))
                .write(
                  MessagesCompanion(
                    status: const drift.Value(MessageStatus.pending),
                    retryCount: drift.Value(msg.retryCount + 1),
                  ),
                );
      }
    });
    return requeued;
  }

  /// MS06: marks the outgoing message with network id [messageIdHex] in
  /// [conversationId] as routed (R-ACK received). Only upgrades — a message
  /// already delivered (or failed after the ack raced the last retry) keeps
  /// its later status; failed is upgraded too, because the R-ACK proves the
  /// message reached the mailbox after all.
  ///
  /// T112: the `where` list is [MessageLifecycle.sourcesOf], not a
  /// hand-written set — the "only upgrades" rule is stated once.
  ///
  /// Returns true if the message was not `routed` before and is now.
  /// [timed] false leaves the time open: nothing was learnt just now. So
  /// does a read message: that it arrived is older news.
  Future<bool> markRoutedByNetworkId(
    String conversationId,
    String messageIdHex, {
    bool timed = true,
  }) async {
    final written =
        await (_db.update(_db.messages)..where(
              (t) =>
                  t.conversationId.equals(conversationId) &
                  t.messageId.equals(messageIdHex) &
                  t.status.equals(MessageStatus.routed).not() &
                  t.status.isIn(
                    MessageLifecycle.sourcesOf(MessageStatus.routed),
                  ),
            ))
            .write(
              MessagesCompanion.custom(
                status: const drift.Constant(MessageStatus.routed),
                routedAt: timed
                    ? drift.CaseWhenExpression<DateTime>(
                        cases: [
                          drift.CaseWhen(
                            _db.messages.readAt.isNull(),
                            then: drift.Variable<DateTime>(now()),
                          ),
                        ],
                        orElse: _db.messages.routedAt,
                      )
                    : null,
              ),
            );
    return written > 0;
  }

  /// MS06: marks the outgoing message as delivered (Channel-ACK received).
  /// Delivered is terminal evidence the partner has the message, so every
  /// earlier state — including failed — is upgraded (T112: again straight
  /// from [MessageLifecycle.sourcesOf]; incoming rows are excluded because
  /// `received` is not part of the outgoing lifecycle).
  ///
  /// Reading proves delivery: where the contact's read is known, the time is
  /// that one. [timed] false leaves it open, as for [markRoutedByNetworkId].
  Future<void> markDeliveredByNetworkId(
    String conversationId,
    String messageIdHex, {
    bool timed = true,
  }) async {
    await (_db.update(_db.messages)..where(
          (t) =>
              t.conversationId.equals(conversationId) &
              t.messageId.equals(messageIdHex) &
              t.status.equals(MessageStatus.delivered).not() &
              t.status.isIn(
                MessageLifecycle.sourcesOf(MessageStatus.delivered),
              ),
        ))
        .write(
          MessagesCompanion.custom(
            status: const drift.Constant(MessageStatus.delivered),
            deliveredAt: timed
                ? drift.coalesce([
                    _db.messages.readAt,
                    drift.Variable<DateTime>(now()),
                  ])
                : null,
          ),
        );
  }

  /// The contact has all of a picture: from now its message counts as
  /// delivered, and as read if that was said before.
  Future<void> restampPicture(
    String conversationId,
    String messageIdHex,
  ) async {
    Future<void> stamp(
      drift.Expression<bool> Function($MessagesTable) state,
      MessagesCompanion time,
    ) =>
        (_db.update(_db.messages)..where(
              (t) =>
                  t.conversationId.equals(conversationId) &
                  t.messageId.equals(messageIdHex) &
                  t.direction.equals(MessageDirection.outgoing) &
                  state(t),
            ))
            .write(time);
    final at = drift.Value(now());
    await stamp(
      (t) => t.status.equals(MessageStatus.delivered),
      MessagesCompanion(deliveredAt: at),
    );
    await stamp(
      (t) => t.readState.equals(ReadState.readByContact),
      MessagesCompanion(readAt: at),
    );
  }

  /// MS06: re-queues a sent message whose R-ACK timed out (or whose ack
  /// reported HANDLE_EXPIRED) for a retry over fresh hops. Increments
  /// retryCount and stamps lastRetryAt so the normal backoff applies (T164:
  /// unless the outbox re-sends at once, which it decides, not this write);
  /// touches only messages still in `sent` — a late Channel-ACK or R-ACK
  /// must not resurrect an already confirmed message.
  ///
  /// T112: that `sent` guard is deliberately NARROWER than what
  /// [MessageLifecycle] permits into `pending`. The state machine says which
  /// transitions are legal at all; "only a message we are still waiting for
  /// feedback on may be re-queued" is a precondition of this operation.
  ///
  /// Returns the row as it was while `sent` if it was re-queued (T164: the
  /// outbox grants an immediate re-send only then), else null.
  Future<Message?> requeueSentByNetworkId(
    String conversationId,
    String messageIdHex,
  ) async {
    final msg =
        await (_db.select(_db.messages)
              ..where(
                (t) =>
                    t.conversationId.equals(conversationId) &
                    t.messageId.equals(messageIdHex) &
                    t.status.equals(MessageStatus.sent),
              )
              ..limit(1))
            .getSingleOrNull();
    if (msg == null) return null;

    // T112: re-check `sent` in the write, not only in the select above — an
    // ACK arriving in between must not be downgraded to pending.
    final written =
        await (_db.update(_db.messages)..where(
              (t) => t.id.equals(msg.id) & t.status.equals(MessageStatus.sent),
            ))
            .write(
              MessagesCompanion(
                status: const drift.Value(MessageStatus.pending),
                retryCount: drift.Value(msg.retryCount + 1),
                lastRetryAt: drift.Value(now()),
              ),
            );
    return written > 0 ? msg : null;
  }

  /// Puts a message back into the send queue for an immediate attempt,
  /// clearing the retry bookkeeping. Used by the "send again" action on
  /// failed/stuck messages — the user explicitly asked, so the backoff
  /// window starts over.
  ///
  /// Returns false when the message moved on in the meantime and must NOT be
  /// re-queued: the UI decides whether to retry from a snapshot (the details
  /// sheet), so an ACK can land between rendering the button and the tap.
  /// Before T112 this was an unconditional write and would have re-sent a
  /// message the recipient already had.
  Future<bool> resetForImmediateRetry(int id) {
    return updateMessageStatus(
      id,
      MessageStatus.pending,
      retryCount: const drift.Value(0),
      lastRetryAt: const drift.Value(null),
    );
  }

  /// Re-queues every message stuck in `sent` for a fresh send attempt.
  ///
  /// Ack tags live only in memory (AckTagStore), so after an app restart a
  /// message that was handed to the network but not yet R-ACKed can never be
  /// confirmed or timed out — it would stay `sent` forever. Called once per
  /// process by [OutboxService.recoverAfterRestart]; the re-send reuses the
  /// stable network message id, so receivers that already got the message
  /// deduplicate it. retryCount and lastRetryAt are kept so the normal
  /// backoff continues instead of restarting. A row without `lastRetryAt` was
  /// never handed over (a group message with no other member) and stays.
  /// Returns the number of re-queued messages.
  Future<int> requeueStuckSent() {
    return (_db.update(_db.messages)..where(
          (t) =>
              t.status.equals(MessageStatus.sent) & t.lastRetryAt.isNotNull(),
        ))
        .write(
          const MessagesCompanion(status: drift.Value(MessageStatus.pending)),
        );
  }

  /// The messages of one chat, newest first.
  Stream<List<Message>> watchConversation(String conversationId) =>
      (_db.select(_db.messages)
            ..where(
              (t) =>
                  t.conversationId.equals(conversationId) &
                  t.type.isIn(MessageType.inChat),
            )
            ..orderBy([
              (t) => drift.OrderingTerm.desc(t.timestamp),
              // Times are stored in seconds; several lines can share one.
              (t) => drift.OrderingTerm.desc(t.id),
            ]))
          .watch();

  /// Records a failed send attempt: increments retryCount and stamps
  /// lastRetryAt so the backoff window starts now.
  ///
  /// T112: touches only a row that is still `pending`. The bookkeeping does
  /// not change the status, but a message the recipient acknowledged while
  /// this attempt was in flight is done — stamping a new backoff window on
  /// a `routed`/`delivered` row would contradict "delivered is terminal"
  /// even though the status column itself stays put.
  Future<void> markRetryAttempt(int id) async {
    final msg = await (_db.select(
      _db.messages,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    if (msg == null) return;

    await (_db.update(_db.messages)..where(
          (t) => t.id.equals(id) & t.status.equals(MessageStatus.pending),
        ))
        .write(
          MessagesCompanion(
            retryCount: drift.Value(msg.retryCount + 1),
            lastRetryAt: drift.Value(now()),
          ),
        );
  }
}

final messageRepositoryProvider = Provider<MessageRepository>((ref) {
  return MessageRepository(ref.watch(dbProvider));
});

final messagesStreamProvider = StreamProvider.family<List<Message>, String>(
  (ref, conversationId) =>
      ref.watch(messageRepositoryProvider).watchConversation(conversationId),
);
