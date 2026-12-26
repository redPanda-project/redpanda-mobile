/// The app's side of the crypto state: the real client, the persistence chain
/// of [MessageSyncService] and a database file. A restart is a new client and
/// a new database object on the same file.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show LazyDatabase, Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hex/hex.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/repositories/message_repository.dart';
import 'package:redpanda/repositories/outbound_handle_repository.dart';
import 'package:redpanda/services/crypto_state_store.dart';
import 'package:redpanda/services/message_sync_service.dart';
import 'package:redpanda/services/outbox_service.dart';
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
