import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/domain/message_direction.dart';
import 'package:redpanda/domain/message_lifecycle.dart';
import 'package:redpanda/domain/message_way.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

/// How long the ways of a message are kept.
const Duration messageWaysKept = Duration(days: 30);

typedef MemberReceipt = ({String memberId, bool inMailbox, bool delivered});

/// Data access for [MessageWays]: over which ways the own 1:1 messages went.
/// Not sent to anybody; part of the iPhone backup like the chats.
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

  /// The row of one message, for the sheet which stays open.
  Stream<Message?> watchMessage(int id) => (_db.select(
    _db.messages,
  )..where((t) => t.id.equals(id))).watchSingleOrNull();

  /// The shown attempt of a message; null if none is known.
  Stream<MessageAttempt?> watch(String conversationId, String messageId) =>
      _rows(conversationId, messageId).watch().map(_shown);

  /// The mailboxes the message was picked up from.
  static Set<String> _pickedUp(List<MessageWayRow> rows) => {
    for (final r in rows)
      if (r.pickedUpAt != null) r.mailboxId,
  };

  /// Of the attempts which went to the mailbox of the pick-up, if one is
  /// known, else of all: the newest with a way which reports "stored", else
  /// the newest.
  static String _shownId(List<MessageWayRow> rows) {
    final picked = _pickedUp(rows);
    final of = picked.isEmpty
        ? rows
        : rows.where((r) => picked.contains(r.mailboxId)).toList();
    return of
        .lastWhere(
          (r) => r.status == RoutingAck.statusStored,
          orElse: () => of.last,
        )
        .attemptId;
  }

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
            handedOverAtMs: row.handedOverAt,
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

  /// How far an own group message got with each member who is to get it, in
  /// the order of the member list; empty for a 1:1 chat.
  Stream<List<MemberReceipt>> watchMembers(String groupId, String messageId) =>
      (_db.select(_db.messageReceipts)..where(
            (t) =>
                t.conversationId.equals(groupId) &
                t.messageId.equals(messageId),
          ))
          .watch()
          .asyncMap((rows) async {
            final groups = GroupRepository(_db);
            final group = await groups.getGroup(groupId);
            if (group == null) return const [];
            final recipients = await groups.recipients(
              conversationId: groupId,
              messageId: messageId,
              ownMemberId: group.myMemberId,
            );
            final byMember = {for (final r in rows) r.memberId: r};
            return [
              for (final member in await groups.getMembers(groupId))
                if (recipients.contains(member.memberId))
                  (
                    memberId: member.memberId,
                    inMailbox: byMember[member.memberId]?.routed ?? false,
                    delivered: byMember[member.memberId]?.delivered ?? false,
                  ),
            ];
          });

  /// Once the message is delivered, drops the attempts which are neither shown
  /// nor went to the mailbox it was picked up from.
  Future<void> dropOldAttempts(String conversationId, String messageId) =>
      _db.transaction(() async {
        final message = await _message(conversationId, messageId);
        if (message?.status != MessageStatus.delivered) return;
        final rows = await _rows(conversationId, messageId).get();
        if (rows.isEmpty) return;
        final picked = _pickedUp(rows);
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

  /// Drops the ways of the messages whose newest attempt is older than
  /// [messageWaysKept]; at most once a day, so it can be called often.
  Future<void> purgeIfDue(DateTime now) async {
    final last = _purged;
    if (last != null && now.difference(last).abs() < const Duration(days: 1)) {
      return;
    }
    _purged = now;
    try {
      final oldest = now.subtract(messageWaysKept).millisecondsSinceEpoch;
      await _db.customUpdate(
        'DELETE FROM message_ways WHERE NOT EXISTS (SELECT 1 '
        'FROM message_ways n '
        'WHERE n.conversation_id = message_ways.conversation_id '
        'AND n.message_id = message_ways.message_id '
        'AND n.handed_over_at >= ?)',
        variables: [Variable.withInt(oldest)],
        updates: {_db.messageWays},
        updateKind: UpdateKind.delete,
      );
    } catch (e) {
      _purged = last;
      debugPrint('MessageWayRepository: not purged (${e.runtimeType})');
    }
  }
}

final messageWayRepositoryProvider = Provider<MessageWayRepository>(
  (ref) => MessageWayRepository(ref.watch(dbProvider)),
);
