import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:hex/hex.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/repositories/message_repository.dart';
import 'package:redpanda/repositories/outbound_handle_repository.dart';
import 'package:redpanda/services/message_sync_service.dart';
import 'package:redpanda/services/outbox_service.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/test_database.dart';

/// Mailbox rows written by earlier app versions next to rows with derived ids.

Future<OHRegistration> _derived(String channelId) async {
  final keypair = await OHKeypair.generate();
  return OHRegistration(
    ohId: OhId.derive(keypair.publicKeyBytes),
    keypair: keypair,
    expiresAtMs: DateTime.now()
        .add(const Duration(days: 7))
        .millisecondsSinceEpoch,
    channelId: channelId,
    serverEndpoint: 'node-1:59558',
  );
}

class _RegisteringClient extends FakeRedPandaClient {
  int registrations = 0;

  @override
  Future<OHRegistration> registerOutboundHandle({String? channelId}) {
    registrations++;
    return _derived(channelId!);
  }
}

void main() {
  late AppDatabase db;
  late OutboundHandleRepository repo;

  setUp(() {
    db = createTestDatabase();
    repo = OutboundHandleRepository(db);
  });

  tearDown(() async => db.close());

  /// A row of an earlier app version.
  Future<String> earlierRow({
    int fill = 3,
    Duration lifetime = const Duration(days: 6),
  }) async {
    final keypair = await OHKeypair.generate();
    final ohId = HEX.encode(Uint8List.fromList(List.filled(20, fill)));
    await db
        .into(db.outboundHandles)
        .insert(
          OutboundHandlesCompanion.insert(
            ohId: ohId,
            keypairBytes: keypair.privateKeyBytes,
            serverEndpoint: 'node-1:59558',
            expiresAt: DateTime.now().add(lifetime),
            conversationId: const Value('channel-1'),
            lastCursor: const Value(12),
          ),
        );
    return ohId;
  }

  test('ensureOwnDescriptor does not hand out a mailbox of an earlier '
      'app version', () async {
    await earlierRow();
    final client = _RegisteringClient();

    final descriptor = await repo.ensureOwnDescriptor(client, 'channel-1');

    expect(client.registrations, 1);
    expect(descriptor!.handleId, OhId.derive(descriptor.authPublicKey));
    expect(await repo.getAllByConversationId('channel-1'), hasLength(2));
  });

  test('ensureOwnDescriptor picks a derived mailbox even if an earlier one '
      'expires later', () async {
    final derived = await _derived('channel-1');
    derived.expiresAtMs = DateTime.now()
        .add(const Duration(days: 2))
        .millisecondsSinceEpoch;
    await repo.save(derived);
    await earlierRow();
    final client = _RegisteringClient();

    final descriptor = await repo.ensureOwnDescriptor(client, 'channel-1');

    expect(client.registrations, 0);
    expect(descriptor!.handleId, derived.ohId);
  });

  test('a restart right after the first sweep restores the earlier mailbox '
      'with its cursor next to the new ones', () async {
    final earlier = await earlierRow();
    // the chat of those mailboxes
    await db
        .into(db.channels)
        .insert(
          ChannelsCompanion.insert(
            conversationId: 'channel-1',
            label: 'c',
            encryptionKey: '01' * 32,
            authPublicKey: '02' * 32,
          ),
        );
    MessageSyncService syncFor(FakeRedPandaClient client) {
      final messages = MessageRepository(db);
      final groups = GroupRepository(db);
      return MessageSyncService(
        client,
        messages,
        repo,
        db,
        groups,
        OutboxService(messages, client, groups),
      );
    }

    final before = FakeRedPandaClient();
    final sync = syncFor(before);
    sync.start();
    await sync.restorePersistedState();
    // What the worker publishes after its sweep: the whole own set.
    before.stateController.add(
      OwnOhSetUpdate(
        channelId: 'channel-1',
        handles: [
          ...before.restoredHandles,
          for (var i = 0; i < 3; i++) await _derived('channel-1'),
        ],
      ),
    );
    await pumpEventQueue();
    await sync.stop();

    final after = FakeRedPandaClient();
    await syncFor(after).restorePersistedState();

    expect(after.restoredHandles, hasLength(4));
    final restored = after.restoredHandles.singleWhere(
      (h) => HEX.encode(h.ohId) == earlier,
    );
    expect(restored.lastCursor, 12);
  });

  test(
    'a mailbox the worker gave up loses its row, also the last one',
    () async {
      final earlier = await earlierRow();
      final client = FakeRedPandaClient();
      final messages = MessageRepository(db);
      final groups = GroupRepository(db);
      final sync = MessageSyncService(
        client,
        messages,
        repo,
        db,
        groups,
        OutboxService(messages, client, groups),
      )..start();

      client.stateController.add(
        OwnOhRemovedUpdate(ohId: HEX.decode(earlier), channelId: 'channel-1'),
      );
      await pumpEventQueue();
      await sync.stop();

      expect(await repo.getAllByConversationId('channel-1'), isEmpty);
    },
  );

  MessageSyncService syncWith(FakeRedPandaClient client) {
    final messages = MessageRepository(db);
    final groups = GroupRepository(db);
    return MessageSyncService(
      client,
      messages,
      repo,
      db,
      groups,
      OutboxService(messages, client, groups),
    );
  }

  Future<void> channelRow() => db
      .into(db.channels)
      .insert(
        ChannelsCompanion.insert(
          conversationId: 'channel-1',
          label: 'c',
          encryptionKey: HEX.encode(List.filled(32, 1)),
          authPublicKey: HEX.encode(List.filled(32, 2)),
          counterpartOhEndpoint: const Value('node-2:59558'),
          counterpartOhId: Value(HEX.encode(List.filled(20, 9))),
          counterpartOhPublicKey: Value(HEX.encode(List.filled(32, 8))),
        ),
      );

  test('the restore is bracketed: channels and every mailbox arrive between '
      'begin and complete', () async {
    await channelRow();
    await earlierRow();
    await repo.save(await _derived('channel-1'));
    final client = FakeRedPandaClient();

    await syncWith(client).restorePersistedState();

    expect(client.restoreSteps, [
      'begin',
      'channel',
      'handle',
      'handle',
      'complete',
    ]);
  });

  test('a channel row without a mailbox set still hands over the key of the '
      'mailbox it knows', () async {
    await channelRow();
    final client = FakeRedPandaClient();

    await syncWith(client).restorePersistedState();

    final set = client.channelRegistrations.single.counterpartOhSet!;
    expect(set.single.handleId, List.filled(20, 9));
    expect(set.single.authPublicKey, List.filled(32, 8));
  });
}
