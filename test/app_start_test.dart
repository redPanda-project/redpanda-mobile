import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/main.dart';
import 'package:redpanda/repositories/channel_repository.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/services/backup_setting.dart';
import 'package:redpanda/services/channel_health.dart';
import 'package:redpanda/services/group_service.dart';
import 'package:redpanda/services/message_sync_service.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_redpanda_client.dart';
import 'helpers/test_database.dart';

class _Client extends FakeRedPandaClient {
  final List<String> calls = [];

  /// How often a state had been handed over at each connect.
  final List<int> handedAtConnect = [];

  @override
  Future<void> connect() async {
    calls.add('connect');
    handedAtConnect.add(restoredCryptoStates.length);
  }
}

void main() {
  test(
    'without a crypto state the start connects at once and nothing else',
    () {
      final client = _Client();
      connectAtStart(
        client,
        watchPolicyStatus: () => fail('the status was watched'),
        restoreCryptoState: () => fail('the stored state was asked for'),
      );
      expect(client.calls, ['connect']);
    },
  );

  test('with one the status is watched, the stored state handed over and '
      'then connected', () async {
    final client = _Client()..keepsCryptoState = true;
    final handedOver = Completer<void>();
    connectAtStart(
      client,
      watchPolicyStatus: () => client.calls.add('watch'),
      restoreCryptoState: () {
        client.calls.add('restore');
        return handedOver.future;
      },
    );
    await pumpEventQueue();
    expect(client.calls, ['watch', 'restore']);
    handedOver.complete();
    await pumpEventQueue();
    expect(client.calls, ['watch', 'restore', 'connect']);
  });

  for (final keeps in [true, false]) {
    testWidgets(
      'the app ${keeps ? 'hands the stored state over before it '
                'connects' : 'connects without handing a state over'}',
      (tester) async {
        final db = createTestDatabase();
        final client = _Client()..keepsCryptoState = keeps;
        addTearDown(() async {
          await client.disconnect();
          await db.close();
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              dbProvider.overrideWithValue(db),
              redPandaClientProvider.overrideWithValue(client),
              channelsProvider.overrideWith((ref) => Stream.value(const [])),
            ],
            child: const MyApp(),
          ),
        );
        await tester.pump();

        expect(client.handedAtConnect, [keeps ? 1 : 0]);
        expect(client.restoredCryptoStates, hasLength(keeps ? 1 : 0));

        // the app has no end of its own for the group retries
        final groups = ProviderScope.containerOf(
          tester.element(find.byType(MyApp)),
        ).read(groupServiceProvider);
        // outside the fake clock, where cancelling a subscription ends
        await tester.runAsync(groups.stop);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 3));
      },
    );
  }

  test('the one restore of the start brings the stored groups back', () async {
    final db = createTestDatabase();
    final client = _Client();
    final container = ProviderContainer(
      overrides: [
        dbProvider.overrideWithValue(db),
        redPandaClientProvider.overrideWithValue(client),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await client.disconnect();
      await db.close();
    });
    await container
        .read(groupRepositoryProvider)
        .insertGroup(
          groupId: 'a' * 64,
          label: 'Group',
          isAdmin: false,
          myMemberId: 'b' * 64,
          mySignSeed: '01' * 32,
          myX25519Priv: '02' * 32,
          keyEpoch: 0,
          members: const [],
        );

    await container.read(messageSyncServiceProvider).restorePersistedState();

    expect(client.registeredGroups.single.groupId, 'a' * 64);
  });

  testWidgets('the backup marks are set at the start and again when the app '
      'goes to the background', (tester) async {
    SharedPreferences.setMockInitialValues({BackupSetting.key: false});
    final marks = <String>[];
    final db = createTestDatabase();
    final client = _Client();
    addTearDown(() async {
      await client.disconnect();
      await db.close();
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dbProvider.overrideWithValue(db),
          redPandaClientProvider.overrideWithValue(client),
          channelsProvider.overrideWith((ref) => Stream.value(const [])),
          backupSettingProvider.overrideWithValue(
            BackupSetting(
              documents: () async => Directory('docs'),
              support: () async => Directory('support'),
              exclude: (path, excluded) => marks.add('$path $excluded'),
            ),
          ),
        ],
        child: const MyApp(),
      ),
    );
    await tester.pump();
    expect(marks, contains('docs/redpanda_db.sqlite true'));

    marks.clear();
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    expect(marks, contains('docs/redpanda_db.sqlite true'));

    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    final container = ProviderScope.containerOf(
      tester.element(find.byType(MyApp)),
    );
    await tester.runAsync(container.read(groupServiceProvider).stop);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('a mailbox check is kept from the start on', (tester) async {
    final db = createTestDatabase();
    final client = _Client();
    addTearDown(() async {
      await client.disconnect();
      await db.close();
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dbProvider.overrideWithValue(db),
          redPandaClientProvider.overrideWithValue(client),
          channelsProvider.overrideWith((ref) => Stream.value(const [])),
        ],
        child: const MyApp(),
      ),
    );
    await tester.pump();
    client.stateController.add(
      const OhFetchStatus(ohId: [1], channelId: 'c', success: true, atMs: 1),
    );
    await tester.pump();

    final container = ProviderScope.containerOf(
      tester.element(find.byType(MyApp)),
    );
    expect(container.read(channelFetchInfoProvider)['c']?.lastOkAt, isNotNull);

    await tester.runAsync(container.read(groupServiceProvider).stop);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  });
}
