import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/domain/message_direction.dart';
import 'package:redpanda/domain/message_lifecycle.dart';
import 'package:redpanda/domain/message_way.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

/// How long the ways of a message are kept.
const Duration messageWaysKept = Duration(days: 30);

/// Data access for [MessageWays]: over which ways the own 1:1 messages went.
/// On this device only.
class MessageWayRepository {
  final AppDatabase _db;

  MessageWayRepository(this._db);

  DateTime? _purged;

  /// Stores the ways of an attempt, if its message is an own text or photo of
  /// a 1:1 chat.
  Future<void> storeAttempt(MessageWaysUpdate update) =>
      _db.transaction(() async {
        final message = await _message(update.channelId, update.messageIdHex);
        final contact = await (_db.select(
          _db.channels,
        )..where((t) => t.conversationId.equals(update.channelId))).get();
        if (message == null ||
            contact.isEmpty ||
            message.direction != MessageDirection.outgoing ||
            (message.type != MessageType.text &&
                message.type != MessageType.picture)) {
          return;
        }
        for (final way in update.ways) {
          await _db
              .into(_db.messageWays)
              .insert(
                MessageWaysCompanion.insert(
                  conversationId: update.channelId,
                  messageId: update.messageIdHex,
                  attemptId: update.attemptId,
                  way: way.index,
                  handedOverAt: update.handedOverAtMs,
                  entryId: Value(way.entryId),
                  stationIds: way.stationIds.join(','),
                  mailboxId: way.mailboxId,
                  hostId: Value(way.hostId),
                  endsAtHost: Value(way.endsAtHost),
                  asksReceipt: way.asksReceipt,
                  viaReplyPath: way.viaReplyPath,
                ),
                mode: InsertMode.insertOrIgnore,
              );
        }
      });

  /// Changes nothing if the attempt is not stored.
  Future<void> storeResult(MessageWayResult result) async {
    await (_db.update(_db.messageWays)..where(
          (t) =>
              t.conversationId.equals(result.channelId) &
              t.messageId.equals(result.messageIdHex) &
              t.attemptId.equals(result.attemptId) &
              t.way.equals(result.index),
        ))
        .write(
          MessageWaysCompanion(
            status: Value(result.status),
            serverTimeMs: Value(result.serverTimeMs),
            answeredAt: Value(result.atMs),
          ),
        );
  }

  /// Queues again, as new, the `routed` messages which were stored only in
  /// mailboxes the contact no longer names: nobody will fetch them there.
  Future<void> requeueAbandoned(
    String conversationId,
    Set<String> mailboxIds,
  ) => _db.transaction(() async {
    final stored =
        await (_db.select(_db.messageWays)..where(
              (t) =>
                  t.conversationId.equals(conversationId) &
                  t.status.equals(RoutingAck.statusStored),
            ))
            .get();
    final abandoned = {for (final r in stored) r.messageId}.difference({
      for (final r in stored)
        if (mailboxIds.contains(r.mailboxId)) r.messageId,
    });
    if (abandoned.isEmpty) return;
    await (_db.update(_db.messages)..where(
          (t) =>
              t.conversationId.equals(conversationId) &
              t.messageId.isIn(abandoned) &
              t.status.equals(MessageStatus.routed) &
              t.readAt.isNull(),
        ))
        .write(
          const MessagesCompanion(
            status: Value(MessageStatus.pending),
            retryCount: Value(0),
            lastRetryAt: Value(null),
            routedAt: Value(null),
          ),
        );
  });

  Future<Message?> _message(String conversationId, String messageId) =>
      (_db.select(_db.messages)..where(
            (t) =>
                t.conversationId.equals(conversationId) &
                t.messageId.equals(messageId),
          ))
          .getSingleOrNull();

  SimpleSelectStatement<$MessageWaysTable, MessageWayRow> _rows(
    String conversationId,
    String messageId,
  ) => _db.select(_db.messageWays)
    ..where(
      (t) =>
          t.conversationId.equals(conversationId) &
          t.messageId.equals(messageId),
    )
    ..orderBy([(t) => OrderingTerm.asc(t.id)]);

  /// The shown attempt of a message; null if none is known.
  Stream<MessageAttempt?> watch(String conversationId, String messageId) =>
      _rows(conversationId, messageId).watch().map(_shown);

  /// The newest attempt with a way which reports "stored", else the newest.
  static String _shownId(List<MessageWayRow> rows) => rows
      .lastWhere(
        (r) => r.status == RoutingAck.statusStored,
        orElse: () => rows.last,
      )
      .attemptId;

  static MessageAttempt? _shown(List<MessageWayRow> rows) {
    if (rows.isEmpty) return null;
    final id = _shownId(rows);
    final shown = rows.where((r) => r.attemptId == id).toList()
      ..sort((a, b) => a.way.compareTo(b.way));
    return MessageAttempt(
      handedOverAtMs: shown.first.handedOverAt,
      ways: [
        for (final row in shown)
          AttemptWay(
            way: MessageWay(
              index: row.way,
              entryId: row.entryId,
              stationIds: row.stationIds.isEmpty
                  ? const []
                  : row.stationIds.split(','),
              mailboxId: row.mailboxId,
              hostId: row.hostId,
              endsAtHost: row.endsAtHost,
              asksReceipt: row.asksReceipt,
              viaReplyPath: row.viaReplyPath,
            ),
            status: row.status,
            serverTimeMs: row.serverTimeMs,
            answeredAtMs: row.answeredAt,
            pickedUpAtMs: row.pickedUpAt,
            pickedUpBounded: row.pickedUpBounded,
            severalAttempts: rows.any(
              (r) => r.attemptId != id && r.mailboxId == row.mailboxId,
            ),
          ),
      ],
    );
  }

  /// Once the message is delivered, drops the attempts which are neither shown
  /// nor went to the mailbox it was picked up from.
  Future<void> dropOldAttempts(String conversationId, String messageId) =>
      _db.transaction(() async {
        final message = await _message(conversationId, messageId);
        if (message?.status != MessageStatus.delivered) return;
        final rows = await _rows(conversationId, messageId).get();
        if (rows.isEmpty) return;
        final picked = {
          for (final r in rows)
            if (r.pickedUpAt != null) r.mailboxId,
        };
        final kept = {
          _shownId(rows),
          for (final r in rows)
            if (picked.contains(r.mailboxId)) r.attemptId,
        };
        await (_db.delete(_db.messageWays)..where(
              (t) =>
                  t.conversationId.equals(conversationId) &
                  t.messageId.equals(messageId) &
                  t.attemptId.isNotIn(kept),
            ))
            .go();
      });

  /// Drops what is older than [messageWaysKept]; at most once a day, so it can
  /// be called often.
  Future<void> purgeIfDue(DateTime now) async {
    final last = _purged;
    if (last != null && now.difference(last).abs() < const Duration(days: 1)) {
      return;
    }
    _purged = now;
    try {
      final oldest = now.subtract(messageWaysKept).millisecondsSinceEpoch;
      await (_db.delete(
        _db.messageWays,
      )..where((t) => t.handedOverAt.isSmallerThanValue(oldest))).go();
    } catch (e) {
      _purged = last;
      debugPrint('MessageWayRepository: not purged (${e.runtimeType})');
    }
  }
}

final messageWayRepositoryProvider = Provider<MessageWayRepository>(
  (ref) => MessageWayRepository(ref.watch(dbProvider)),
);
