import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/message_direction.dart';
import 'package:redpanda/domain/message_lifecycle.dart';
import 'package:redpanda/repositories/channel_repository.dart';
import 'package:redpanda/repositories/conversation_preview_repository.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/repositories/network_repository.dart';
import 'package:redpanda/screens/network/network_screen.dart';
import 'package:redpanda/services/channel_health.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/fake_redpanda_client.dart';

const _address = '192.0.2.1:59558';

void main() {
  Message waiting(int id, String conversationId) => Message(
    id: id,
    conversationId: conversationId,
    content: 'x',
    timestamp: DateTime.now(),
    status: MessageStatus.pending,
    type: 0,
    retryCount: 1,
    lastRetryAt: DateTime.now(),
    direction: MessageDirection.outgoing,
    readState: 0,
  );

  Future<(List<Channel>, GoRouter)> pump(
    WidgetTester tester, {
    List<String> contacts = const ['Tom', 'Mia'],
    List<int> waitingIn = const [],
    ConnectionStatus status = ConnectionStatus.connected,
    List<GroupChannelRow> groups = const [],
    DateTime? delivered,
    DateTime? checked,
    Duration mailboxLeft = const Duration(days: 1),
    Set<String> active = const {_address},
    int others = 12,
    bool contactsLoading = false,
  }) async {
    final client = FakeRedPandaClient();
    addTearDown(client.disconnect);
    final channels = (await tester.runAsync(
      () async => [
        for (final (i, name) in contacts.indexed)
          await Channel.fromSecret(
            name,
            List.filled(32, i + 1),
            isCreator: true,
          ),
      ],
    ))!;
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const NetworkScreen()),
        GoRoute(
          path: '/chat/:id',
          builder: (_, s) => Text('chat ${s.pathParameters['id']}'),
        ),
        GoRoute(
          path: '/channels/:id/doctor',
          builder: (_, s) => Text('doctor ${s.pathParameters['id']}'),
        ),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          redPandaClientProvider.overrideWithValue(client),
          connectionStatusProvider.overrideWith((ref) => Stream.value(status)),
          contactsProvider.overrideWithValue(
            contactsLoading ? const AsyncLoading() : AsyncData(channels),
          ),
          groupsProvider.overrideWith((ref) => Stream.value(groups)),
          lastMessagesProvider.overrideWith((ref) => Stream.value(const {})),
          channelTimesProvider.overrideWith(
            (ref) => Stream.value({
              for (final (i, c) in channels.indexed)
                c.id: DateTime(2026, 1, i + 1),
            }),
          ),
          waitingRowsProvider.overrideWith(
            (ref) => Stream.value([
              for (final (i, c) in waitingIn.indexed)
                waiting(i + 1, c < 0 ? groups.first.groupId : channels[c].id),
            ]),
          ),
          lastDeliveredProvider.overrideWith((ref) => Stream.value(delivered)),
          mailboxExpiriesProvider.overrideWith(
            (ref) => Stream.value({_address: DateTime.now().add(mailboxLeft)}),
          ),
          healthTickProvider.overrideWith((ref) => Stream.value(0)),
          peerStatsSnapshotProvider.overrideWith(
            (ref) => Stream.value(
              PeerStatsSnapshot(
                allPeers: [
                  PeerStats(
                    address: _address,
                    nodeId: '11' * 20,
                    averageLatencyMs: 38,
                    successCount: 40,
                  ),
                  for (var i = 0; i < others; i++)
                    PeerStats(address: '192.0.2.2:$i'),
                ],
                activePeerAddresses: active,
                connectingPeerAddresses: const {},
              ),
            ),
          ),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    if (checked != null) {
      client.stateController.add(
        OhFetchStatus(
          ohId: const [1],
          channelId: 'c',
          success: true,
          atMs: checked.millisecondsSinceEpoch,
        ),
      );
    }
    return (channels, router);
  }

  testWidgets('facts and nodes; no address before the tap', (tester) async {
    await pump(tester);
    expect(find.text('You are connected'), findsOneWidget);
    expect(find.text('Not since the app started'), findsOneWidget);
    expect(find.text('None yet'), findsOneWidget);
    expect(find.text('Nothing'), findsOneWidget);
    expect(find.text('Connected to 1 node'), findsOneWidget);
    expect(find.text('Your mailbox'), findsOneWidget);
    expect(find.text('Very reliable'), findsOneWidget);
    expect(find.text('Answers in 38 ms'), findsOneWidget);
    expect(find.text('and 2 more'), findsOneWidget);
    expect(find.textContaining('192.0.2'), findsNothing);

    final row = find.text('Answers in 38 ms');
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.text(_address), findsOneWidget);
    expect(find.text('40 times'), findsOneWidget);
  });

  testWidgets('offline: no node counts as connected', (tester) async {
    await pump(tester, status: ConnectionStatus.offline);
    expect(find.text('You are offline'), findsOneWidget);
    expect(find.textContaining('Connected'), findsNothing);
  });

  testWidgets('connecting', (tester) async {
    await pump(tester, status: ConnectionStatus.connecting);
    expect(find.text('Connecting…'), findsOneWidget);
  });

  testWidgets('the times of the last check and the last delivery', (
    tester,
  ) async {
    final today = DateUtils.dateOnly(DateTime.now());
    await pump(
      tester,
      delivered: today,
      checked: DateTime.now().subtract(const Duration(seconds: 12)),
    );
    await tester.pumpAndSettle();
    // The wall clock runs on, also on a slow host.
    expect(
      find.textContaining(RegExp(r'^[1-5]\d seconds ago$')),
      findsOneWidget,
    );
    expect(find.text('Today, 12:00 AM'), findsOneWidget);
  });

  testWidgets('no node named yet: no number', (tester) async {
    await pump(tester, active: const {}, others: 0);
    expect(find.text('Connected'), findsOneWidget);
  });

  testWidgets('a connected node without figures', (tester) async {
    await pump(tester, active: const {'198.51.100.1:1'}, others: 0);
    expect(find.text('Unknown'), findsOneWidget);
    await tester.ensureVisible(find.text('Unknown'));
    await tester.tap(find.text('Unknown'));
    await tester.pumpAndSettle();
    expect(find.text('198.51.100.1:1'), findsOneWidget);
    expect(find.textContaining('times'), findsNothing);
  });

  testWidgets('a full snapshot does not count the rest', (tester) async {
    await pump(tester, others: 99);
    expect(find.text('and more'), findsOneWidget);
  });

  testWidgets('an expired mailbox is not tagged', (tester) async {
    await pump(tester, mailboxLeft: const Duration(seconds: -1));
    expect(find.text('Your mailbox'), findsNothing);
  });

  testWidgets('nothing is said about chats before they are loaded', (
    tester,
  ) async {
    await pump(tester, contactsLoading: true);
    expect(find.text('…'), findsOneWidget);
    expect(find.text('Nothing'), findsNothing);
    expect(find.text('Add a contact first'), findsNothing);
  });

  testWidgets('a user with groups only', (tester) async {
    const group = GroupChannelRow(
      groupId: 'g',
      label: 'Weekend hike',
      isAdmin: false,
      myMemberId: 'me',
      mySignSeed: '',
      myX25519Priv: '',
      keyEpoch: 1,
      secondAdminSuggested: false,
      isOut: false,
      hasQueued: false,
    );
    await pump(tester, contacts: [], groups: [group], waitingIn: [-1]);
    expect(find.text('Add a contact first'), findsOneWidget);
    await tester.tap(find.text('1 to Weekend hike'));
    await tester.pumpAndSettle();
    expect(find.text('chat g'), findsOneWidget);
  });

  testWidgets('one chat waiting: the tap opens it', (tester) async {
    final (channels, _) = await pump(tester, waitingIn: [0, 0]);
    await tester.tap(find.text('2 to Tom'));
    await tester.pumpAndSettle();
    expect(find.text('chat ${channels[0].id}'), findsOneWidget);
  });

  testWidgets('several chats waiting: the chat is chosen', (tester) async {
    final (channels, _) = await pump(tester, waitingIn: [0, 1, 1]);
    await tester.tap(find.text('3 in 2 chats'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mia'));
    await tester.pumpAndSettle();
    expect(find.text('chat ${channels[1].id}'), findsOneWidget);
  });

  for (final (waitingIn, tested) in [
    (<int>[], 1), // the most recent one
    (<int>[0], 0), // the one with something waiting
  ]) {
    testWidgets('test button, waiting in $waitingIn', (tester) async {
      final (channels, _) = await pump(tester, waitingIn: waitingIn);
      final button = find.text('Test the connection');
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('doctor ${channels[tested].id}'), findsOneWidget);
    });
  }

  testWidgets('without a contact the test button is off', (tester) async {
    await pump(tester, contacts: []);
    expect(find.text('Add a contact first'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
  });

  testWidgets('320 px and text scale 2: no overflow', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pump(tester, waitingIn: [0]);
    await tester.ensureVisible(find.text('Test the connection'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    final row = find.text('Answers in 38 ms');
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
