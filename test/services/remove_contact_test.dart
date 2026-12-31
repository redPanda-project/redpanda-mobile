import 'dart:async';
import 'dart:typed_data';

import 'package:drift/drift.dart' show TableInfo, Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/repositories/message_repository.dart';
import 'package:redpanda/repositories/outbound_handle_repository.dart';
import 'package:redpanda/router.dart';
import 'package:redpanda/screens/chat/chat_screen.dart';
import 'package:redpanda/services/group_service.dart';
import 'package:redpanda/services/message_sync_service.dart';
import 'package:redpanda/services/outbox_service.dart';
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

  ReactionsCompanion reaction(String chat) => ReactionsCompanion.insert(
    conversationId: chat,
    targetId: 't',
    memberId: '',
    kind: 2,
    sentAtMs: 1,
    reactionId: 'r',
    arrivedAt: DateTime(2026),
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
        .into(db.chainCounters)
        .insert(
          ChainCountersCompanion.insert(conversationId: id, memberId: ''),
        );
    await db.into(db.reactions).insert(reaction(id));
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
    await db
        .into(db.contactSigns)
        .insert(ContactSignsCompanion.insert(conversationId: id));
  }

  Future<List<int>> rows() async => [
    for (final table in <TableInfo>[
      db.channels,
      db.messages,
      db.messageReceipts,
      db.chainCounters,
      db.reactions,
      db.sessionTags,
      db.outboundHandles,
      db.chatStates,
      db.groupInvites,
      db.unsentInvites,
      db.contactSigns,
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
    expect(await rows(), List.filled(11, 1));

    await sync.handleIncomingMessage(
      const DecryptedMessage(
        id: 'late',
        body: MessageBody(text: 'late'),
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
    expect(await rows(), List.filled(11, 1));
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

  _SlowSync slowSync(ProviderContainer providers) => _SlowSync(
    client,
    providers.read(messageRepositoryProvider),
    providers.read(outboundHandleRepositoryProvider),
    db,
    providers.read(groupRepositoryProvider),
    providers.read(outboxServiceProvider),
  )..start();

  /// A write of [state] which is under way and holds the chain.
  Future<void> queueRatchet(_SlowSync sync, String state) async {
    client.stateController.add(
      RatchetStateUpdate(channelId: removed, stateJson: state),
    );
    await pumpEventQueue();
    expect(sync.writing, isTrue);
  }

  test('a late ratchet state does not reach the chat scanned again', () async {
    await addChannel(removed);
    final providers = container();
    addTearDown(providers.dispose);
    final sync = slowSync(providers);
    await queueRatchet(sync, 'old');

    final removal = sync.removeContact(removed);
    await pumpEventQueue(times: 50);
    // the delete waits its turn
    expect(await db.select(db.channels).get(), hasLength(1));
    sync.gate.complete();
    await removal;
    await addChannel(removed);
    await sync.stop();

    expect((await db.select(db.channels).getSingle()).ratchetState, isNull);
  });

  test('a failed delete gives the client the newest state back', () async {
    await addChannel(removed);
    final keypair = await OHKeypair.generate();
    await db
        .into(db.outboundHandles)
        .insert(
          OutboundHandlesCompanion.insert(
            ohId: '07' * 20,
            keypairBytes: keypair.privateKeyBytes,
            serverEndpoint: 'node:1',
            expiresAt: DateTime.now().add(const Duration(days: 1)),
            conversationId: const Value(removed),
          ),
        );
    await db.customStatement(
      'CREATE TRIGGER keep BEFORE DELETE ON channels '
      "BEGIN SELECT RAISE(ABORT, 'no'); END",
    );
    final providers = container();
    addTearDown(providers.dispose);
    final sync = slowSync(providers);
    addTearDown(sync.stop);
    await pumpEventQueue(times: 50);
    await queueRatchet(sync, 'newest');
    client.restoredRatchetStates.clear();
    client.restoredHandles.clear();

    final removal = expectLater(sync.removeContact(removed), throwsException);
    await pumpEventQueue();
    sync.gate.complete();
    await removal;

    expect(client.restoredRatchetStates[removed], 'newest');
    expect(client.restoredHandles.single.channelId, removed);
    expect(await db.select(db.outboundHandles).get(), hasLength(1));
  });

  test('a worker which does not answer does not keep the row', () async {
    client = _SilentClient();
    await addChannel(removed);
    final providers = container();
    addTearDown(providers.dispose);

    await providers.read(messageSyncServiceProvider).removeContact(removed);

    expect(await db.select(db.channels).get(), isEmpty);
  });

  test('a group shared with the contact stays, an unfinished invite of the '
      'contact goes', () async {
    await addChannel(removed);
    final providers = container();
    addTearDown(providers.dispose);
    final groups = providers.read(groupRepositoryProvider);
    for (final (id, epoch) in [('a' * 64, 1), ('b' * 64, 0)]) {
      await groups.insertGroup(
        groupId: id,
        label: 'Group',
        isAdmin: false,
        myMemberId: 'c' * 64,
        mySignSeed: 'd' * 64,
        myX25519Priv: 'e' * 64,
        keyEpoch: epoch,
        members: const [],
        inviterChannel: removed,
      );
      await groups.insertInvite(
        groupId: id,
        groupName: 'Group',
        adminMemberId: 'f' * 64,
        conversationId: removed,
      );
    }

    await providers.read(messageSyncServiceProvider).removeContact(removed);

    expect((await db.select(db.groupChannels).get()).map((g) => g.groupId), [
      'a' * 64,
    ]);
    expect(await db.select(db.groupInvites).get(), isEmpty);
  });

  test('nothing is written for a removed chat', () async {
    await addChannel(removed);
    final providers = container();
    addTearDown(providers.dispose);
    await providers.read(messageSyncServiceProvider).removeContact(removed);
    final messages = providers.read(messageRepositoryProvider);

    await messages.noteHeard(removed, '');
    await messages.insertOutgoing(
      conversationId: removed,
      body: const MessageBody(text: 'late'),
    );

    expect(await db.select(db.messages).get(), isEmpty);
    expect(await db.select(db.messageReceipts).get(), isEmpty);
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

    // A delete which fails is told, and the chat stays.
    await tester.runAsync(
      () => db.customStatement(
        'CREATE TRIGGER keep BEFORE DELETE ON channels '
        "BEGIN SELECT RAISE(ABORT, 'no'); END",
      ),
    );
    await open();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(find.text('Could not remove the contact.'), findsOneWidget);
    expect(find.byType(ChatScreen), findsOneWidget);
    await tester.runAsync(() => db.customStatement('DROP TRIGGER keep'));
    client.removedChannels.clear();

    await tester.enterText(find.byType(TextField), 'not sent');
    await open();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    expect(
      await tester.runAsync(() => db.select(db.chatStates).get()),
      isEmpty,
    );

    expect(client.removedChannels, [removed]);
    expect(find.byType(ChatScreen), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}

/// Writes a ratchet state once [gate] opens.
class _SlowSync extends MessageSyncService {
  _SlowSync(
    super.client,
    super.messages,
    super.outboundHandles,
    super.db,
    super.groups,
    super.outbox,
  );

  final gate = Completer<void>();
  bool writing = false;

  @override
  Future<void> handleRatchetStateUpdate(RatchetStateUpdate update) async {
    writing = true;
    await gate.future;
    await super.handleRatchetStateUpdate(update);
  }
}

class _SilentClient extends FakeRedPandaClient {
  @override
  Future<void> removeChannel(String channelId) async =>
      throw TimeoutException('no answer');
}
