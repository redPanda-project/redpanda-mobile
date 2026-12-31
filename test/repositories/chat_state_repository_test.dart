import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/domain/message_direction.dart';
import 'package:redpanda/repositories/chat_state_repository.dart';
import 'package:redpanda/repositories/conversation_preview_repository.dart';
import 'package:redpanda/repositories/group_repository.dart';

import '../helpers/test_database.dart';

void main() {
  late AppDatabase db;
  late ChatStateRepository chats;

  setUp(() async {
    db = createTestDatabase();
    chats = ChatStateRepository(db);
    for (final id in ['mia', 'ben', 'tom']) {
      await db
          .into(db.channels)
          .insert(
            ChannelsCompanion.insert(
              conversationId: id,
              label: id,
              encryptionKey: 'k',
              authPublicKey: 'k',
            ),
          );
    }
    await db
        .into(db.groupChannels)
        .insert(
          GroupChannelsCompanion.insert(
            groupId: 'hike',
            label: 'Hike',
            myMemberId: 'me',
            mySignSeed: 's',
            myX25519Priv: 'x',
          ),
        );
  });

  tearDown(() => db.close());

  Future<int> add(
    String chat, {
    int direction = MessageDirection.incoming,
    int type = MessageType.text,
    DateTime? at,
  }) => db
      .into(db.messages)
      .insert(
        MessagesCompanion.insert(
          conversationId: chat,
          content: 'hi',
          timestamp: at ?? DateTime(2026, 5, 2),
          status: 0,
          type: type,
          direction: Value(direction),
        ),
      );

  Future<Map<String, int>> unread() => chats.watchUnreadCounts().first;

  test('counts incoming messages only, per chat', () async {
    await add('mia');
    await add('mia');
    await add('mia', direction: MessageDirection.outgoing);
    await add('mia', type: MessageType.groupChange);
    await add('hike');
    await add('tom', direction: MessageDirection.outgoing);
    expect(await unread(), {'mia': 2, 'hike': 1});
  });

  test('a picture message counts as one unread message', () async {
    await add('mia', type: MessageType.picture);
    expect(await unread(), {'mia': 1});
  });

  test('a late message with an older time is unread', () async {
    await add('mia');
    await chats.markRead('mia');
    expect(await unread(), isEmpty);
    await add('mia', at: DateTime(2020));
    expect(await unread(), {'mia': 1});
  });

  test('reading never goes backwards', () async {
    await add('mia');
    final newest = await add('mia');
    await chats.markRead('mia');
    await (db.delete(db.messages)..where((t) => t.id.equals(newest))).go();
    await chats.markRead('mia');
    await chats.markRead('nobody');
    final row = await db.select(db.chatStates).getSingle();
    expect(row.readUpTo, newest);
  });

  test('a draft is kept and removed, what was read stays', () async {
    await add('mia');
    await chats.markRead('mia');
    await chats.setDraft('mia', 'See you');
    await chats.setDraft('ben', 'Hello');
    expect(await chats.draftOf('mia'), 'See you');
    expect(await chats.watchDrafts().first, {'mia': 'See you', 'ben': 'Hello'});
    expect(await unread(), isEmpty);

    await chats.setDraft('mia', '  ');
    expect(await chats.draftOf('mia'), isNull);
    expect(await chats.watchDrafts().first, {'ben': 'Hello'});
    await chats.markRead('ben');
    expect(await chats.draftOf('ben'), 'Hello');
  });

  test('the streams speak only when a map changes', () async {
    await add('mia');
    final counts = <Map<String, int>>[];
    final drafts = <Map<String, String>>[];
    final subscriptions = [
      chats.watchUnreadCounts().listen(counts.add),
      chats.watchDrafts().listen(drafts.add),
    ];
    await pumpEventQueue();

    // writes that change neither map
    await add('mia', direction: MessageDirection.outgoing);
    await chats.setDraft('ben', '');
    await pumpEventQueue();
    await chats.markRead('mia');
    await pumpEventQueue();
    await chats.markRead('mia');
    await pumpEventQueue();

    expect(counts, [
      {'mia': 1},
      <String, int>{},
    ]);
    expect(drafts, [<String, String>{}]);
    for (final subscription in subscriptions) {
      await subscription.cancel();
    }
  });

  test('counting does not scan all messages', () async {
    final plan = [
      for (final row
          in await db
              .customSelect(
                'EXPLAIN QUERY PLAN ${ChatStateRepository.unreadQuery}',
              )
              .get())
        row.read<String>('detail'),
    ];
    expect(plan.where((line) => line.startsWith('SCAN m')), isEmpty);
    expect(
      plan,
      contains(
        contains(
          'idx_messages_conversation_id (conversation_id=? AND rowid>?)',
        ),
      ),
    );
  });

  for (final keep in [false, true]) {
    test('deleting a group (keepMessages: $keep) drops its draft', () async {
      await add('hike');
      await db
          .into(db.reactions)
          .insert(
            ReactionsCompanion.insert(
              conversationId: 'hike',
              targetId: 't',
              memberId: 'me',
              kind: 2,
              sentAtMs: 1,
              reactionId: 'r',
              arrivedAt: DateTime(2026),
            ),
          );
      await chats.markRead('hike');
      await chats.setDraft('hike', 'Saturday?');
      await GroupRepository(db).deleteGroup('hike', keepMessages: keep);
      final rows = await db.select(db.chatStates).get();
      expect(rows, hasLength(keep ? 1 : 0));
      // reactions go and stay with the messages
      expect(await db.select(db.reactions).get(), hasLength(keep ? 1 : 0));
      expect(await chats.draftOf('hike'), isNull);

      // a write that comes late, as from a page still open
      await chats.setDraft('hike', 'Sunday?');
      expect(await chats.draftOf('hike'), isNull);
      expect(await db.select(db.chatStates).get(), hasLength(keep ? 1 : 0));
    });
  }

  test('the waiting rows are found by their status', () async {
    final plan = [
      for (final row
          in await db
              .customSelect(
                'EXPLAIN QUERY PLAN ${ConversationPreviewRepository.waitingQuery}',
              )
              .get())
        row.read<String>('detail'),
    ];
    expect(plan, contains(contains('idx_messages_status (status=?)')));
    expect(plan.where((line) => line.startsWith('SCAN')), isEmpty);
  });

  test('marking read stops at the row named', () async {
    final first = await add('mia');
    await add('mia');
    await chats.markRead('mia', upTo: first);
    expect(await unread(), {'mia': 1});
  });
}
