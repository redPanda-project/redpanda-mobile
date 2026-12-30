import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/domain/message_direction.dart';
import 'package:redpanda/shared/providers.dart';

/// What this device keeps per chat for itself: how far it has been read and
/// the text typed but not sent.
class ChatStateRepository {
  final AppDatabase _db;

  ChatStateRepository(this._db);

  /// Unread messages per conversation id; chats without any are left out.
  ///
  /// Counted by row id, not by time: a message that arrives late sorts further
  /// up but is new all the same. Own messages and change lines do not count.
  Stream<Map<String, int>> watchUnreadCounts() {
    return _db
        .customSelect(
          'SELECT m.conversation_id AS conversation_id, COUNT(*) AS unread '
          'FROM messages m LEFT JOIN chat_states s '
          'ON s.conversation_id = m.conversation_id '
          'WHERE m.direction = ${MessageDirection.incoming} '
          'AND m.type = ${MessageType.text} '
          'AND m.id > COALESCE(s.read_up_to, 0) '
          'GROUP BY m.conversation_id',
          readsFrom: {_db.messages, _db.chatStates},
        )
        .watch()
        .map(
          (rows) => {
            for (final row in rows)
              row.read<String>('conversation_id'): row.read<int>('unread'),
          },
        );
  }

  /// Marks everything stored for the chat as read. Never goes backwards.
  Future<void> markRead(String conversationId) async {
    await _db.customUpdate(
      'INSERT INTO chat_states (conversation_id, read_up_to) '
      'SELECT conversation_id, id FROM messages WHERE conversation_id = ? '
      'ORDER BY id DESC LIMIT 1 '
      'ON CONFLICT (conversation_id) DO UPDATE '
      'SET read_up_to = MAX(read_up_to, excluded.read_up_to)',
      variables: [Variable.withString(conversationId)],
      updates: {_db.chatStates},
    );
  }

  Future<String?> draftOf(String conversationId) async {
    final row = await (_db.select(
      _db.chatStates,
    )..where((t) => t.conversationId.equals(conversationId))).getSingleOrNull();
    return row?.draft;
  }

  /// The drafts per conversation id.
  Stream<Map<String, String>> watchDrafts() {
    final query = _db.select(_db.chatStates)..where((t) => t.draft.isNotNull());
    return query.watch().map(
      (rows) => {for (final row in rows) row.conversationId: row.draft!},
    );
  }

  /// Keeps [text] as the draft of the chat; a blank one removes it.
  Future<void> setDraft(String conversationId, String text) async {
    if (text.trim().isEmpty) {
      await (_db.update(_db.chatStates)
            ..where((t) => t.conversationId.equals(conversationId)))
          .write(const ChatStatesCompanion(draft: Value(null)));
      return;
    }
    await _db
        .into(_db.chatStates)
        .insert(
          ChatStatesCompanion.insert(
            conversationId: conversationId,
            draft: Value(text),
          ),
          onConflict: DoUpdate((_) => ChatStatesCompanion(draft: Value(text))),
        );
  }
}

final chatStateRepositoryProvider = Provider<ChatStateRepository>(
  (ref) => ChatStateRepository(ref.watch(dbProvider)),
);

final unreadCountsProvider = StreamProvider<Map<String, int>>(
  (ref) => ref.watch(chatStateRepositoryProvider).watchUnreadCounts(),
);

final draftsProvider = StreamProvider<Map<String, String>>(
  (ref) => ref.watch(chatStateRepositoryProvider).watchDrafts(),
);
