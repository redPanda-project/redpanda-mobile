/// Schema 19 -> 20 on real files: `fixtures/schema_v19.sqlite` was written by
/// the app at schema 19 and holds made-up rows in every table.
library;

import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/database/database.dart';
import 'package:sqlite3/sqlite3.dart';

import '../helpers/test_database.dart';

const _fixture = 'test/database/fixtures/schema_v19.sqlite';
const _newTables = {'stored_policies', 'key_bundles'};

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
  late Directory directory;
  late File file;
  late _Dump before;

  setUpAll(ensureSqlite3);

  setUp(() {
    directory = Directory.systemTemp.createTempSync('rp_v19');
    file = File(_fixture).copySync('${directory.path}/app.sqlite');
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
    expect(version, 19);
    expect(dump, before);
  }

  void expectMigrated(File file) {
    final (version, dump) = _read(file);
    expect(version, 20);
    for (final table in _newTables) {
      expect(dump.remove(table), isEmpty, reason: table);
    }
    expect(dump, before);
  }

  test('the fixture has rows in every table', () {
    expect(_read(file).$1, 19);
    expect(before.keys, hasLength(13)); // twelve tables and sqlite_sequence
    for (final MapEntry(:key, :value) in before.entries) {
      expect(value, isNotEmpty, reason: key);
    }
  });

  test('every old table keeps its content, the new ones are empty', () async {
    await open(file);
    expectMigrated(file);
  });

  test('a failure at any step leaves schema 19 and the next start '
      'migrates', () async {
    final dry = _Upgrade();
    await open(file, interceptor: dry);
    // two tables, the version, the commit
    expect(dry.steps, hasLength(4));

    for (var failAt = 1; failAt <= dry.steps.length; failAt++) {
      file.deleteSync();
      File(_fixture).copySync(file.path);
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
      'a process lost inside the upgrade leaves schema 19 ($mode)',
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

        expect(lost, hasLength(4));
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
