import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

/// `Reactions.memberId` of the own reaction; the contact of a 1:1 chat is ''.
const String ownReactor = 'me';

/// How many reactions of one person to messages which are not there are kept
/// per chat, and for how long.
const int unknownTargetBound = 64;
const Duration unknownTargetKept = Duration(days: 30);

/// The reactions to one message.
class MessageReactions {
  /// How many gave each kind, in the order of [ReactionKind].
  final Map<ReactionKind, int> counts;

  /// The own one, null if there is none.
  final ReactionKind? own;

  const MessageReactions(this.counts, this.own);
}

/// Data access for [Reactions]: the newest reaction of each person to each
/// message, by (`sentAtMs`, `reactionId`).
class ReactionRepository {
  final AppDatabase _db;

  ReactionRepository(this._db);

  Future<ReactionRow?> find(
    String conversationId,
    String targetId,
    String memberId,
  ) =>
      (_db.select(_db.reactions)..where(
            (t) =>
                t.conversationId.equals(conversationId) &
                t.targetId.equals(targetId) &
                t.memberId.equals(memberId),
          ))
          .getSingleOrNull();

  /// The own reaction with the id [reactionId], null once it was replaced.
  Future<ReactionRow?> own(String conversationId, String reactionId) =>
      (_db.select(_db.reactions)..where(
            (t) =>
                t.conversationId.equals(conversationId) &
                t.memberId.equals(ownReactor) &
                t.reactionId.equals(reactionId),
          ))
          .getSingleOrNull();

  Future<void> write(ReactionRow row) =>
      _db.into(_db.reactions).insertOnConflictUpdate(row);

  /// Stores what [row] says if it is newer than what is known of that person;
  /// false if nothing was done. With [targetKnown] false the message is not
  /// there (yet): then at most [unknownTargetBound] of the person are kept,
  /// the oldest giving way, and none longer than [unknownTargetKept].
  Future<bool> storeIncoming(ReactionRow row, {required bool targetKnown}) {
    return _db.transaction(() async {
      if (!targetKnown) await _lapse(row.conversationId, row.arrivedAt);
      final known = await find(row.conversationId, row.targetId, row.memberId);
      if (known != null) {
        if (!_older(known, row)) return false;
      } else if (!targetKnown) {
        final waiting =
            await (_db.select(_db.reactions)
                  ..where(
                    (t) =>
                        t.conversationId.equals(row.conversationId) &
                        t.memberId.equals(row.memberId) &
                        _targetMissing(t),
                  )
                  ..orderBy([
                    (t) => OrderingTerm.asc(t.sentAtMs),
                    (t) => OrderingTerm.asc(t.reactionId),
                  ]))
                .get();
        if (waiting.length >= unknownTargetBound) {
          final oldest = waiting.first;
          if (!_older(oldest, row)) return false;
          await _db.delete(_db.reactions).delete(oldest);
        }
      }
      await write(row);
      return true;
    });
  }

  static bool _older(ReactionRow a, ReactionRow b) =>
      a.sentAtMs < b.sentAtMs ||
      (a.sentAtMs == b.sentAtMs && a.reactionId.compareTo(b.reactionId) < 0);

  Expression<bool> _targetMissing($ReactionsTable t) => notExistsQuery(
    _db.select(_db.messages)..where(
      (m) =>
          m.conversationId.equalsExp(t.conversationId) &
          m.messageId.equalsExp(t.targetId),
    ),
  );

  /// Drops those for unknown messages which are too old. A time ahead of the
  /// clock counts as [now].
  Future<void> _lapse(String conversationId, DateTime now) async {
    await (_db.update(_db.reactions)..where(
          (t) =>
              t.conversationId.equals(conversationId) &
              t.arrivedAt.isBiggerThanValue(now),
        ))
        .write(ReactionsCompanion(arrivedAt: Value(now)));
    await (_db.delete(_db.reactions)..where(
          (t) =>
              t.conversationId.equals(conversationId) &
              t.arrivedAt.isSmallerThanValue(now.subtract(unknownTargetKept)) &
              _targetMissing(t),
        ))
        .go();
  }

  /// Per message id of the chat what is said to it.
  Stream<Map<String, MessageReactions>> watch(String conversationId) =>
      (_db.select(_db.reactions)..where(
            (t) =>
                t.conversationId.equals(conversationId) &
                t.kind.isBiggerThanValue(ReactionKind.none.index),
          ))
          .watch()
          .map(_byTarget);

  static Map<String, MessageReactions> _byTarget(List<ReactionRow> rows) {
    final targets = <String, List<ReactionRow>>{};
    for (final row in rows) {
      (targets[row.targetId] ??= []).add(row);
    }
    return {
      for (final MapEntry(key: target, value: rows) in targets.entries)
        target: MessageReactions(
          {
            for (final kind in ReactionKind.values)
              if (rows.any((r) => r.kind == kind.index))
                kind: rows.where((r) => r.kind == kind.index).length,
          },
          rows
              .where((r) => r.memberId == ownReactor)
              .map((r) => ReactionKind.values[r.kind])
              .firstOrNull,
        ),
    };
  }
}

final reactionRepositoryProvider = Provider<ReactionRepository>(
  (ref) => ReactionRepository(ref.watch(dbProvider)),
);

final reactionsProvider =
    StreamProvider.family<Map<String, MessageReactions>, String>(
      (ref, conversationId) =>
          ref.watch(reactionRepositoryProvider).watch(conversationId),
    );
