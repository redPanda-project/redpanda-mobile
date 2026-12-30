import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/repositories/channel_repository.dart';
import 'package:redpanda/repositories/chat_state_repository.dart';
import 'package:redpanda/repositories/conversation_preview_repository.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/screens/home/home_screen.dart';
import 'package:redpanda/screens/settings/settings_screen.dart';
import 'package:redpanda/services/crash_reports.dart';
import 'package:redpanda/services/sign_service.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/fake_redpanda_client.dart';

/// The switches of the signs are not what these tests are about.
class _NoSwitches extends SignSwitchesNotifier {
  @override
  SignSwitches? build() => null;
}

void main() {
  tearDown(RpDiag.resetForTesting);

  CrashReportService newService({
    bool releaseMode = true,
    String? stored,
    bool writes = true,
  }) {
    var value = stored;
    return CrashReportService(
      releaseMode: releaseMode,
      read: () async => value,
      write: (v) async {
        if (writes) value = v;
        return writes;
      },
    );
  }

  Future<void> pump(
    WidgetTester tester,
    CrashReportService service, {
    Widget screen = const HomeScreen(),
    List<Channel> channels = const [],
  }) async {
    await service.init();
    final client = FakeRedPandaClient();
    addTearDown(client.disconnect);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          signSwitchesProvider.overrideWith(_NoSwitches.new),
          crashReportServiceProvider.overrideWithValue(service),
          redPandaClientProvider.overrideWithValue(client),
          channelsProvider.overrideWith((ref) => Stream.value(channels)),
          unusedCodesProvider.overrideWith((ref) => Stream.value(const {})),
          lastMessagesProvider.overrideWith((ref) => Stream.value(const {})),
          groupsProvider.overrideWith((ref) => Stream.value(const [])),
          groupInvitesProvider.overrideWith((ref) => Stream.value(const [])),
          channelTimesProvider.overrideWith((ref) => Stream.value(const {})),
          unreadCountsProvider.overrideWith((ref) => Stream.value(const {})),
          waitingChatsProvider.overrideWithBuild((ref, self) => const {}),
          ownNameProvider.overrideWith((ref) => Stream.value('Mia')),
          peerStatsSnapshotProvider.overrideWith(
            (ref) => Stream.value(
              PeerStatsSnapshot(
                allPeers: const [],
                activePeerAddresses: const {},
                connectingPeerAddresses: const {},
              ),
            ),
          ),
        ],
        child: MaterialApp(home: screen),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  final card = find.text('Send crash reports?');
  final accept = find.byKey(const Key('crash-report-accept'));
  final decline = find.byKey(const Key('crash-report-decline'));
  final toggle = find.byKey(const Key('crash-report-switch'));

  testWidgets('not asked: the card shows with two equal buttons', (
    tester,
  ) async {
    await pump(tester, newService());
    expect(card, findsOneWidget);
    expect(find.text('Add your first contact'), findsOneWidget);
    expect(tester.widget(accept), isA<OutlinedButton>());
    expect(tester.widget(decline), isA<OutlinedButton>());
    expect(tester.getSize(accept), tester.getSize(decline));
  });

  for (final stored in ['yes', 'no']) {
    testWidgets('answered $stored: no card', (tester) async {
      await pump(tester, newService(stored: stored));
      expect(card, findsNothing);
    });
  }

  testWidgets('a build that cannot report: no card', (tester) async {
    await pump(tester, newService(releaseMode: false));
    expect(card, findsNothing);
  });

  for (final (button, answer) in [
    (accept, CrashReportConsent.granted),
    (decline, CrashReportConsent.denied),
  ]) {
    testWidgets('${answer.name}: stored, card gone for good', (tester) async {
      final service = newService();
      await pump(tester, service);
      await tester.tap(button);
      await tester.pump();
      await tester.pump();
      expect(service.consent, answer);
      expect(card, findsNothing);
      await tester.pumpWidget(const SizedBox());
      await pump(tester, service);
      expect(card, findsNothing);
    });
  }

  testWidgets('a failed write keeps the question open and says so', (
    tester,
  ) async {
    final service = newService(writes: false);
    await pump(tester, service);
    await tester.tap(accept);
    await tester.pump();
    await tester.pump();
    expect(card, findsOneWidget);
    expect(find.textContaining('could not be saved'), findsOneWidget);
    expect(service.allowsSending, isFalse);
  });

  for (final channels in [
    <Channel>[],
    [
      const Channel(
        label: 'Runde',
        channelSecret: [],
        encryptionKey: [],
        authPublicKey: [],
      ),
    ],
  ]) {
    testWidgets('320 px and text scale 2, ${channels.length} channels: '
        'no overflow', (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final service = newService();
      // The channel tile reports a debug-only note about its ink, which
      // is there without the card too. Everything else, overflows
      // included, still fails the test.
      final report = FlutterError.onError;
      FlutterError.onError = (details) {
        if (!'${details.exception}'.contains('ink splashes')) {
          report?.call(details);
        }
      };
      await pump(tester, service, channels: channels);
      expect(card, findsOneWidget);
      // Clear of the floating action capsule at the bottom.
      await Scrollable.ensureVisible(tester.element(decline), alignment: 0.5);
      await tester.pump();
      await tester.tap(decline);
      await tester.pump();
      await tester.pump();
      expect(service.consent, CrashReportConsent.denied);
      // Ends the timers of the channel tile.
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
      FlutterError.onError = report;
    });
  }

  for (final network in ['testnet', 'mainnet']) {
    testWidgets('settings on $network: the switch changes the answer', (
      tester,
    ) async {
      RpDiag.networkId = network;
      final service = newService(stored: 'no');
      await pump(tester, service, screen: const SettingsScreen());
      expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
      await tester.tap(toggle);
      await tester.pump();
      await tester.pump();
      expect(service.consent, CrashReportConsent.granted);
      expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
      await tester.tap(toggle);
      await tester.pump();
      await tester.pump();
      expect(service.consent, CrashReportConsent.denied);
      expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    });
  }

  testWidgets('settings: a failed write says so', (tester) async {
    await pump(
      tester,
      newService(stored: 'no', writes: false),
      screen: const SettingsScreen(),
    );
    await tester.tap(toggle);
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Could not save your choice'), findsOneWidget);
  });

  testWidgets('settings in a build that cannot report: inactive', (
    tester,
  ) async {
    await pump(
      tester,
      newService(releaseMode: false, stored: 'yes'),
      screen: const SettingsScreen(),
    );
    final tile = tester.widget<SwitchListTile>(toggle);
    expect(tile.value, isFalse);
    expect(tile.onChanged, isNull);
    expect(find.textContaining('release builds only'), findsOneWidget);
  });
}
