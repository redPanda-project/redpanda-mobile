import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/repositories/channel_repository.dart';
import 'package:redpanda/domain/message_direction.dart';
import 'package:redpanda/domain/message_lifecycle.dart';
import 'package:redpanda/screens/home/home_screen.dart';
import 'package:redpanda/services/channel_health.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda/shared/widgets/glass_surface.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/fake_redpanda_client.dart';
import '../helpers/test_database.dart';

void main() {
  late AppDatabase db;
  late FakeRedPandaClient client;

  setUp(() {
    db = createTestDatabase();
    client = FakeRedPandaClient();
  });

  tearDown(() async {
    await client.disconnect();
    await db.close();
  });

  /// Adds a channel and returns its id (derived from its key, as in the app).
  Future<String> channel(WidgetTester tester, String label, int n) async {
    return (await tester.runAsync(() async {
      final channel = await Channel.fromSecret(
        label,
        List.filled(32, n),
        isCreator: true,
      );
      await DriftChannelRepository(db).addChannel(channel);
      return channel.id;
    }))!;
  }

  Future<void> group(String id, String label, {int keyEpoch = 1}) async {
    await db
        .into(db.groupChannels)
        .insert(
          GroupChannelsCompanion.insert(
            groupId: id,
            label: label,
            myMemberId: 'me',
            mySignSeed: '00' * 32,
            myX25519Priv: '00' * 32,
            keyEpoch: Value(keyEpoch),
          ),
        );
  }

  Future<void> message(
    String conversation,
    String content,
    int minute, {
    bool mine = false,
    String? from,
  }) => db
      .into(db.messages)
      .insert(
        MessagesCompanion.insert(
          conversationId: conversation,
          content: content,
          timestamp: DateTime(2026, 1, 1, 12, minute),
          status: mine ? MessageStatus.sent : MessageStatus.received,
          type: 0,
          senderMemberId: Value(from),
          direction: Value(
            mine ? MessageDirection.outgoing : MessageDirection.incoming,
          ),
        ),
      );

  Future<void> pumpHome(WidgetTester tester) async {
    // The glass tiles report a debug-only note about their ink; not the
    // subject here.
    final report = FlutterError.onError;
    FlutterError.onError = (details) {
      if (!'${details.exception}'.contains('ink splashes')) {
        report?.call(details);
      }
    };
    addTearDown(() => FlutterError.onError = report);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dbProvider.overrideWithValue(db),
          redPandaClientProvider.overrideWithValue(client),
          channelHealthProvider.overrideWith(
            (ref, id) => const ChannelHealth(ChannelHealthLevel.healthy, []),
          ),
        ],
        child: const MaterialApp(home: HomeScreen()),
      ),
    );
    // Let the streams deliver, then settle.
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  }

  testWidgets('a change line as last line reads as text, with the names of '
      'the group', (tester) async {
    await group('group-1', 'Hikers');
    await db
        .into(db.groupMembers)
        .insert(
          GroupMembersCompanion.insert(
            groupId: 'group-1',
            memberId: 'ben-id',
            displayName: 'Ben',
            x25519Pub: '00' * 32,
            role: 1,
          ),
        );
    await db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            conversationId: 'group-1',
            content:
                '{"by":"ben-id","added":[["nora-id","Nora"]],'
                '"admin":[["me","Me"]]}',
            timestamp: DateTime(2026, 1, 1, 12),
            status: MessageStatus.received,
            type: MessageType.groupChange,
            direction: const Value(MessageDirection.incoming),
          ),
        );

    await pumpHome(tester);

    expect(find.text('Ben added Nora, Ben made you an admin'), findsOneWidget);
    expect(find.textContaining('{'), findsNothing);
    await unmount(tester);
  });

  testWidgets('rows show the last message: theirs, own, from a group member, '
      'or a hint', (tester) async {
    final mia = await channel(tester, 'Mia', 1);
    final ben = await channel(tester, 'Ben', 2);
    await channel(tester, 'Newcomer', 3);
    await group('group-1', 'Hikers');
    await group('group-2', 'Locked', keyEpoch: 0);
    await db
        .into(db.groupMembers)
        .insert(
          GroupMembersCompanion.insert(
            groupId: 'group-1',
            memberId: 'ben-id',
            displayName: 'Ben',
            x25519Pub: '00' * 32,
            role: 1,
          ),
        );
    await message(mia, 'old', 1);
    await message(mia, 'See you soon', 2);
    await message(ben, 'On my way', 3, mine: true);
    await message('group-1', 'Bring\na   towel', 4, from: 'ben-id');

    await pumpHome(tester);

    expect(find.text('See you soon'), findsOneWidget);
    expect(find.text('old'), findsNothing);
    expect(find.text('You: On my way'), findsOneWidget);
    expect(find.text('Ben: Bring a towel'), findsOneWidget);
    expect(find.text('No messages yet'), findsOneWidget);
    expect(find.text('Waiting for the group key…'), findsOneWidget);
    expect(find.text('Private Channel'), findsNothing);
    await unmount(tester);
  });

  testWidgets('the creator of a group, listed as "Me", is not called so', (
    tester,
  ) async {
    await group('group-1', 'Hikers');
    await db
        .into(db.groupMembers)
        .insert(
          GroupMembersCompanion.insert(
            groupId: 'group-1',
            memberId: 'first-id',
            displayName: 'Me',
            x25519Pub: '00' * 32,
            role: 0,
          ),
        );
    await message('group-1', 'hello', 1, from: 'first-id');

    await pumpHome(tester);

    expect(find.text('Admin: hello'), findsOneWidget);
    expect(find.textContaining('Me:'), findsNothing);
    await unmount(tester);
  });

  testWidgets('a long message is cut to one line', (tester) async {
    final mia = await channel(tester, 'Mia', 1);
    await message(mia, 'word ' * 100, 1);

    await pumpHome(tester);

    final text = tester.widget<Text>(find.textContaining('word word'));
    expect(text.maxLines, 1);
    expect(text.overflow, TextOverflow.ellipsis);
    expect(
      tester.getSize(find.textContaining('word word')).height,
      lessThan(30),
    );
    await unmount(tester);
  });

  for (final inset in [0.0, 34.0]) {
    testWidgets('the last row keeps clear of the floating bar with a bottom '
        'inset of $inset', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 800);
      tester.view.padding = FakeViewPadding(bottom: inset);
      tester.view.viewPadding = FakeViewPadding(bottom: inset);
      addTearDown(tester.view.reset);
      for (var i = 0; i < 12; i++) {
        await channel(tester, 'Chat $i', i + 1);
      }

      await pumpHome(tester);
      await tester.drag(find.byType(ListView), const Offset(0, -3000));
      await tester.pump();

      final bar = find.ancestor(
        of: find.byTooltip('Create channel'),
        matching: find.byType(GlassSurface),
      );
      final lastRow = find.ancestor(
        of: find.text('Chat 11'),
        matching: find.byType(GlassSurface),
      );
      expect(
        tester.getTopLeft(bar).dy - tester.getBottomLeft(lastRow).dy,
        inInclusiveRange(8, 40),
      );
      await unmount(tester);
    });
  }
}
