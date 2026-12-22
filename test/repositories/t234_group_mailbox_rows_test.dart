import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:hex/hex.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/repositories/message_repository.dart';
import 'package:redpanda/repositories/outbound_handle_repository.dart';
import 'package:redpanda/services/group_service.dart';
import 'package:redpanda/services/message_sync_service.dart';
import 'package:redpanda/services/outbox_service.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/test_database.dart';

/// Group rows as earlier versions wrote them, with mailboxes of an earlier app
/// version, while the members move to new ones.

final _groupId = 'a1' * 32;
final _me = '01' * 32;
final _bob = '02' * 32;
final _carol = '03' * 32;
const _node = 'node-1:59558';

void main() {
  late AppDatabase db;
  late GroupRepository groups;
  late OutboundHandleRepository handles;
  late FakeRedPandaClient client;
  late MessageSyncService sync;

  setUp(() async {
    db = createTestDatabase();
    groups = GroupRepository(db);
    handles = OutboundHandleRepository(db);
    client = FakeRedPandaClient();
    final messages = MessageRepository(db);
    sync = MessageSyncService(
      client,
      messages,
      handles,
      db,
      groups,
      OutboxService(messages, client, groups),
    )..start();

    await db
        .into(db.groupChannels)
        .insert(
          GroupChannelsCompanion.insert(
            groupId: _groupId,
            label: 'Runde',
            isAdmin: const Value(true),
            myMemberId: _me,
            mySignSeed: '11' * 32,
            myX25519Priv: '12' * 32,
            keyEpoch: const Value(3),
          ),
        );
    for (final (id, fill, role) in [
      (_me, '21', 0),
      (_bob, '22', 1),
      (_carol, '23', 1),
    ]) {
      await db
          .into(db.groupMembers)
          .insert(
            GroupMembersCompanion.insert(
              groupId: _groupId,
              memberId: id,
              displayName: id.substring(0, 2),
              ohId: Value(fill * 20),
              ohEndpoint: const Value(_node),
              x25519Pub: '31' * 32,
              role: role,
            ),
          );
    }
    final keypair = await OHKeypair.generate();
    await db
        .into(db.outboundHandles)
        .insert(
          OutboundHandlesCompanion.insert(
            ohId: '21' * 20,
            keypairBytes: keypair.privateKeyBytes,
            serverEndpoint: _node,
            expiresAt: DateTime.now().add(const Duration(days: 6)),
            conversationId: Value(_groupId),
            lastCursor: const Value(12),
          ),
        );
  });

  tearDown(() async {
    await sync.stop();
    await client.disconnect();
    await db.close();
  });

  /// What the network client publishes once Bob has reported his mailbox.
  Future<void> bobReports(List<int> ohId) async {
    final row = (await groups.getGroup(_groupId))!;
    final registration = await groups.toRegistration(row);
    client.stateController.add(
      GroupStateUpdate(
        groupId: _groupId,
        label: registration.label,
        keyEpoch: registration.keyEpoch,
        members: [
          for (final m in registration.members)
            m.memberIdHex == _bob
                ? GroupMemberInfo(
                    memberIdHex: m.memberIdHex,
                    displayName: m.displayName,
                    ohId: ohId,
                    ohEndpoint: 'node-2:59558',
                    x25519PubHex: m.x25519PubHex,
                    role: m.role,
                  )
                : m,
        ],
        cryptoStateJson: '{}',
        pendingItems: const [],
        pendingRotations: const {},
      ),
    );
    await pumpEventQueue();
  }

  test('the old rows restore, and the new group mailbox is kept next to the '
      'old one', () async {
    await sync.restorePersistedState();
    expect(client.restoredHandles.single.channelId, _groupId);
    expect(client.restoredHandles.single.isDerived, isFalse);
    final registration = await groups.toRegistration(
      (await groups.getGroup(_groupId))!,
    );
    expect(registration.members.map((m) => HEX.encode(m.ohId!)), {
      '21' * 20,
      '22' * 20,
      '23' * 20,
    });

    final keypair = await OHKeypair.generate();
    client.stateController.add(
      OwnOhSetUpdate(
        channelId: _groupId,
        handles: [
          ...client.restoredHandles,
          OHRegistration(
            ohId: OhId.derive(keypair.publicKeyBytes),
            keypair: keypair,
            expiresAtMs: DateTime.now()
                .add(const Duration(days: 7))
                .millisecondsSinceEpoch,
            channelId: _groupId,
            serverEndpoint: _node,
          ),
        ],
      ),
    );
    await pumpEventQueue();

    final rows = await handles.getAllByConversationId(_groupId);
    expect(rows, hasLength(2));
    expect(rows.singleWhere((r) => r.ohId == '21' * 20).lastCursor, 12);
  });

  test('a reported mailbox is persisted and goes into the lists the admin '
      'builds from the database', () async {
    final moved = List.filled(20, 9);
    await bobReports(moved);

    final restored = await groups.toRegistration(
      (await groups.getGroup(_groupId))!,
    );
    final bob = restored.members.singleWhere((m) => m.memberIdHex == _bob);
    expect(bob.ohId, moved);
    expect(bob.ohEndpoint, 'node-2:59558');

    final service = GroupService(client, groups, handles);
    await service.removeMember(_groupId, _carol);
    expect(
      client.rotations.single.members
          .singleWhere((m) => m.memberIdHex == _bob)
          .ohId,
      moved,
    );
  });
}
