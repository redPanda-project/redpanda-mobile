import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/repositories/channel_repository.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/screens/home/home_screen.dart';
import 'package:redpanda/shared/providers.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/test_database.dart';

void main() {
  testWidgets('a group whose invite is still open shows as the invite only', (
    tester,
  ) async {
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
          groupsProvider.overrideWith(
            (ref) => Stream.value([
              GroupChannelRow(
                groupId: groupId,
                label: 'Runde',
                isAdmin: false,
                myMemberId: 'a' * 64,
                mySignSeed: '00' * 32,
                myX25519Priv: '00' * 32,
                keyEpoch: 0,
                createdAt: DateTime(2026),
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

    expect(find.text('Runde'), findsOneWidget);
    expect(find.text('Group invite'), findsOneWidget);
    expect(find.text('Waiting for the group key…'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  });
}
