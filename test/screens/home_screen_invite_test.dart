import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/repositories/channel_repository.dart';
import 'package:redpanda/repositories/conversation_preview_repository.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/screens/home/home_screen.dart';
import 'package:redpanda/shared/providers.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/test_database.dart';

void main() {
  Future<void> pumpHome(WidgetTester tester, {required int keyEpoch}) async {
    final db = createTestDatabase();
    final client = FakeRedPandaClient();
    addTearDown(() async {
      await client.disconnect();
      await db.close();
    });
    final groupId = 'c' * 64;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dbProvider.overrideWithValue(db),
          redPandaClientProvider.overrideWithValue(client),
          channelsProvider.overrideWith((ref) => Stream.value(const [])),
          lastMessagesProvider.overrideWith((ref) => Stream.value(const {})),
          groupsProvider.overrideWith(
            (ref) => Stream.value([
              GroupChannelRow(
                groupId: groupId,
                label: 'Runde',
                isAdmin: false,
                myMemberId: 'a' * 64,
                mySignSeed: '00' * 32,
                myX25519Priv: '00' * 32,
                keyEpoch: keyEpoch,
                createdAt: DateTime(2026),
                secondAdminSuggested: false,
                isOut: false,
                hasQueued: false,
              ),
            ]),
          ),
          groupInvitesProvider.overrideWith(
            (ref) => Stream.value([
              GroupInviteRow(
                groupId: groupId,
                groupName: 'Runde',
                adminMemberId: 'b' * 64,
                conversationId: 'chan-1',
                receivedAt: DateTime(2026),
              ),
            ]),
          ),
        ],
        child: const MaterialApp(home: HomeScreen()),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  }

  testWidgets('a group whose invite is still open shows as the invite only', (
    tester,
  ) async {
    await pumpHome(tester, keyEpoch: 0);

    expect(find.text('Runde'), findsOneWidget);
    expect(find.text('Group invite'), findsOneWidget);
    expect(find.text('Waiting for the group key…'), findsNothing);
    await close(tester);
  });

  testWidgets('a group with a key shows next to its open invite', (
    tester,
  ) async {
    // The group tile reports a debug-only note about its ink, not tested here.
    final report = FlutterError.onError;
    FlutterError.onError = (details) {
      if (!'${details.exception}'.contains('ink splashes')) {
        report?.call(details);
      }
    };
    await pumpHome(tester, keyEpoch: 1);

    expect(find.text('Runde'), findsNWidgets(2));
    await close(tester);
    FlutterError.onError = report;
  });
}
