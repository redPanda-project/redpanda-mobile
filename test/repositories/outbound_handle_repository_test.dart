import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:hex/hex.dart';
import 'package:redpanda/database/counterpart_oh.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/repositories/outbound_handle_repository.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/test_database.dart';

class _RegisteringFakeClient extends FakeRedPandaClient {
  String? endpoint = 'node-1:59558';

  @override
  Future<OHRegistration> registerOutboundHandle({String? channelId}) async {
    return OHRegistration(
      ohId: List.generate(20, (i) => i),
      keypair: await OHKeypair.generate(),
      expiresAtMs: DateTime.now()
          .add(const Duration(days: 7))
          .millisecondsSinceEpoch,
      channelId: channelId,
      serverEndpoint: endpoint,
    );
  }
}

void main() {
  late AppDatabase db;
  late OutboundHandleRepository repo;

  setUp(() {
    db = createTestDatabase();
    repo = OutboundHandleRepository(db);
  });

  tearDown(() async {
    await db.close();
  });

  Future<OHRegistration> registration({
    String? channelId,
    int lastCursor = 0,
  }) async {
    return OHRegistration(
      ohId: List.generate(20, (i) => 9),
      keypair: await OHKeypair.generate(),
      expiresAtMs: DateTime.now()
          .add(const Duration(days: 7))
          .millisecondsSinceEpoch,
      channelId: channelId,
      serverEndpoint: 'node-1:59558',
      lastCursor: lastCursor,
    );
  }

  group('persistence round-trip', () {
    test('save and getByConversationId', () async {
      await repo.save(await registration(channelId: 'channel-1'));

      final row = await repo.getByConversationId('channel-1');
      expect(row, isNotNull);
      expect(row!.serverEndpoint, equals('node-1:59558'));
      expect(row.lastCursor, equals(0));
    });

    test('updateCursor and updateExpiry persist new values', () async {
      final reg = await registration(channelId: 'channel-1');
      await repo.save(reg);
      final ohIdHex = HEX.encode(reg.ohId);
      final newExpiry = DateTime.now().add(const Duration(days: 14));

      await repo.updateCursor(ohIdHex, 55);
      await repo.updateExpiry(ohIdHex, newExpiry);

      final row = await repo.getByConversationId('channel-1');
      expect(row!.lastCursor, equals(55));
      expect(
        row.expiresAt.millisecondsSinceEpoch ~/ 1000,
        equals(newExpiry.millisecondsSinceEpoch ~/ 1000),
      );
    });

    test('toRegistration restores keypair, cursor and channel', () async {
      final reg = await registration(channelId: 'channel-1', lastCursor: 0);
      await repo.save(reg);
      await repo.updateCursor(HEX.encode(reg.ohId), 7);

      final row = await repo.getByConversationId('channel-1');
      final restored = await repo.toRegistration(row!);

      expect(restored.ohId, equals(reg.ohId));
      expect(
        restored.keypair.publicKeyBytes,
        equals(reg.keypair.publicKeyBytes),
      );
      expect(restored.lastCursor, equals(7));
      expect(restored.channelId, equals('channel-1'));
      expect(restored.serverEndpoint, equals('node-1:59558'));
    });

    test('getValidAndRecentlyExpired puts the valid handles first and '
        'leaves out those expired over a week ago', () async {
      Future<void> saveExpiring(String channelId, Duration lifetime) async {
        final reg = await registration(channelId: channelId);
        reg.expiresAtMs = DateTime.now().add(lifetime).millisecondsSinceEpoch;
        await repo.save(reg);
      }

      await saveExpiring('old', const Duration(days: -8));
      await saveExpiring('recent', const Duration(days: -6));
      await saveExpiring('fresh', const Duration(days: 1));

      final rows = await repo.getValidAndRecentlyExpired();
      expect(rows.map((r) => r.conversationId), ['fresh', 'recent']);
    });
  });

  group('ensureOwnDescriptor', () {
    test('returns persisted descriptor when a valid OH exists', () async {
      final keypair = await OHKeypair.generate();
      final reg = OHRegistration(
        ohId: OhId.derive(keypair.publicKeyBytes),
        keypair: keypair,
        expiresAtMs: DateTime.now()
            .add(const Duration(days: 7))
            .millisecondsSinceEpoch,
        channelId: 'channel-1',
        serverEndpoint: 'node-1:59558',
      );
      await repo.save(reg);
      final client = _RegisteringFakeClient();

      final descriptor = await repo.ensureOwnDescriptor(client, 'channel-1');

      expect(descriptor, isNotNull);
      expect(descriptor!.handleId, equals(reg.ohId));
      expect(descriptor.serverEndpoint, equals('node-1:59558'));
    });

    test('registers and persists a new OH when none exists', () async {
      final client = _RegisteringFakeClient();

      final descriptor = await repo.ensureOwnDescriptor(client, 'channel-2');

      expect(descriptor, isNotNull);
      expect(await repo.getByConversationId('channel-2'), isNotNull);
    });

    test('returns null when registration has no server endpoint', () async {
      final client = _RegisteringFakeClient()..endpoint = null;

      final descriptor = await repo.ensureOwnDescriptor(client, 'channel-3');

      expect(descriptor, isNull);
      expect(await repo.getByConversationId('channel-3'), isNull);
    });

    test('returns null when registration throws', () async {
      final client = FakeRedPandaClient(); // registerOutboundHandle throws

      final descriptor = await repo.ensureOwnDescriptor(client, 'channel-4');

      expect(descriptor, isNull);
    });
  });

  test('hands out only a mailbox of the running protocol, as the worker '
      'sees it', () async {
    final keypair = await OHKeypair.generate();
    for (final old in [false, true]) {
      final stored = OHRegistration(
        ohId: OHRegistration.idFor(keypair.publicKeyBytes, protocol24: old),
        keypair: keypair,
        expiresAtMs: DateTime.now()
            .add(const Duration(days: 7))
            .millisecondsSinceEpoch,
        channelId: 'chan-$old',
        serverEndpoint: 'node-0:59558',
      );
      await repo.save(stored);
      final row = (await repo.getAllByConversationId('chan-$old')).single;
      expect(
        (await repo.toRegistration(row)).form,
        old ? MailboxForm.v24 : MailboxForm.v23,
      );

      final same = OutboundHandleRepository(db, protocol24: old);
      expect(
        (await same.ensureOwnDescriptor(
          _RegisteringFakeClient(),
          'chan-$old',
        ))!.handleId,
        stored.ohId,
      );
      final switched = OutboundHandleRepository(db, protocol24: !old);
      expect(
        (await switched.ensureOwnDescriptor(
          _RegisteringFakeClient(),
          'chan-$old',
        ))!.handleId,
        isNot(stored.ohId),
      );
      expect(await repo.getAllByConversationId('chan-$old'), hasLength(2));
    }
  });

  group('the running protocol', () {
    Future<OHRegistration> mailbox({
      required bool protocol24,
      required int days,
    }) async {
      final keypair = await OHKeypair.generate();
      return OHRegistration(
        ohId: OHRegistration.idFor(
          keypair.publicKeyBytes,
          protocol24: protocol24,
        ),
        keypair: keypair,
        expiresAtMs: DateTime.now()
            .add(Duration(days: days))
            .millisecondsSinceEpoch,
        channelId: 'channel-1',
        serverEndpoint: 'node-1:59558',
      );
    }

    test('decides which own mailbox there is', () async {
      final of23 = await mailbox(protocol24: false, days: 5);
      await repo.save(of23);
      final on24 = OutboundHandleRepository(db, protocol24: true);
      expect(await on24.getByConversationId('channel-1'), isNull);

      final of24 = await mailbox(protocol24: true, days: 7);
      await on24.save(of24);
      expect(
        (await on24.getByConversationId('channel-1'))!.ohId,
        HEX.encode(of24.ohId),
      );
      // the newer row is of 24
      expect(
        (await repo.getByConversationId('channel-1'))!.ohId,
        HEX.encode(of23.ohId),
      );
    });

    test('derives the key of a row once', () async {
      final on23 = OutboundHandleRepository(db);
      for (var i = 0; i < 2; i++) {
        await on23.save(await mailbox(protocol24: false, days: 6 + i));
        expect(await on23.getByConversationId('channel-1'), isNotNull);
        expect(await on23.getByConversationId('channel-1'), isNotNull);
      }
      expect(on23.keyDerivations, 2);
    });

    test('decides whether the contact is known', () async {
      final of23 = await mailbox(protocol24: false, days: 7);
      await db
          .into(db.channels)
          .insert(
            ChannelsCompanion.insert(
              conversationId: 'channel-1',
              label: 'contact',
              encryptionKey: '00',
              authPublicKey: '00',
            ).copyWith(
              counterpartOhId: Value(HEX.encode(of23.ohId)),
              counterpartOhEndpoint: const Value('node-1:59558'),
              counterpartOhPublicKey: Value(
                HEX.encode(of23.keypair.publicKeyBytes),
              ),
            ),
          );
      final row = await db.select(db.channels).getSingle();
      expect(knowsCounterpart(row, protocol24: false), isTrue);
      expect(knowsCounterpart(row, protocol24: true), isFalse);

      final bare = row.copyWith(counterpartOhPublicKey: const Value(null));
      expect(knowsCounterpart(bare, protocol24: false), isTrue);
      expect(knowsCounterpart(bare, protocol24: true), isFalse);
    });
  });
}
