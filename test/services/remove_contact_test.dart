import 'dart:typed_data';

import 'package:drift/drift.dart' show TableInfo, Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/router.dart';
import 'package:redpanda/screens/chat/chat_screen.dart';
import 'package:redpanda/services/group_service.dart';
import 'package:redpanda/services/message_sync_service.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/test_database.dart';

void main() {
  const removed = 'channel-1';
  const kept = 'channel-2';

  late AppDatabase db;
  late FakeRedPandaClient client;

  Future<void> addChannel(String id) => db
      .into(db.channels)
      .insert(
        ChannelsCompanion.insert(
          conversationId: id,
          label: 'Mia $id',
          encryptionKey: '01' * 32,
          authPublicKey: '02' * 32,
        ),
      );

  Future<void> addEverything(String id) async {
    await addChannel(id);
    await db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            conversationId: id,
            content: 'hi',
            timestamp: DateTime.now(),
            status: 0,
            type: 0,
          ),
        );
    await db
        .into(db.messageReceipts)
        .insert(
          MessageReceiptsCompanion.insert(
            conversationId: id,
            messageId: 'm',
            memberId: 'n',
          ),
        );
    await db
        .into(db.sessionTags)
        .insert(
          SessionTagsCompanion.insert(
            tag: 'tag-$id',
            conversationId: id,
            createdAt: DateTime.now(),
          ),
        );
    await db
        .into(db.outboundHandles)
        .insert(
          OutboundHandlesCompanion.insert(
            ohId: 'oh-$id',
            keypairBytes: Uint8List(32),
            serverEndpoint: 'node:1',
            expiresAt: DateTime.now(),
            conversationId: Value(id),
          ),
        );
    await db
        .into(db.chatStates)
        .insert(
          ChatStatesCompanion.insert(
            conversationId: id,
            draft: const Value('draft'),
          ),
        );
    await db
        .into(db.groupInvites)
        .insert(
          GroupInvitesCompanion.insert(
            groupId: 'invite-$id',
            groupName: 'Group',
            adminMemberId: 'a',
            conversationId: id,
            receivedAt: DateTime.now(),
          ),
        );
    await db
        .into(db.unsentInvites)
        .insert(
          UnsentInvitesCompanion.insert(groupId: 'g', conversationId: id),
        );
  }

  Future<List<int>> rows() async => [
    for (final table in <TableInfo>[
      db.channels,
      db.messages,
      db.messageReceipts,
      db.sessionTags,
      db.outboundHandles,
      db.chatStates,
      db.groupInvites,
      db.unsentInvites,
    ])
      (await db.select(table).get()).length,
  ];

  setUp(() {
    db = createTestDatabase();
    client = FakeRedPandaClient();
  });

  tearDown(() async {
    await client.disconnect();
    await db.close();
  });

  ProviderContainer container() => ProviderContainer(
    overrides: [
      dbProvider.overrideWithValue(db),
      redPandaClientProvider.overrideWithValue(client),
    ],
  );

  test('removes every row of the contact and takes nothing late', () async {
    await addEverything(removed);
    await addEverything(kept);
    final providers = container();
    addTearDown(providers.dispose);
    final sync = providers.read(messageSyncServiceProvider)..start();
    addTearDown(sync.stop);

    await sync.removeContact(removed);

    expect(client.removedChannels, [removed]);
    expect(await rows(), List.filled(8, 1));

    await sync.handleIncomingMessage(
      const DecryptedMessage(
        id: 'late',
        content: 'late',
        receivedAtMs: 1,
        sentAtMs: 1,
        channelId: removed,
      ),
    );
    await sync.handleGarlicSessionUpdate(
      const GarlicSessionUpdate(
        channelId: removed,
        sessionTags: {'late': 1},
        pendingRgbHex: null,
      ),
    );
    await sync.handleOhRegistrationUpdate(
      OwnOhSetUpdate(
        channelId: removed,
        handles: [
          OHRegistration(
            ohId: List.filled(20, 1),
            keypair: await OHKeypair.generate(),
            expiresAtMs: 1,
            channelId: removed,
            serverEndpoint: 'node:1',
          ),
        ],
      ),
    );
    expect(await rows(), List.filled(8, 1));
  });

  test('a late invite over a removed contact is not stored', () async {
    await addChannel(removed);
    final providers = container();
    addTearDown(providers.dispose);
    final sync = providers.read(messageSyncServiceProvider)..start();
    addTearDown(sync.stop);
    final groups = providers.read(groupServiceProvider)..start();
    addTearDown(groups.stop);
    await sync.removeContact(removed);

    client.stateController.add(
      GroupHandshakeEvent(
        channelId: removed,
        isProposal: true,
        groupIdHex: 'c' * 64,
        adminMemberIdHex: 'b' * 64,
      ),
    );
    await pumpEventQueue(times: 50);

    expect(await db.select(db.groupInvites).get(), isEmpty);
  });

  test('a late ratchet state does not reach the chat scanned again', () async {
    await addChannel(removed);
    final providers = container();
    addTearDown(providers.dispose);
    final sync = providers.read(messageSyncServiceProvider)..start();

    // Reported before the removal, written only afterwards.
    client.stateController.add(
      const RatchetStateUpdate(channelId: removed, stateJson: 'old'),
    );
    await pumpEventQueue();
    await sync.removeContact(removed);
    await addChannel(removed);
    await sync.stop();

    expect((await db.select(db.channels).getSingle()).ratchetState, isNull);
  });

  testWidgets('"Remove contact" asks, removes and leaves the chat', (
    tester,
  ) async {
    await tester.runAsync(() => addChannel(removed));
    final router = GoRouter(
      initialLocation: '/chat/$removed',
      routes: [
        GoRoute(path: '/', builder: (_, _) => const Scaffold()),
        GoRoute(
          path: '/chat/:id',
          builder: (_, state) =>
              ChatScreen(conversationId: state.pathParameters['id']!),
        ),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dbProvider.overrideWithValue(db),
          redPandaClientProvider.overrideWithValue(client),
          routerProvider.overrideWithValue(router),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> open() async {
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove contact'));
      await tester.pumpAndSettle();
      expect(find.text('Remove Mia $removed?'), findsOneWidget);
    }

    await open();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(client.removedChannels, isEmpty);

    await open();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();

    expect(client.removedChannels, [removed]);
    expect(find.byType(ChatScreen), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
