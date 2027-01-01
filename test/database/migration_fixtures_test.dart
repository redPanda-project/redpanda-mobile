/// The migration to the current schema on real files: `fixtures/schema_vN.sqlite`
/// was written by the app at schema N and holds made-up rows in every table.
///
/// `schema_v20.sqlite` is a copy of `schema_v19.sqlite` that the `AppDatabase`
/// of schema 20 opened (which migrated it) and then inserted one stored policy
/// and two key bundles into, through drift, in a throwaway `flutter test`.
/// `schema_v21.sqlite` is that copy with the `unsent_invites` table of schema
/// 21 and one row in it.
library;

import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/message_direction.dart';
import 'package:sqlite3/sqlite3.dart';

import '../helpers/test_database.dart';

/// Per fixture: its schema, its tables and the ones added since.
const _fixtures = [
  // twelve tables and sqlite_sequence
  (
    19,
    13,
    {
      'stored_policies',
      'key_bundles',
      'unsent_invites',
      'chat_states',
      'join_answers',
      'contact_signs',
      'pictures',
      'picture_pieces',
      'chain_counters',
      'reactions',
      'message_ways',
    },
  ),
  (
    20,
    15,
    {
      'unsent_invites',
      'chat_states',
      'join_answers',
      'contact_signs',
      'pictures',
      'picture_pieces',
      'chain_counters',
      'reactions',
      'message_ways',
    },
  ),
  (
    21,
    16,
    {
      'chat_states',
      'join_answers',
      'contact_signs',
      'pictures',
      'picture_pieces',
      'chain_counters',
      'reactions',
      'message_ways',
    },
  ),
];

/// Columns of `group_channels` added by schema 22, with their value in rows
/// of an earlier one.
const _newGroupColumns = {
  'second_admin_suggested': 0,
  'is_out': 0,
  'has_queued': 0,
  'behind': null,
  'inviter_id': null,
  'inviter_channel': null,
};

/// The new tables, the columns, the admin flag, the code mark, the two
/// indexes, the rows read, the pairing column, the name column and its update,
/// the arrival time, the read state and its update, the index of the picture
/// pieces, the old counters dropped, the four columns of schema 32, the
/// version and the commit.
int _steps(Set<String> newTables) =>
    newTables.length +
    _newGroupColumns.length +
    1 +
    4 +
    1 +
    1 +
    3 +
    3 +
    1 +
    4 +
    1;

typedef _Dump = Map<String, List<Map<String, Object?>>>;

/// Every row of every table of the file, and its schema version.
(int, _Dump) _read(File file) {
  final db = sqlite3.open(file.path);
  try {
    final tables = db.select(
      "SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name",
    );
    return (
      db.userVersion,
      {
        for (final table in tables)
          table['name'] as String: [
            for (final row in db.select(
              'SELECT * FROM ${table['name']} ORDER BY rowid',
            ))
              Map<String, Object?>.of(row),
          ],
      },
    );
  } finally {
    db.dispose();
  }
}

/// Sees every statement of the upgrade, which drift runs on the executor it
/// hands to the database rather than on the intercepted one.
class _Upgrade extends QueryInterceptor {
  _Upgrade({this.failAt, this.onStep});

  /// The number of the step that fails: the statements, then the commit.
  final int? failAt;
  final void Function()? onStep;
  final List<String> steps = [];

  void _step(String name) {
    onStep?.call();
    steps.add(name);
    if (steps.length == failAt) throw StateError('cut at $name');
  }

  @override
  Future<bool> ensureOpen(QueryExecutor executor, QueryExecutorUser user) =>
      executor.ensureOpen(_User(user, this));

  @override
  Future<void> runCustom(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    await executor.runCustom(statement, args);
    _step(statement);
  }

  @override
  Future<void> commitTransaction(TransactionExecutor inner) async {
    _step('COMMIT');
    await inner.send();
  }
}

class _User implements QueryExecutorUser {
  _User(this.user, this.interceptor);

  final QueryExecutorUser user;
  final QueryInterceptor interceptor;

  @override
  int get schemaVersion => user.schemaVersion;

  @override
  Future<void> beforeOpen(QueryExecutor executor, OpeningDetails details) =>
      user.beforeOpen(executor.interceptWith(interceptor), details);
}

void main() {
  setUpAll(ensureSqlite3);

  for (final (version, tableCount, newTables) in _fixtures) {
    group('from schema $version', () {
      _migrationTests(version, tableCount, newTables);
    });
  }
}

void _migrationTests(int schema, int tableCount, Set<String> newTables) {
  final fixture = 'test/database/fixtures/schema_v$schema.sqlite';
  late Directory directory;
  late File file;
  late _Dump before;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('rp_migration');
    file = File(fixture).copySync('${directory.path}/app.sqlite');
    before = _read(file).$2;
  });

  tearDown(() => directory.deleteSync(recursive: true));

  Future<void> open(
    File file, {
    QueryInterceptor? interceptor,
    void Function(Database)? setup,
  }) async {
    QueryExecutor executor = NativeDatabase(file, setup: setup);
    if (interceptor != null) executor = executor.interceptWith(interceptor);
    final db = AppDatabase.forTesting(executor);
    try {
      await db.customSelect('SELECT 1').get();
    } finally {
      await db.close();
    }
  }

  void expectUntouched(File file) {
    final (version, dump) = _read(file);
    expect(version, schema);
    expect(dump, before);
  }

  void expectMigrated(File file) {
    final (version, dump) = _read(file);
    expect(version, AppDatabase.currentSchemaVersion);
    for (final table in newTables.difference({'chat_states'})) {
      expect(dump.remove(table), isEmpty, reason: table);
    }
    // every stored message counts as read
    final newest = <Object?, int>{};
    for (final row in before['messages']!) {
      newest[row['conversation_id']] = row['id']! as int;
    }
    expect({
      for (final row in dump.remove('chat_states')!)
        row['conversation_id']: row['read_up_to'],
    }, newest);
    for (final row in dump['channels']!) {
      expect(row.remove('open_code'), 0);
      expect(row.containsKey('pairing'), isTrue);
      expect(row.remove('pairing'), null);
      // every stored name but the placeholder was typed
      expect(row.remove('name_by_hand'), row['label'] == 'New contact' ? 0 : 1);
    }
    final contacts = {for (final row in dump['channels']!) row['uuid']};
    for (final row in dump['messages']!) {
      expect(row.containsKey('arrived_at'), isTrue);
      expect(row.remove('arrived_at'), null);
      for (final column in [
        'reply_to',
        'routed_at',
        'delivered_at',
        'read_at',
      ]) {
        expect(row.containsKey(column), isTrue);
        expect(row.remove(column), null);
      }
      // what counts as read in a 1:1 chat is never reported
      final received =
          row['direction'] == MessageDirection.incoming &&
          contacts.contains(row['conversation_id']);
      expect(row.remove('read_state'), received ? 3 : 0);
    }
    for (final row in dump['group_channels']!) {
      for (final MapEntry(:key, :value) in _newGroupColumns.entries) {
        expect(row.containsKey(key), isTrue, reason: key);
        expect(row.remove(key), value, reason: key);
      }
    }
    expect(dump, before);
  }

  test('the fixture has rows in every table', () {
    expect(_read(file).$1, schema);
    expect(before.keys, hasLength(tableCount));
    for (final MapEntry(:key, :value) in before.entries) {
      expect(value, isNotEmpty, reason: key);
    }
  });

  test('every old table keeps its content, the new ones are empty', () async {
    await open(file);
    expectMigrated(file);
  });

  test('a failure at any step leaves the old schema and the next '
      'start migrates', () async {
    final dry = _Upgrade();
    await open(file, interceptor: dry);
    expect(dry.steps, hasLength(_steps(newTables)));

    for (var failAt = 1; failAt <= dry.steps.length; failAt++) {
      file.deleteSync();
      File(fixture).copySync(file.path);
      final cut = _Upgrade(failAt: failAt);
      await expectLater(
        open(file, interceptor: cut),
        throwsA(predicate((Object e) => '$e'.contains('cut at'))),
        reason: 'step $failAt',
      );
      expect(cut.steps, hasLength(failAt));
      expectUntouched(file);

      await open(file);
      expectMigrated(file);
    }
  });

  for (final (mode, companion) in [('DELETE', '-journal'), ('WAL', '-wal')]) {
    test(
      'a process lost inside the upgrade leaves the old schema ($mode)',
      () async {
        // the files as they are on disk before each step, with the transaction
        // open; a cache of one page makes SQLite write before the commit
        final lost = <File>[];
        var journals = 0;
        final snapshots = _Upgrade(
          onStep: () {
            final target = '${directory.path}/lost${lost.length}.sqlite';
            lost.add(file.copySync(target));
            final journal = File('${file.path}$companion');
            if (journal.existsSync() && journal.lengthSync() > 0) {
              journal.copySync('$target$companion');
              journals++;
            }
          },
        );
        await open(
          file,
          interceptor: snapshots,
          setup: (raw) {
            raw
              ..execute('PRAGMA journal_mode = $mode')
              ..execute('PRAGMA cache_size = 1');
          },
        );

        expect(lost, hasLength(_steps(newTables)));
        expect(
          journals,
          greaterThan(0),
          reason: 'nothing had reached the disk',
        );
        for (final copy in lost) {
          expectUntouched(copy);
          await open(copy);
          expectMigrated(copy);
        }
      },
    );
  }
}
