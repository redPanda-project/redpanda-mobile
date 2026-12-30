import 'package:drift/drift.dart';
import 'package:drift/isolate.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/repositories/message_repository.dart';
import 'package:redpanda/repositories/outbound_handle_repository.dart';
import 'package:redpanda/services/message_sync_service.dart';
import 'package:redpanda/services/outbox_service.dart';
import 'package:redpanda/services/storage_error.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/test_database.dart';

/// Fails the COMMIT of the outermost transaction.
class _FailingCommit extends QueryInterceptor {
  Object? error;
  var failed = 0;
  var _depth = 0;

  @override
  TransactionExecutor beginTransaction(QueryExecutor parent) {
    _depth++;
    return super.beginTransaction(parent);
  }

  @override
  Future<void> commitTransaction(TransactionExecutor inner) async {
    // drift rolls back after a commit which threw
    if (_depth == 1 && error != null) {
      failed++;
      throw error!;
    }
    _depth--;
    await inner.send();
  }

  @override
  Future<void> rollbackTransaction(TransactionExecutor inner) {
    _depth--;
    return inner.rollback();
  }
}

void main() {
  late AppDatabase db;
  late _FailingCommit commit;
  late FakeRedPandaClient client;
  late MessageSyncService service;
  late List<String> announced;
  late List<String> joins;

  MessageSyncService start() {
    final messages = MessageRepository(db);
    final groups = GroupRepository(db);
    final started = MessageSyncService(
      client,
      messages,
      OutboundHandleRepository(db),
      db,
      groups,
      OutboxService(messages, client, groups),
      onJoinAnswer: joins.add,
      firstRetry: const Duration(milliseconds: 1),
    )..start();
    started.newMessages.listen((m) => announced.add(m.body.text));
    return started;
  }

  setUp(() async {
    ensureSqlite3();
    commit = _FailingCommit();
    db = AppDatabase.forTesting(NativeDatabase.memory().interceptWith(commit));
    client = FakeRedPandaClient();
    announced = [];
    joins = [];
    await db
        .into(db.channels)
        .insert(
          ChannelsCompanion.insert(
            conversationId: 'chat',
            label: 'Test',
            encryptionKey: '00' * 32,
            authPublicKey: '01' * 32,
          ),
        );
    service = start();
  });

  tearDown(() async {
    await service.dispose();
    await client.disconnect();
    await db.close();
  });

  DecryptedMessage message(String id, String content) => DecryptedMessage(
    id: id,
    body: MessageBody(text: content),
    channelId: 'chat',
  );

  ReceivedBatch batch(List<StateUpdate> more) => ReceivedBatch(
    id: 'batch',
    channelId: 'chat',
    updates: [
      const RatchetStateUpdate(channelId: 'chat', stateJson: 'new'),
      message('a1', 'one'),
      ...more,
    ],
  );

  Future<List<String>> rows() async => [
    for (final row in await db.select(db.messages).get()) row.content,
  ];

  Future<String?> ratchet() async =>
      (await db.select(db.channels).getSingle()).ratchetState;

  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 2000 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    expect(done(), isTrue);
  }

  test('stored as a whole, then confirmed, then followed', () async {
    const handshake = GroupHandshakeEvent(
      channelId: 'chat',
      isProposal: true,
      groupIdHex: 'group',
    );
    client.stateController.add(batch([message('a2', 'two'), handshake]));
    await until(() => client.confirmed.isNotEmpty && announced.length == 2);

    final (id, stored, left) = client.confirmed.single;
    expect((id, stored), ('batch', true));
    expect(left, isEmpty);
    expect(await rows(), ['one', 'two']);
    expect(await ratchet(), 'new');
    expect((await db.select(db.groupInvites).getSingle()).groupId, 'group');
    expect(joins, isEmpty);
  });

  test('a message which cannot be written is left out', () async {
    await db.customStatement(
      "CREATE TRIGGER bad BEFORE INSERT ON messages WHEN NEW.content = 'bad' "
      "BEGIN SELECT RAISE(ABORT, 'no'); END",
    );
    client.stateController.add(batch([message('a2', 'bad')]));
    await until(() => client.confirmed.isNotEmpty);

    expect(client.confirmed.single.$2, isTrue);
    expect(client.confirmed.single.$3, {'a2'});
    expect(await rows(), ['one']);
    expect(await ratchet(), 'new');
  });

  test('a state which cannot be written costs the whole batch', () async {
    await db.customStatement(
      'CREATE TRIGGER bad BEFORE UPDATE OF ratchet_state ON channels '
      "BEGIN SELECT RAISE(ABORT, 'no'); END",
    );
    client.stateController.add(batch([]));
    await until(() => client.confirmed.isNotEmpty);

    expect(client.confirmed.single.$2, isFalse);
    expect(await rows(), isEmpty);
    expect(announced, isEmpty);
  });

  test('an unknown error at COMMIT: three tries, then not stored', () async {
    commit.error = StateError('unknown');
    client.stateController.add(batch([]));
    await until(() => client.confirmed.isNotEmpty);

    expect(commit.failed, 3);
    expect(client.confirmed.single.$2, isFalse);
    expect(await rows(), isEmpty);
    expect(announced, isEmpty);
  });

  test('a full storage is tried again, nothing confirmed meanwhile', () async {
    commit.error = SqliteException(13, 'full');
    client.stateController.add(batch([]));
    await until(() => commit.failed > 4);
    expect(client.confirmed, isEmpty);
    expect(announced, isEmpty);

    commit.error = null;
    // the pause has grown: a removal or stop() would end it
    await until(() => client.confirmed.isNotEmpty);
    expect(client.confirmed.single.$2, isTrue);
    expect(await rows(), ['one']);
  });

  test('stop() ends the retries without an answer', () async {
    commit.error = SqliteException(5, 'busy');
    client.stateController.add(batch([]));
    await until(() => commit.failed > 0);
    await service.stop();
    expect(client.confirmed, isEmpty);
    commit.error = null;
  });

  test('a contact removed during the retries leaves nothing', () async {
    commit.error = SqliteException(13, 'full');
    client.stateController.add(batch([]));
    await until(() => commit.failed > 0);
    final removed = service.removeContact('chat');
    commit.error = null;
    await removed;

    expect(await rows(), isEmpty);
    expect(await db.select(db.channels).get(), isEmpty);
  });

  test('killed after the commit: once in the database, confirmed', () async {
    client.stateController.add(batch([]));
    await until(() => client.confirmed.isNotEmpty);
    await service.dispose();
    service = start();
    client.stateController.add(batch([]));
    await until(() => client.confirmed.length == 2);

    expect(await rows(), ['one']);
    expect(announced, ['one']);
  });

  test('times are kept within the range a date can hold', () async {
    const minInt = -0x8000000000000000;
    const maxInt = 0x7fffffffffffffff;
    final keys = await OHKeypair.generate();
    client.stateController.add(
      ReceivedBatch(
        id: 'times',
        channelId: 'chat',
        updates: [
          OwnOhSetUpdate(
            channelId: 'chat',
            handles: [
              OHRegistration(
                ohId: List.filled(20, 1),
                keypair: keys,
                expiresAtMs: maxInt,
                serverEndpoint: 'node:1',
                channelId: 'chat',
              ),
            ],
          ),
          OhMailboxUpdate(
            ohId: List.filled(20, 1),
            channelId: 'chat',
            lastCursor: 7,
            expiresAtMs: maxInt,
          ),
          const DecryptedMessage(
            id: 'early',
            body: MessageBody(text: 'early'),
            sentAtMs: maxInt,
            channelId: 'chat',
          ),
          const DecryptedMessage(
            id: 'before',
            body: MessageBody(text: 'before'),
            sentAtMs: minInt,
            channelId: 'chat',
          ),
        ],
      ),
    );
    await until(() => client.confirmed.isNotEmpty);

    final (_, stored, left) = client.confirmed.single;
    expect(stored, isTrue);
    expect(left, isEmpty);
    expect((await db.select(db.outboundHandles).getSingle()).lastCursor, 7);
    expect(await rows(), ['early', 'before']);
  });

  test('storage errors are told apart, also from another isolate', () async {
    final isolate = await DriftIsolate.spawn(() {
      ensureSqlite3();
      return NativeDatabase.memory();
    });
    final remote = AppDatabase.forTesting(await isolate.connect());
    addTearDown(() async {
      await remote.close();
      await isolate.shutdownAll();
    });
    await remote.customStatement('CREATE TABLE t (b BLOB UNIQUE)');
    await remote.customStatement('PRAGMA max_page_count = 1');

    Future<Object> failure(String statement) async {
      try {
        await remote.customStatement(statement);
      } catch (e) {
        return e;
      }
      return fail('no error');
    }

    final full = await failure('INSERT INTO t VALUES (zeroblob(100000))');
    expect(full, isA<DriftRemoteException>());
    expect(isStorageError(full), isTrue);
    expect(isStorageError(await failure('nonsense')), isFalse);
    expect(isStorageError(StateError('unknown')), isFalse);
  });
}
