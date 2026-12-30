import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/message_direction.dart';
import 'package:redpanda/domain/message_lifecycle.dart';
import 'package:redpanda/main.dart';
import 'package:redpanda/router.dart';
import 'package:redpanda/services/group_service.dart';
import 'package:redpanda/shared/providers.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/test_database.dart';

/// A page, and what is tapped on it to open a dialog or a menu.
typedef _Page = (String name, String location, List<Finder> taps);

Future<void> _seed(AppDatabase db) async {
  const name = 'Maximiliane Sophie';
  await db
      .into(db.users)
      .insert(UsersCompanion.insert(uuid: 'me', username: 'Alexandra Marie'));
  await db
      .into(db.channels)
      .insert(
        ChannelsCompanion.insert(
          conversationId: 'mia',
          label: name,
          encryptionKey: '00' * 32,
          authPublicKey: '00' * 32,
          channelSecret: Value('00' * 32),
          counterpartOhEndpoint: const Value('10.0.0.1:59558'),
          counterpartOhId: Value('aa' * 20),
          counterpartOhPublicKey: Value('bb' * 32),
        ),
      );
  await db
      .into(db.groupChannels)
      .insert(
        GroupChannelsCompanion.insert(
          groupId: 'hike',
          label: 'Weekend hike with everybody',
          myMemberId: 'member-me',
          mySignSeed: '00' * 32,
          myX25519Priv: '00' * 32,
          keyEpoch: const Value(1),
        ),
      );
  // With an own mailbox the status page shows all of its rows.
  await db
      .into(db.outboundHandles)
      .insert(
        OutboundHandlesCompanion.insert(
          ohId: 'cc' * 20,
          keypairBytes: Uint8List(1),
          serverEndpoint: '10.0.0.1:59558',
          expiresAt: DateTime(2100),
          conversationId: const Value('mia'),
          failedOverAt: Value(DateTime(2026, 6, 1)),
        ),
      );
  await db
      .into(db.messages)
      .insert(
        MessagesCompanion.insert(
          conversationId: 'mia',
          content: 'see you',
          timestamp: DateTime(2026, 6, 1, 18),
          status: MessageStatus.routed,
          type: 0,
          direction: const Value(MessageDirection.outgoing),
        ),
      );
  for (final (id, member, role) in [
    ('member-me', 'Alexandra Marie', 0),
    ('member-mia', name, 1),
  ]) {
    await db
        .into(db.groupMembers)
        .insert(
          GroupMembersCompanion.insert(
            groupId: 'hike',
            memberId: id,
            displayName: member,
            x25519Pub: '00' * 32,
            role: role,
          ),
        );
  }
}

final _pages = <_Page>[
  ('first start', '/onboarding', []),
  ('overview', '/', []),
  ('chat', '/chat/mia', []),
  (
    'QR code dialog',
    '/chat/mia',
    [find.byTooltip('More'), find.text('QR code')],
  ),
  (
    'change name',
    '/chat/mia',
    [find.byTooltip('More'), find.text('Change name')],
  ),
  ('message details', '/chat/mia', [find.text('see you')]),
  ('group chat', '/chat/hike', []),
  ('settings', '/settings', []),
  ('name dialog', '/settings', [find.byKey(const Key('own-name'))]),
  ('network', '/network', []),
  ('my code', '/channels/create', []),
  ('scan', '/channels/join', []),
  ('new group', '/groups/create', []),
  ('group info', '/groups/hike/info', []),
  ('rename group', '/groups/hike/info', [find.byTooltip('Rename group')]),
  (
    'member menu',
    '/groups/hike/info',
    [find.byType(PopupMenuButton<VoidCallback>)],
  ),
  ('chat status', '/channels/mia/status', []),
  ('connection doctor', '/channels/mia/doctor', []),
];

void main() {
  setUp(() {
    // The camera has no platform side here.
    for (final name in ['method', 'event', 'deviceOrientation']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            MethodChannel('dev.steenbakker.mobile_scanner/scanner/$name'),
            (_) async => null,
          );
    }
  });

  for (final brightness in Brightness.values) {
    for (final scale in [1.0, 1.3, 2.0]) {
      for (final (name, location, taps) in _pages) {
        testWidgets('$name fits 320x568, ${brightness.name}, text $scale', (
          tester,
        ) async {
          tester.view
            ..physicalSize = const Size(320, 568)
            ..devicePixelRatio = 1
            ..padding = const FakeViewPadding(top: 24, bottom: 34);
          tester.platformDispatcher
            ..platformBrightnessTestValue = brightness
            ..textScaleFactorTestValue = scale;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearAllTestValues);

          final db = createTestDatabase();
          final client = FakeRedPandaClient();
          await _seed(db);
          // The first start is shown without a name only.
          if (location == '/onboarding') await db.delete(db.users).go();

          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                dbProvider.overrideWithValue(db),
                redPandaClientProvider.overrideWithValue(client),
              ],
              child: const MyApp(),
            ),
          );
          final container = ProviderScope.containerOf(
            tester.element(find.byType(MyApp)),
          );
          Future<void> settle() async {
            for (var i = 0; i < 10; i++) {
              await tester.pump(const Duration(milliseconds: 100));
            }
          }

          await settle();
          container.read(routerProvider).go(location);
          await settle();
          for (final target in taps) {
            await tester.tap(target.first);
            await settle();
          }
          // Lists build what is further down only when they get there.
          final lists = find.byType(Scrollable);
          if (lists.evaluate().isNotEmpty) {
            for (var i = 0; i < 6; i++) {
              await tester.drag(
                lists.last,
                const Offset(0, -300),
                warnIfMissed: false,
              );
              await settle();
            }
          }
          expect(tester.takeException(), isNull);

          await tester.runAsync(container.read(groupServiceProvider).stop);
          await tester.pumpWidget(const SizedBox());
          await tester.pump(const Duration(seconds: 3));
          await client.disconnect();
          await db.close();
        });
      }
    }
  }
}
