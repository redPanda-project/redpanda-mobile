import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/message_direction.dart';
import 'package:redpanda/domain/message_lifecycle.dart';

/// `Messages.readState`, see there.
abstract final class ReadState {
  static const int toReport = 1;
  static const int reported = 2;
  static const int never = 3;
  static const int readByContact = 1;
}

/// The part of `ContactSigns.memory`.
class SignMemory {
  /// The message id of the newest sign of the contact (hex).
  String? seen;

  /// The contact's own time of its newest "here".
  int here = 0;

  /// The own signs since the last proof, oldest first: message id and the row
  /// ids of the read messages it carried.
  List<(String, List<int>)> sent = [];

  SignMemory();

  factory SignMemory.parse(String? json) {
    final memory = SignMemory();
    if (json == null) return memory;
    try {
      final map = jsonDecode(json) as Map<String, dynamic>;
      memory
        ..seen = map['s'] as String?
        ..here = map['h'] as int? ?? 0
        ..sent = [
          for (final entry in map['o'] as List? ?? const [])
            (entry[0] as String, List<int>.from(entry[1] as List)),
        ];
    } catch (_) {
      // Unreadable: as if there was none.
    }
    return memory;
  }

  String toJson() => jsonEncode({
    's': ?seen,
    if (here != 0) 'h': here,
    if (sent.isNotEmpty)
      'o': [
        for (final (id, rows) in sent) [id, rows],
      ],
  });

  Set<int> get carried => {for (final (_, rows) in sent) ...rows};
}

/// The rows behind the signs. Every method which reads and then writes belongs
/// into a transaction of the caller.
class SignRepository {
  SignRepository(this._db);

  final AppDatabase _db;

  Future<T> transaction<T>(Future<T> Function() action) =>
      _db.transaction(action);

  Future<bool> isContact(String id) async =>
      await (_db.select(
        _db.channels,
      )..where((t) => t.conversationId.equals(id))).getSingleOrNull() !=
      null;

  Future<ContactSignRow?> row(String id) => (_db.select(
    _db.contactSigns,
  )..where((t) => t.conversationId.equals(id))).getSingleOrNull();

  Future<List<ContactSignRow>> rows() => _db.select(_db.contactSigns).get();

  /// Writes the columns of [values], making the row if there is none.
  Future<void> write(String id, ContactSignsCompanion values) => _db
      .into(_db.contactSigns)
      .insert(
        values.copyWith(conversationId: Value(id)),
        onConflict: DoUpdate((_) => values),
      );

  /// The contact was heard from: nothing of ours is unanswered.
  Future<void> heard(String id) =>
      (_db.update(_db.contactSigns)..where(
            (t) =>
                t.conversationId.equals(id) & t.unanswered.isBiggerThanValue(0),
          ))
          .write(const ContactSignsCompanion(unanswered: Value(0)));

  /// Whether a message or a confirmation of the contact ever came.
  Future<bool> hasHeardFrom(String id) async =>
      await (_db.select(_db.messages)
            ..where(
              (t) =>
                  t.conversationId.equals(id) &
                  (t.direction.equals(MessageDirection.incoming) |
                      t.status.equals(MessageStatus.delivered)),
            )
            ..limit(1))
          .getSingleOrNull() !=
      null;

  /// Sets [state] on the incoming messages [messageIds] which have none and
  /// returns how many that were.
  Future<int> markSeen(String id, Iterable<String> messageIds, int state) =>
      (_db.update(_db.messages)..where(
            (t) =>
                t.conversationId.equals(id) &
                t.messageId.isIn(messageIds) &
                t.direction.equals(MessageDirection.incoming) &
                t.readState.equals(0),
          ))
          .write(MessagesCompanion(readState: Value(state)));

  /// The row ids [rowIds] were reported for certain.
  Future<void> markReported(Iterable<int> rowIds) =>
      (_db.update(_db.messages)..where(
            (t) => t.id.isIn(rowIds) & t.readState.equals(ReadState.toReport),
          ))
          .write(const MessagesCompanion(readState: Value(ReadState.reported)));

  /// Receipts were switched off: what is not reported never will be.
  Future<void> neverReport() =>
      (_db.update(_db.messages)..where(
            (t) =>
                t.direction.equals(MessageDirection.incoming) &
                t.readState.equals(ReadState.toReport),
          ))
          .write(const MessagesCompanion(readState: Value(ReadState.never)));

  /// The read incoming messages of [id] since [since], those still to report
  /// first.
  Future<List<Message>> read(String id, DateTime since) =>
      (_db.select(_db.messages)
            ..where(
              (t) =>
                  t.conversationId.equals(id) &
                  t.direction.equals(MessageDirection.incoming) &
                  t.readState.isIn(const [
                    ReadState.toReport,
                    ReadState.reported,
                  ]) &
                  t.timestamp.isBiggerOrEqualValue(since),
            )
            ..orderBy([(t) => OrderingTerm.asc(t.id)]))
          .get();

  /// The conversations with something still to report.
  Future<Set<String>> toReport() async {
    final rows =
        await (_db.select(_db.messages)..where(
              (t) =>
                  t.direction.equals(MessageDirection.incoming) &
                  t.readState.equals(ReadState.toReport),
            ))
            .get();
    return {for (final r in rows) r.conversationId};
  }

  /// The contact read the own messages [messageIds]. Returns those which are
  /// not confirmed yet; ids of anything else do nothing.
  Future<List<String>> markReadByContact(
    String id,
    Iterable<String> messageIds,
  ) async {
    Expression<bool> own($MessagesTable t) =>
        t.conversationId.equals(id) &
        t.messageId.isIn(messageIds) &
        t.direction.equals(MessageDirection.outgoing);
    await (_db.update(
      _db.messages,
    )..where((t) => own(t) & t.readState.equals(0))).write(
      const MessagesCompanion(readState: Value(ReadState.readByContact)),
    );
    final open =
        await (_db.select(_db.messages)..where(
              (t) => own(t) & t.status.equals(MessageStatus.delivered).not(),
            ))
            .get();
    return [for (final r in open) r.messageId!];
  }
}
