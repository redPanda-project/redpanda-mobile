import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show mapEquals, visibleForTesting;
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

  /// Looks at each chat's rows above its read mark only, not at all messages.
  @visibleForTesting
  static const String unreadQuery =
      'SELECT c.cid AS conversation_id, (SELECT COUNT(*) FROM messages m '
      'WHERE m.conversation_id = c.cid '
      'AND m.id > COALESCE(s.read_up_to, 0) '
      'AND m.direction = ${MessageDirection.incoming} '
      'AND m.type ${MessageType.fromPersonSql}) AS unread '
      'FROM (SELECT uuid AS cid FROM channels '
      'UNION SELECT group_id FROM group_channels) c '
      'LEFT JOIN chat_states s ON s.conversation_id = c.cid';

  /// Unread messages per conversation id; chats without any are left out.
  ///
  /// Counted by row id, not by time: a message that arrives late sorts further
  /// up but is new all the same. Own messages and change lines do not count.
  Stream<Map<String, int>> watchUnreadCounts() {
    return _db
        .customSelect(
          unreadQuery,
          readsFrom: {
            _db.messages,
            _db.chatStates,
            _db.channels,
            _db.groupChannels,
          },
        )
        .watch()
        .map(
          (rows) => {
            for (final row in rows)
              if (row.read<int>('unread') > 0)
                row.read<String>('conversation_id'): row.read<int>('unread'),
          },
        )
        .distinct(mapEquals);
  }

  /// Marks what is stored for the chat as read, up to the row id [upTo] if
  /// given. Never goes backwards.
  Future<void> markRead(String conversationId, {int? upTo}) async {
    await _db.customUpdate(
      'INSERT INTO chat_states (conversation_id, read_up_to) '
      'SELECT conversation_id, id FROM messages WHERE conversation_id = ? '
      '${upTo == null ? '' : 'AND id <= ? '}'
      'ORDER BY id DESC LIMIT 1 '
      'ON CONFLICT (conversation_id) DO UPDATE '
      'SET read_up_to = excluded.read_up_to '
      'WHERE excluded.read_up_to > chat_states.read_up_to',
      variables: [
        Variable.withString(conversationId),
        if (upTo != null) Variable.withInt(upTo),
      ],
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
    return query
        .watch()
        .map((rows) => {for (final row in rows) row.conversationId: row.draft!})
        .distinct(mapEquals);
  }

  /// Keeps [text] as the draft of the chat; a blank one removes it. Nothing is
  /// kept for a chat that does not exist (any more).
  Future<void> setDraft(String conversationId, String text) async {
    if (text.trim().isEmpty) {
      await (_db.update(_db.chatStates)
            ..where((t) => t.conversationId.equals(conversationId)))
          .write(const ChatStatesCompanion(draft: Value(null)));
      return;
    }
    await _db.customUpdate(
      'INSERT INTO chat_states (conversation_id, draft) SELECT ?1, ?2 '
      'WHERE EXISTS (SELECT 1 FROM channels WHERE uuid = ?1) '
      'OR EXISTS (SELECT 1 FROM group_channels WHERE group_id = ?1) '
      'ON CONFLICT (conversation_id) DO UPDATE SET draft = excluded.draft',
      variables: [
        Variable.withString(conversationId),
        Variable.withString(text),
      ],
      updates: {_db.chatStates},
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
