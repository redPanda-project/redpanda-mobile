import 'package:drift/drift.dart' show BooleanExpressionOperators;
import 'package:flutter/foundation.dart'
    show mapEquals, setEquals, visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/domain/message_direction.dart';
import 'package:redpanda/domain/message_lifecycle.dart';
import 'package:redpanda/domain/resend_plan.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

/// The newest message of one conversation, as the overview shows it.
class LastMessage {
  /// Row id and time, by which the overview is ordered.
  final int id;
  final DateTime time;
  final String content;
  final bool outgoing;

  /// Display name of the group member who wrote it; null in 1:1 chats, for
  /// own messages and when the sender is not (or no longer) a member.
  final String? senderName;

  /// The group and member who wrote an incoming group message.
  final ({String groupId, String memberId})? sender;

  bool get fromGroupMember => sender != null;

  /// The group whose change line this is; [content] is then the data of the
  /// line, not a text. Null for a message.
  final String? changeOfGroup;

  const LastMessage({
    required this.id,
    required this.time,
    required this.content,
    required this.outgoing,
    this.senderName,
    this.sender,
    this.changeOfGroup,
  });
}

/// Where a new message came from, for the pop-up strip.
class ConversationLabel {
  final String title;
  final bool isGroup;

  const ConversationLabel(this.title, {this.isGroup = false});
}

/// Read side for the chat overview and the new-message strip.
class ConversationPreviewRepository {
  final AppDatabase _db;

  ConversationPreviewRepository(this._db);

  /// The newest message of every channel and group, one query for all rows.
  /// Each conversation looks its newest row up once (by its index prefix),
  /// so the cost does not grow with the square of a chat's length.
  ///
  /// "Newest" is the chat's own order: highest timestamp first, the row id
  /// breaking ties.
  Stream<Map<String, LastMessage>> watchLastMessages() {
    return _db
        .customSelect(
          'SELECT m.conversation_id AS conversation_id, m.content AS content, '
          'm.id AS id, m.timestamp AS timestamp, '
          'm.direction AS direction, m.sender_member_id AS sender_member_id, '
          'm.type AS type, '
          'gm.display_name AS sender_name '
          'FROM (SELECT uuid AS cid FROM channels '
          'UNION SELECT group_id FROM group_channels) c '
          'JOIN messages m ON m.id = (SELECT m2.id FROM messages m2 '
          'WHERE m2.conversation_id = c.cid '
          'AND m2.type IN (${MessageType.inChat.join(', ')}) '
          'ORDER BY m2.timestamp DESC, m2.id DESC LIMIT 1) '
          'LEFT JOIN group_members gm ON gm.group_id = m.conversation_id '
          'AND gm.member_id = m.sender_member_id',
          readsFrom: {
            _db.messages,
            _db.groupMembers,
            _db.channels,
            _db.groupChannels,
          },
        )
        .watch()
        .map(
          (rows) => {
            for (final row in rows)
              row.read<String>('conversation_id'): LastMessage(
                id: row.read<int>('id'),
                time: row.read<DateTime>('timestamp'),
                content: row.read<int>('type') == MessageType.picture
                    ? pictureLine(row.read<String>('content'))
                    : row.read<String>('content'),
                outgoing:
                    row.read<int>('direction') == MessageDirection.outgoing,
                senderName: row.readNullable<String>('sender_name'),
                sender: switch (row.readNullable<String>('sender_member_id')) {
                  null => null,
                  final id => (
                    groupId: row.read<String>('conversation_id'),
                    memberId: id,
                  ),
                },
                changeOfGroup: row.read<int>('type') == MessageType.groupChange
                    ? row.read<String>('conversation_id')
                    : null,
              ),
          },
        );
  }

  /// When each 1:1 channel was added, the place of a chat without messages.
  Stream<Map<String, DateTime>> watchChannelTimes() => _db
      .select(_db.channels)
      .watch()
      .map(
        (rows) => {for (final row in rows) row.conversationId: ?row.lastSeen},
      )
      .distinct(mapEquals);

  /// Finds the rows by their status, not by looking at all messages.
  @visibleForTesting
  static const String waitingQuery =
      'SELECT * FROM messages WHERE status IN (${MessageStatus.pending}, '
      '${MessageStatus.sent}, ${MessageStatus.failed}) '
      'AND (status != ${MessageStatus.sent} '
      'OR (retry_count > 0 AND last_retry_at IS NOT NULL)) '
      'AND direction = ${MessageDirection.outgoing} '
      'AND type ${MessageType.fromPersonSql}';

  /// The own messages of all chats which are not handed over yet, being tried
  /// again or given up.
  Stream<List<Message>> watchWaiting() => _db
      .customSelect(waitingQuery, readsFrom: {_db.messages})
      .watch()
      .map((rows) => [for (final row in rows) _db.messages.map(row.data)]);

  /// The given up messages with no own message after them, in the chat's
  /// order, which did get through.
  @visibleForTesting
  static const String failedQuery =
      'SELECT * FROM messages f WHERE f.status = ${MessageStatus.failed} '
      'AND f.direction = ${MessageDirection.outgoing} '
      'AND f.type ${MessageType.fromPersonSql} '
      'AND NOT EXISTS (SELECT 1 FROM messages t '
      'WHERE t.conversation_id = f.conversation_id '
      'AND t.direction = ${MessageDirection.outgoing} '
      'AND t.type ${MessageType.fromPersonSql} '
      'AND t.status IN (${MessageStatus.sent}, ${MessageStatus.routed}, '
      '${MessageStatus.delivered}) '
      'AND (t.timestamp > f.timestamp '
      'OR (t.timestamp = f.timestamp AND t.id > f.id)))';

  /// The rows of [failedQuery].
  Stream<List<Message>> watchFailed() => _db
      .customSelect(failedQuery, readsFrom: {_db.messages})
      .watch()
      .map((rows) => [for (final row in rows) _db.messages.map(row.data)]);

  /// Name of the conversation, or null when it is gone.
  Future<ConversationLabel?> labelOf(String conversationId) async {
    final group = await (_db.select(
      _db.groupChannels,
    )..where((t) => t.groupId.equals(conversationId))).getSingleOrNull();
    if (group != null) return ConversationLabel(group.label, isGroup: true);
    final channel = await (_db.select(
      _db.channels,
    )..where((t) => t.conversationId.equals(conversationId))).getSingleOrNull();
    return channel == null ? null : ConversationLabel(channel.label);
  }

  /// The name to show for group member [memberId], as the chat has it.
  Future<String> memberName(String groupId, String memberId) async {
    final row =
        await (_db.select(_db.groupMembers)..where(
              (t) => t.groupId.equals(groupId) & t.memberId.equals(memberId),
            ))
            .getSingleOrNull();
    final group = await (_db.select(
      _db.groupChannels,
    )..where((t) => t.groupId.equals(groupId))).getSingleOrNull();
    final channel = group?.inviterChannel;
    final inviter = channel == null
        ? null
        : await (_db.select(
            _db.channels,
          )..where((t) => t.conversationId.equals(channel))).getSingleOrNull();
    return GroupNames(
      myMemberId: group?.myMemberId ?? '',
      inviterId: group?.inviterId,
      // An inviter not named yet has no name of its own here.
      inviterLabel: inviter?.openCode == false ? inviter?.label : null,
    ).of(memberId, row?.displayName);
  }
}

final conversationPreviewRepositoryProvider =
    Provider<ConversationPreviewRepository>(
      (ref) => ConversationPreviewRepository(ref.watch(dbProvider)),
    );

/// Newest message per conversation id.
final lastMessagesProvider = StreamProvider<Map<String, LastMessage>>(
  (ref) => ref.watch(conversationPreviewRepositoryProvider).watchLastMessages(),
);

final channelTimesProvider = StreamProvider<Map<String, DateTime>>(
  (ref) => ref.watch(conversationPreviewRepositoryProvider).watchChannelTimes(),
);

/// The rows of [ConversationPreviewRepository.watchWaiting].
final waitingRowsProvider = StreamProvider<List<Message>>(
  (ref) => ref.watch(conversationPreviewRepositoryProvider).watchWaiting(),
);

/// The conversations in which an own message hangs.
class WaitingChats extends Notifier<Set<String>> {
  @override
  Set<String> build() {
    final rows = ref.watch(waitingRowsProvider).value ?? const [];
    // Nothing is claimed before the state of the connection is known.
    final connection = ref.watch(connectionStatusProvider).value;
    final offline =
        connection != null && connection != ConnectionStatus.connected;
    final now = DateTime.now();
    return {
      for (final row in rows)
        if (isHanging(row, now, offline: offline)) row.conversationId,
    };
  }

  @override
  bool updateShouldNotify(Set<String> previous, Set<String> next) =>
      !setEquals(previous, next);
}

final waitingChatsProvider = NotifierProvider<WaitingChats, Set<String>>(
  WaitingChats.new,
);

/// The rows of [ConversationPreviewRepository.watchFailed].
final failedRowsProvider = StreamProvider<List<Message>>(
  (ref) => ref.watch(conversationPreviewRepositoryProvider).watchFailed(),
);

/// The conversations in which an own message was not sent and will not be
/// taken up again by itself; such a one counts as waiting.
class FailedChats extends Notifier<Set<String>> {
  @override
  Set<String> build() {
    final rows = ref.watch(failedRowsProvider).value ?? const [];
    final now = DateTime.now();
    return {
      for (final row in rows)
        if (!isRevivable(row, now)) row.conversationId,
    };
  }

  @override
  bool updateShouldNotify(Set<String> previous, Set<String> next) =>
      !setEquals(previous, next);
}

final failedChatsProvider = NotifierProvider<FailedChats, Set<String>>(
  FailedChats.new,
);
