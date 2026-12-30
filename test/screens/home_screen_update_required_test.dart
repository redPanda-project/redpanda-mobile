import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/repositories/channel_repository.dart';
import 'package:redpanda/repositories/chat_state_repository.dart';
import 'package:redpanda/repositories/conversation_preview_repository.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/screens/home/home_screen.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/fake_redpanda_client.dart';

void main() {
  testWidgets('"Update required" shows while the policy says so', (
    tester,
  ) async {
    final client = FakeRedPandaClient();
    addTearDown(client.disconnect);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          redPandaClientProvider.overrideWithValue(client),
          channelsProvider.overrideWith((ref) => Stream.value(const [])),
          unusedCodesProvider.overrideWith((ref) => Stream.value(const {})),
          lastMessagesProvider.overrideWith((ref) => Stream.value(const {})),
          groupsProvider.overrideWith((ref) => Stream.value(const [])),
          groupInvitesProvider.overrideWith((ref) => Stream.value(const [])),
          channelTimesProvider.overrideWith((ref) => Stream.value(const {})),
          unreadCountsProvider.overrideWith((ref) => Stream.value(const {})),
          waitingChatsProvider.overrideWithBuild((ref, self) => const {}),
        ],
        child: const MaterialApp(home: HomeScreen()),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('Update required'), findsNothing);

    Future<void> publish({required bool updateRequired}) async {
      client.stateController.add(
        CryptoPolicyStatus(epoch: 2, updateRequired: updateRequired),
      );
      await tester.pump();
      await tester.pump();
    }

    await publish(updateRequired: true);
    expect(find.text('Update required'), findsOneWidget);
    expect(find.text('Add your first contact'), findsOneWidget);
    await publish(updateRequired: false);
    expect(find.text('Update required'), findsNothing);
  });
}
