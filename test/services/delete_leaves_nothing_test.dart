import 'dart:typed_data';

import 'package:drift/drift.dart' show Variable;
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/repositories/message_repository.dart';
import 'package:redpanda/repositories/outbound_handle_repository.dart';
import 'package:redpanda/repositories/picture_repository.dart';
import 'package:redpanda/services/group_service.dart';
import 'package:redpanda/services/message_sync_service.dart';
import 'package:redpanda/services/outbox_service.dart';
import 'package:redpanda/services/picture_service.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/test_database.dart';

/// Every table of the database is emptied of a chat or group which is deleted,
/// or is listed here with the reason why not. A new table fails until somebody
/// has decided.
void main() {
  const notAboutChats = {
    'users': 'the own profile',
    'peers': 'full nodes',
    'node_scores': 'full nodes',
    'stored_policies': 'the one crypto policy',
    'key_bundles': 'kept per identity, no column names a chat',
  };
  // Removing a contact leaves the groups shared with them.
  const keptWithContact = {
    ...notAboutChats,
    'group_channels': 'the group stays; inviter_channel only looks up a name',
    'group_members': 'the group stays',
    'group_pending_items': 'the group stays',
  };
  // Written only for an id which has a row in `channels`, which a group id has
  // not.
  const keptWithGroup = {
    ...notAboutChats,
    'channels': '1:1 chats only',
    'session_tags': '1:1 chats only',
    'contact_signs': '1:1 chats only',
    'pictures': '1:1 chats only',
    'picture_pieces': '1:1 chats only',
    'message_ways': '1:1 chats only',
  };
  const chatColumns = ['conversation_id', 'channel_id', 'uuid'];
  const groupColumns = ['group_id', 'conversation_id', 'channel_id'];

  final gone = 'a' * 64;
  final other = 'b' * 64;

  late AppDatabase db;
  late FakeRedPandaClient client;
  late GroupRepository groups;
  late OutboundHandleRepository handles;
  late OutboxService outbox;
  late PictureService pictures;
  late MessageSyncService sync;
  var seeded = 0;

  setUp(() async {
    db = createTestDatabase();
    client = FakeRedPandaClient();
    groups = GroupRepository(db);
    handles = OutboundHandleRepository(db);
    final messages = MessageRepository(db);
    outbox = OutboxService(messages, client, groups);
    pictures = PictureService(client, PictureRepository(db), messages, outbox);
    // It still deletes; no pass of its own ages or changes the seeded rows.
    await pictures.dispose();
    sync = MessageSyncService(
      client,
      messages,
      handles,
      db,
      groups,
      outbox,
      pictures: pictures,
    );
  });

  tearDown(() async {
    await outbox.dispose();
    await client.disconnect();
    await db.close();
  });

  /// One row with [id] in [column], other required columns filled with anything.
  Future<void> seed(String table, String column, String id) async {
    final values = <String, Object>{};
    for (final info
        in await db.customSelect('PRAGMA table_info("$table")').get()) {
      final name = info.read<String>('name');
      final type = info.read<String>('type');
      final required =
          info.read<int>('notnull') == 1 &&
          info.readNullable<String>('dflt_value') == null;
      if (name == column) {
        values[name] = id;
      } else if (required && !(name == 'id' && type == 'INTEGER')) {
        seeded++;
        values[name] = switch (type) {
          'INTEGER' => 0,
          'BLOB' => Uint8List(32)..[0] = seeded,
          // Some of them are read as hex.
          _ => seeded.toRadixString(16).padLeft(64, '0'),
        };
      }
    }
    await db.customStatement(
      'INSERT INTO "$table" (${values.keys.map((k) => '"$k"').join(', ')}) '
      'VALUES (${values.keys.map((_) => '?').join(', ')})',
      values.values.toList(),
    );
  }

  Future<int> count(String table, String column, String id) async =>
      (await db
              .customSelect(
                'SELECT COUNT(*) AS n FROM "$table" WHERE "$column" = ?',
                variables: [Variable.withString(id)],
              )
              .getSingle())
          .read<int>('n');

  /// Seeds every table not in [exceptions] for [gone] and [other], runs
  /// [delete] and expects only the rows of [gone] in [kept] to be left.
  Future<void> expectLeaves(
    List<String> columns,
    Map<String, String> exceptions,
    Future<void> Function() delete, {
    Set<String> kept = const {},
  }) async {
    final tables = [for (final t in db.allTables) t.actualTableName];
    expect(tables, containsAll(exceptions.keys), reason: 'stale exception');

    final owners = <String, String>{};
    for (final table in tables) {
      if (exceptions.containsKey(table)) continue;
      final names = [
        for (final info
            in await db.customSelect('PRAGMA table_info("$table")').get())
          info.read<String>('name'),
      ];
      final column = columns.where(names.contains).firstOrNull;
      if (column == null) {
        fail(
          'Table $table has no column of $columns: delete its rows with the '
          'chat, or list it as an exception with a reason.',
        );
      }
      owners[table] = column;
      await seed(table, column, gone);
      await seed(table, column, other);
      expect(await count(table, column, gone), 1, reason: table);
    }

    await delete();

    for (final MapEntry(key: table, value: column) in owners.entries) {
      expect(
        await count(table, column, gone),
        kept.contains(table) ? 1 : 0,
        reason: '$table, deleted',
      );
      expect(await count(table, column, other), 1, reason: '$table, other');
    }
  }

  test('removing a contact leaves no row of the chat', () async {
    await expectLeaves(
      chatColumns,
      keptWithContact,
      () => sync.removeContact(gone),
    );
  });

  test('leaving a group leaves no row of it', () async {
    final service = GroupService(client, groups, handles);
    await expectLeaves(groupColumns, keptWithGroup, () async {
      expect(await service.leaveGroup(gone), GroupChangeResult.done);
    });
  });

  test('a group deleted with its messages kept leaves only those', () async {
    await expectLeaves(
      groupColumns,
      keptWithGroup,
      () => groups.deleteGroup(gone, keepMessages: true),
      // The caller which joins again replaces the mailboxes itself.
      kept: {'messages', 'reactions', 'chat_states', 'outbound_handles'},
    );
  });
}
