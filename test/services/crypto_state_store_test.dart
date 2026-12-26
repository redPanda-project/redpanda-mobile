/// The app's side of the crypto state: the real client, the persistence chain
/// of [MessageSyncService] and a database file. A restart is a new client and
/// a new database object on the same file.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart'
    show ApplyInterceptor, LazyDatabase, QueryExecutor, QueryInterceptor, Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hex/hex.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/repositories/message_repository.dart';
import 'package:redpanda/repositories/outbound_handle_repository.dart';
import 'package:redpanda/services/crypto_state_store.dart';
import 'package:redpanda/services/message_sync_service.dart';
import 'package:redpanda/services/outbox_service.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/test_database.dart';

const _vectors =
    'packages/redpanda_light_client/test/crypto_core/vectors/redpandaj';

final _root = File('$_vectors/policy-root-testnet.json').readAsStringSync();

Uint8List _policy(String name) {
  final file =
      jsonDecode(File('$_vectors/policy.json').readAsStringSync())
          as Map<String, dynamic>;
  final policy = (file['policies'] as List)
      .cast<Map<String, dynamic>>()
      .firstWhere((policy) => policy['name'] == name);
  return Uint8List.fromList(HEX.decode(policy['signedPolicy'] as String));
}

Uint8List _bytes(int value, [int length = 32]) =>
    Uint8List(length)..fillRange(0, length, value);

/// Timers that fire when the test says so.
class _Timers {
  final List<Duration> waits = [];
  late _Timer last;

  Timer create(Duration wait, void Function() callback) {
    waits.add(wait);
    return last = _Timer(callback);
  }

  Future<void> fire() async {
    final count = waits.length;
    last.callback();
    // until the reads it started are through
    for (var i = 0; i < 100 && waits.length == count; i++) {
      await pumpEventQueue();
    }
  }
}

class _Timer implements Timer {
  final void Function() callback;
  _Timer(this.callback);

  @override
  bool isActive = true;
  @override
  int get tick => 0;
  @override
  void cancel() => isActive = false;
}

/// Delays the reads of the key bundles. With [oneAtATime] every read waits for
/// the one before, as on one connection.
class _SlowBundles extends QueryInterceptor {
  final bool oneAtATime;
  _SlowBundles({this.oneAtATime = false});

  Future<void> Function()? delay;
  Future<void> idle = Future.value();

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    final before = oneAtATime ? idle : Future<void>.value();
    final result = before.then((_) async {
      if (statement.contains('key_bundles')) await delay?.call();
      return executor.runSelect(statement, args);
    });
    idle = result.then<void>((_) {}, onError: (_) {});
    return result;
  }
}

void main() {
  final switched = _policy('switch');
  late Directory directory;
  late AppDatabase db;

  setUpAll(ensureSqlite3);

  AppDatabase open() => AppDatabase.forTesting(
    NativeDatabase(File('${directory.path}/app.sqlite')),
  );

  setUp(() {
    directory = Directory.systemTemp.createTempSync('rp_crypto_state');
    db = open();
  });

  tearDown(() async {
    await db.close();
    directory.deleteSync(recursive: true);
  });

  Future<Uint8List?> stored() async =>
      (await db.select(db.storedPolicies).getSingleOrNull())?.signedPolicy;

  Future<(RedPandaLightClient, List<StateUpdate>)> client() async {
    final keys = await KeyPair.generate();
    final client = RedPandaLightClient(
      selfNodeId: NodeId.fromPublicKey(keys),
      selfKeys: keys,
      seeds: const [],
      protocol24: true,
      testRootJson: _root,
    );
    final updates = <StateUpdate>[];
    client.stateUpdates.listen(updates.add);
    addTearDown(client.disconnect);
    return (client, updates);
  }

  MessageSyncService sync(RedPandaClient client) {
    final messages = MessageRepository(db);
    final groups = GroupRepository(db);
    final service = MessageSyncService(
      client,
      messages,
      OutboundHandleRepository(db),
      db,
      groups,
      OutboxService(messages, client, groups),
    )..start();
    addTearDown(service.stop);
    return service;
  }

  Future<void> until(bool Function() condition) async {
    final waited = Stopwatch()..start();
    while (!condition()) {
      if (waited.elapsed > const Duration(seconds: 10)) fail('timed out');
      await pumpEventQueue();
    }
  }

  int? epoch(List<StateUpdate> updates) =>
      updates.whereType<CryptoPolicyStatus>().lastOrNull?.epoch;

  /// A new process on the same database: the epoch it starts with.
  Future<int> restarted() async {
    await db.close();
    db = open();
    final (next, updates) = await client();
    await sync(next).restoreCryptoState();
    await until(() => epoch(updates) != null);
    return epoch(updates)!;
  }

  test('without keepsCryptoState the database is not touched', () async {
    final untouchable = AppDatabase.forTesting(
      LazyDatabase(() => fail('the database was opened')),
    );
    final fake = FakeRedPandaClient();
    await CryptoStateStore(fake, untouchable).restore();
    expect(fake.restoredCryptoStates, isEmpty);
  });

  test('a database that cannot be read says so', () async {
    final broken = AppDatabase.forTesting(
      LazyDatabase(() => throw const FileSystemException('gone')),
    );
    final fake = FakeRedPandaClient()..keepsCryptoState = true;
    await CryptoStateStore(fake, broken).restore();
    expect(fake.restoredCryptoStates.single.policyUnreadable, isTrue);
  });

  test('a policy is stored, then applied, and there after a restart', () async {
    final (first, updates) = await client();
    await sync(first).restoreCryptoState();
    await first.cryptoReady;
    final result = await first.acceptPolicy(switched);
    expect(result.decision.name, 'applied');
    expect(await stored(), switched);
    expect(await restarted(), 2);
  });

  test('the process ends before the write: the old policy', () async {
    final (first, updates) = await client();
    await first.restoreCryptoState(const StoredCryptoState());
    await first.cryptoReady;
    unawaited(first.acceptPolicy(switched));
    await until(() => updates.any((u) => u is PolicyStoreRequest));
    await first.disconnect();
    expect(await stored(), isNull);
    expect(await restarted(), 1);
  });

  test('the process ends after the write, before the confirmation', () async {
    final unheard = FakeRedPandaClient();
    await CryptoStateStore(
      unheard,
      db,
    ).storePolicy(PolicyStoreRequest(signedPolicy: switched));
    expect(await restarted(), 2);
  });

  test('a failed write is reported and changes nothing', () async {
    final (first, updates) = await client();
    await sync(first).restoreCryptoState();
    await first.cryptoReady;
    await db.customStatement(
      'CREATE TRIGGER full BEFORE INSERT ON stored_policies '
      "BEGIN SELECT RAISE(FAIL, 'disk full'); END",
    );
    final result = await first.acceptPolicy(switched);
    expect(result.decision.name, 'notStored');
    expect(await stored(), isNull);
    expect(epoch(updates), 1);
  });

  test(
    'a request that no longer knows what is stored writes nothing',
    () async {
      final fake = FakeRedPandaClient();
      final store = CryptoStateStore(fake, db);
      final newer = _policy('everything');
      await store.storePolicy(PolicyStoreRequest(signedPolicy: newer));
      fake.policyConfirmations.clear();

      // asked before `newer` was written
      await store.storePolicy(PolicyStoreRequest(signedPolicy: switched));

      expect(await stored(), newer);
      final answers = fake.policyConfirmations;
      expect([for (final c in answers) c.stored], [true, false]);
      expect([for (final c in answers) c.signedPolicy], [newer, switched]);

      fake.policyConfirmations.clear();
      await store.storePolicy(
        PolicyStoreRequest(signedPolicy: switched, replaces: newer),
      );
      expect(await stored(), switched);
      expect(fake.policyConfirmations.single.stored, isTrue);
    },
  );

  StoredBundle entry(
    int id, {
    int seq = 1,
    int keepUntil = 1 << 40,
    Uint8List? signed,
  }) => StoredBundle(
    fingerprint: _bytes(id),
    seq: seq,
    bundleHash: _bytes(seq % 256),
    keepUntil: keepUntil,
    signedBundle: signed,
  );

  Future<Map<int, (int, int, int?)>> rows() async => {
    for (final row in await db.select(db.keyBundles).get())
      row.fingerprint.first: (row.seq, row.keepUntil, row.signedBundle?.first),
  };

  test('a write never lowers the seq of a kept identity', () async {
    final store = CryptoStateStore(FakeRedPandaClient(), db);
    Future<void> write(StoredBundle bundle) =>
        store.storeBundles(BundleCacheUpdate(upserts: [bundle]));
    // ahead of now in seconds, far behind it in milliseconds
    final later = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;

    await write(entry(1, seq: 9, keepUntil: later, signed: _bytes(9)));
    await write(entry(1, seq: 3, keepUntil: later + 1, signed: _bytes(3)));
    expect(await rows(), {1: (9, later, 9)});

    // of the same seq the new one, with the longer retention
    await write(entry(1, seq: 9, keepUntil: later - 1, signed: _bytes(8)));
    expect(await rows(), {1: (9, later, 8)});

    await write(entry(1, seq: 10, keepUntil: later - 1));
    expect(await rows(), {1: (10, later, null)});

    // one that has run out binds nothing
    await write(entry(2, seq: 9, keepUntil: 5));
    await write(entry(2, seq: 3));
    expect((await rows())[2], (3, 1 << 40, null));
  });

  test('a failed write of bundles goes with the next one', () async {
    final store = CryptoStateStore(FakeRedPandaClient(), db);
    await store.storeBundles(BundleCacheUpdate(upserts: [entry(3)]));
    for (final change in ['INSERT', 'DELETE']) {
      await db.customStatement(
        'CREATE TRIGGER full_$change BEFORE $change ON key_bundles '
        "BEGIN SELECT RAISE(FAIL, 'disk full'); END",
      );
    }
    await expectLater(
      store.storeBundles(BundleCacheUpdate(upserts: [entry(1)])),
      throwsA(anything),
    );
    await expectLater(
      store.storeBundles(BundleCacheUpdate(removed: [_bytes(3)])),
      throwsA(anything),
    );
    await db.customStatement('DROP TRIGGER full_INSERT');
    await db.customStatement('DROP TRIGGER full_DELETE');
    await store.storeBundles(BundleCacheUpdate(upserts: [entry(2)]));
    expect((await rows()).keys, unorderedEquals([1, 2]));
  });

  test('a row that cannot be deleted costs no other one', () async {
    final fake = FakeRedPandaClient()..keepsCryptoState = true;
    final store = CryptoStateStore(fake, db);
    await store.storeBundles(BundleCacheUpdate(upserts: [entry(1)]));
    await db
        .into(db.keyBundles)
        .insert(
          KeyBundlesCompanion.insert(
            fingerprint: _bytes(4, 5),
            seq: 1,
            bundleHash: _bytes(104),
            keepUntil: 1,
            updatedAt: 0,
          ),
        );
    await db.customStatement(
      'CREATE TRIGGER kept BEFORE DELETE ON key_bundles '
      "BEGIN SELECT RAISE(FAIL, 'read only'); END",
    );
    await store.restore();
    expect(fake.restoredCryptoStates.single.bundles.single.fingerprint, [
      ..._bytes(1),
    ]);
  });

  test('where nothing is stored, a request is written', () async {
    final fake = FakeRedPandaClient();
    await CryptoStateStore(fake, db).storePolicy(
      PolicyStoreRequest(
        signedPolicy: _policy('everything'),
        replaces: switched,
      ),
    );
    expect(await stored(), _policy('everything'));
    expect(fake.policyConfirmations.single.stored, isTrue);
  });

  test('what cannot be read is read again with growing waits', () async {
    await CryptoStateStore(
      FakeRedPandaClient(),
      db,
    ).storePolicy(PolicyStoreRequest(signedPolicy: switched));
    Future<void> rename(String from, String to) =>
        db.customStatement('ALTER TABLE $from RENAME TO $to');
    await rename('stored_policies', 'gone');

    final timers = _Timers();
    final (first, updates) = await client();
    final store = CryptoStateStore(first, db, createTimer: timers.create);
    addTearDown(store.dispose);
    await store.restore();
    await until(() => epoch(updates) == 1);
    while (timers.waits.length < 9) {
      await timers.fire();
    }
    expect(
      [for (final wait in timers.waits) wait.inSeconds],
      [5, 10, 20, 40, 80, 160, 300, 300, 300],
    );

    await rename('gone', 'stored_policies');
    await timers.fire();
    await until(() => epoch(updates) == 2);
    expect(timers.waits, hasLength(9));
  });

  test('unreadable bundles are handed over later', () async {
    final fake = FakeRedPandaClient()..keepsCryptoState = true;
    final timers = _Timers();
    final store = CryptoStateStore(fake, db, createTimer: timers.create);
    await store.storeBundles(BundleCacheUpdate(upserts: [entry(1)]));
    await db.customStatement('ALTER TABLE key_bundles RENAME TO gone');
    await store.restore();
    expect(fake.restoredCryptoStates.single.bundles, isEmpty);
    expect(fake.restoredCryptoStates.single.policyUnreadable, isFalse);

    await db.customStatement('ALTER TABLE gone RENAME TO key_bundles');
    await timers.fire();
    expect(fake.restoredCryptoStates.last.bundles, hasLength(1));
    expect(timers.waits, hasLength(1));
  });

  test('a read that hangs does not hold the start up', () async {
    final hanging = AppDatabase.forTesting(
      LazyDatabase(() => Completer<NativeDatabase>().future),
    );
    final fake = FakeRedPandaClient()..keepsCryptoState = true;
    final timers = _Timers();
    final store = CryptoStateStore(
      fake,
      hanging,
      readTimeout: const Duration(milliseconds: 20),
      createTimer: timers.create,
    );
    await store.restore();
    expect(fake.restoredCryptoStates.single.policyUnreadable, isTrue);
    expect(timers.waits, hasLength(1));
    store.dispose();
    expect(timers.last.isActive, isFalse);
  });

  Future<void> reopen(_SlowBundles slow) async {
    await db.close();
    db = AppDatabase.forTesting(
      NativeDatabase(File('${directory.path}/app.sqlite')).interceptWith(slow),
    );
  }

  test('a policy written while the bundles are read is handed over', () async {
    final slow = _SlowBundles();
    await reopen(slow);
    Future<void> write(Uint8List policy) => db
        .into(db.storedPolicies)
        .insertOnConflictUpdate(
          StoredPoliciesCompanion.insert(
            id: const Value(0),
            signedPolicy: policy,
          ),
        );
    await write(switched);
    final reading = Completer<void>();
    final release = Completer<void>();
    slow.delay = () {
      reading.complete();
      return release.future;
    };
    final fake = FakeRedPandaClient()..keepsCryptoState = true;

    final restored = CryptoStateStore(fake, db).restore();
    await reading.future;
    await write(_policy('everything'));
    release.complete();
    await restored;

    expect(
      fake.restoredCryptoStates.single.signedPolicy,
      _policy('everything'),
    );
  });

  test('slow bundles do not keep the policy unreadable', () async {
    final slow = _SlowBundles(oneAtATime: true);
    await reopen(slow);
    final fake = FakeRedPandaClient()..keepsCryptoState = true;
    final timers = _Timers();
    final store = CryptoStateStore(
      fake,
      db,
      readTimeout: const Duration(milliseconds: 50),
      createTimer: timers.create,
    );
    addTearDown(store.dispose);
    await store.storePolicy(PolicyStoreRequest(signedPolicy: switched));
    await store.storeBundles(BundleCacheUpdate(upserts: [entry(1)]));
    slow.delay = () => Future<void>.delayed(const Duration(milliseconds: 200));
    final handed = fake.restoredCryptoStates;

    await store.restore();
    expect(handed.single.bundles, isEmpty);
    for (var i = 0; i < 6 && handed.last.bundles.isEmpty; i++) {
      // the read given up on still holds the connection until here
      await slow.idle;
      final count = handed.length;
      timers.last.callback();
      await until(() => handed.length > count);
    }

    expect(handed.last.bundles, hasLength(1));
    expect(handed.last.signedPolicy, switched);
  });

  test('a retry ends with the store', () async {
    final fake = FakeRedPandaClient()..keepsCryptoState = true;
    final timers = _Timers();
    final store = CryptoStateStore(fake, db, createTimer: timers.create);
    await db.customStatement('ALTER TABLE key_bundles RENAME TO gone');
    await store.restore();
    store.dispose();
    expect(timers.last.isActive, isFalse);
    // one that had fired already
    await timers.fire();
    expect(fake.restoredCryptoStates, hasLength(1));
  });

  for (final (name, end) in [
    (
      'stop',
      (MessageSyncService service, ProviderContainer _) {
        unawaited(service.stop());
      },
    ),
    (
      'the provider going',
      (MessageSyncService _, ProviderContainer scope) {
        scope.dispose();
      },
    ),
  ]) {
    // a timer that is left fails a widget test
    testWidgets('$name ends the retries', (tester) async {
      final broken = AppDatabase.forTesting(
        LazyDatabase(() => throw const FileSystemException('gone')),
      );
      final fake = FakeRedPandaClient()..keepsCryptoState = true;
      final scope = ProviderContainer(
        overrides: [
          redPandaClientProvider.overrideWithValue(fake),
          dbProvider.overrideWithValue(broken),
        ],
      );
      final service = scope.read(messageSyncServiceProvider);
      await service.restoreCryptoState();
      expect(fake.restoredCryptoStates, hasLength(1));
      end(service, scope);
    });
  }

  test('the sync service writes what the client reports', () async {
    final fake = FakeRedPandaClient();
    sync(fake);
    fake.stateController.add(BundleCacheUpdate(upserts: [entry(1)]));
    fake.stateController.add(PolicyStoreRequest(signedPolicy: switched));
    await until(() => fake.policyConfirmations.isNotEmpty);
    expect((await rows()).keys, [1]);
    expect(await stored(), switched);
  });

  test('bundles are written, deleted and handed back in order', () async {
    StoredBundle bundle(int id, {Uint8List? signed, int seq = 1}) =>
        StoredBundle(
          fingerprint: _bytes(id),
          seq: seq,
          bundleHash: _bytes(id + 100),
          keepUntil: 1 << 40,
          signedBundle: signed,
        );
    final fake = FakeRedPandaClient()..keepsCryptoState = true;
    final store = CryptoStateStore(fake, db);
    await store.storeBundles(
      BundleCacheUpdate(
        upserts: [
          bundle(1),
          bundle(2, signed: _bytes(7, 5)),
          bundle(3),
        ],
      ),
    );
    await (db.update(
      db.keyBundles,
    )).write(const KeyBundlesCompanion(updatedAt: Value(1)));
    await store.storeBundles(
      BundleCacheUpdate(
        upserts: [bundle(1, seq: (1 << 62) + 1)],
        removed: [_bytes(3)],
      ),
    );
    await db
        .into(db.keyBundles)
        .insert(
          KeyBundlesCompanion.insert(
            fingerprint: _bytes(4, 5),
            seq: 1,
            bundleHash: _bytes(104),
            keepUntil: 1,
            updatedAt: 0,
          ),
        );

    await store.restore();

    final restored = fake.restoredCryptoStates.single.bundles;
    expect(
      [for (final b in restored) (b.fingerprint.first, b.seq)],
      [(2, 1), (1, (1 << 62) + 1)],
    );
    expect(restored.first.signedBundle, _bytes(7, 5));
    expect(restored.last.signedBundle, isNull);
    expect(await db.select(db.keyBundles).get(), hasLength(2));
  });
}
