import 'dart:math';

import 'package:drift/drift.dart' show Value;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/message_direction.dart';
import 'package:redpanda/domain/message_lifecycle.dart';
import 'package:redpanda/main.dart';
import 'package:redpanda/router.dart';
import 'package:redpanda/screens/pairing/aurora_sky.dart';
import 'package:redpanda/screens/pairing/words_screen.dart';
import 'package:redpanda/services/contact_code_service.dart';
import 'package:redpanda/services/pairing_service.dart';
import 'package:redpanda/services/group_service.dart';
import 'package:redpanda/shared/providers.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/test_database.dart';

/// A page, what is tapped on it to open a dialog or a menu, what has to be
/// there then, and what has to be there once scrolled to the end.
typedef _Page = (
  String name,
  String location,
  List<Finder> taps,
  Finder here,
  Finder end,
);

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
          keypairBytes: Uint8List(32),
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
          routedAt: Value(DateTime(2026, 6, 1, 18, 1)),
          messageId: Value('ab' * 16),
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
  (
    'first start',
    '/onboarding',
    [],
    find.text('What is your name?'),
    find.text('Get Started'),
  ),
  (
    'overview',
    '/',
    [],
    find.text('Weekend hike with everybody'),
    find.textContaining('Maximiliane'),
  ),
  ('chat', '/chat/mia', [], find.text('see you'), find.text('see you')),
  (
    'QR code dialog',
    '/chat/mia',
    [find.byTooltip('More'), find.text('QR code')],
    find.text('Scan this QR code to join the chat'),
    find.text('Close'),
  ),
  (
    'change name',
    '/chat/mia',
    [find.byTooltip('More'), find.text('Change name')],
    find.text('Name of your contact'),
    find.text('Save'),
  ),
  (
    'message details',
    '/chat/mia',
    [find.text('see you')],
    find.text('Written'),
    find.text('Written'),
  ),
  (
    // Opened with a long press.
    'message menu',
    '/chat/mia',
    [find.text('see you')],
    find.text('Reply'),
    find.text('Info'),
  ),
  (
    'words',
    '/channels/mia/words',
    [],
    find.text('Yes, the same'),
    find.text('No, it is different'),
  ),
  (
    'different words',
    '/channels/mia/words',
    [find.text('No, it is different')],
    find.text('Do not write anything yet'),
    find.text('Look again'),
  ),
  (
    'words waiting',
    '/channels/mia/words',
    [],
    find.text('Code scanned'),
    find.text('Go to my chats'),
  ),
  (
    'words failed',
    '/channels/mia/words',
    [],
    find.text('The words could not be compared'),
    find.text('Go to my chats'),
  ),
  (
    'name after the words',
    '/channels/mia/words',
    [find.text('Yes, the same')],
    find.text('Who scanned your code?'),
    find.text('Save'),
  ),
  (
    'group chat',
    '/chat/hike',
    [],
    find.textContaining('Weekend hike'),
    find.textContaining('Weekend hike'),
  ),
  (
    'settings',
    '/settings',
    [],
    find.byKey(const Key('own-name')),
    find.text('Source code'),
  ),
  (
    'name dialog',
    '/settings',
    [find.byKey(const Key('own-name'))],
    find.text('Your name'),
    find.text('Save'),
  ),
  (
    'network',
    '/network',
    [],
    find.text('Network'),
    find.text('Test the connection'),
  ),
  (
    'my code',
    '/channels/create',
    [],
    find.text('New contact'),
    find.text('New code'),
  ),
  ('scan', '/channels/join', [], find.text('New contact'), find.text('Scan')),
  (
    'new group',
    '/groups/create',
    [],
    find.text('Group name'),
    find.text('Create group'),
  ),
  (
    'group info',
    '/groups/hike/info',
    [],
    find.text('2 members'),
    find.text('Leave group'),
  ),
  (
    'rename group',
    '/groups/hike/info',
    [find.byTooltip('Rename group')],
    find.text('Rename group'),
    find.text('Rename'),
  ),
  (
    'member menu',
    '/groups/hike/info',
    [find.byType(PopupMenuButton<VoidCallback>)],
    find.text('Make admin'),
    find.text('Remove from group'),
  ),
  (
    'chat status',
    '/channels/mia/status',
    [],
    find.text('Network'),
    find.text('Connection doctor'),
  ),
  (
    'connection doctor',
    '/channels/mia/doctor',
    [],
    find.textContaining('Each stage runs'),
    find.text('Loopback self-test'),
  ),
];

/// What a page only shows on its way down.
final _onTheWay = <String, List<Finder>>{
  'chat status': [
    find.textContaining('Mailbox on '),
    find.text('Loopback test'),
    find.text('Run'),
  ],
  'connection doctor': [find.text('Host node reachable')],
};

void main() {
  tearDown(AuroraSky.resetLoader);
  setUp(() {
    // Drawing the program in software takes seconds for each frame.
    AuroraSky.load = (_) async => throw StateError('not in this test');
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
      for (final (name, location, taps, here, end) in _pages) {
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
          // A tap that hits nothing fails.
          WidgetController.hitTestWarningShouldBeFatal = true;
          addTearDown(
            () => WidgetController.hitTestWarningShouldBeFatal = false,
          );
          addTearDown(tester.platformDispatcher.clearAllTestValues);

          final db = createTestDatabase();
          final client = FakeRedPandaClient();
          await _seed(db);
          // The one who showed the code asks who used it.
          if (name == 'name after the words') {
            await (db.update(db.channels)).write(
              ChannelsCompanion(
                label: const Value(unnamedContact),
                authPrivateKey: Value('00' * 32),
              ),
            );
          }
          // The first start is shown without a name only.
          if (location == '/onboarding') await db.delete(db.users).go();

          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                dbProvider.overrideWithValue(db),
                redPandaClientProvider.overrideWithValue(client),
                pairingViewProvider('mia').overrideWith(
                  (_) => Stream.value(switch (name) {
                    'words waiting' => const PairingWaiting(),
                    'words failed' => const PairingFailed(),
                    _ => PairingWords(
                      const ['umbrella', 'blanket', 'sandwich', 'mountain'],
                      Uint8List(16),
                      compared: false,
                    ),
                  }),
                ),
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
            await tester.ensureVisible(target.first);
            await settle();
            await (name == 'message menu'
                ? tester.longPress(target.first)
                : tester.tap(target.first));
            await settle();
          }
          expect(here, findsWidgets);
          final missing = [...?_onTheWay[name]];
          void look() => missing.removeWhere((f) => f.evaluate().isNotEmpty);
          // The scrollable of the page, or of the dialog or menu on top of
          // it, not the one inside a text.
          final inText = find.descendant(
            of: find.byType(EditableText),
            matching: find.byType(Scrollable),
          );
          final inTextElements = inText.evaluate().toSet();
          final lists = find
              .byType(Scrollable)
              .evaluate()
              .where((e) => !inTextElements.contains(e))
              .toList();
          if (lists.isNotEmpty) {
            final position =
                ((lists.last as StatefulElement).state as ScrollableState)
                    .position;
            look();
            // In steps: lists build what is further down only on the way.
            for (var i = 0; position.pixels < position.maxScrollExtent; i++) {
              expect(i, lessThan(40), reason: 'the end is not reached');
              position.jumpTo(
                min(position.pixels + 200, position.maxScrollExtent),
              );
              await tester.pump(const Duration(milliseconds: 100));
              look();
            }
            await settle();
          }
          look();
          expect(missing, isEmpty);
          expect(end, findsWidgets);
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
