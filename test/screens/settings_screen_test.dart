import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/repositories/profile_repository.dart';
import 'package:redpanda/screens/settings/settings_screen.dart';
import 'package:redpanda/services/backup_setting.dart';
import 'package:redpanda/services/crash_reports.dart';
import 'package:redpanda/services/field_diagnostics.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/fake_redpanda_client.dart';

class _Profile implements ProfileRepository {
  final _changes = StreamController<String?>.broadcast();
  String name = 'Mia';

  @override
  Future<String?> ownName() async => name;

  @override
  Stream<String?> watchOwnName() async* {
    yield name;
    yield* _changes.stream;
  }

  @override
  Future<void> setOwnName(String value) async => _changes.add(name = value);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Without files: only what the page reads and sets.
class _Diagnostics extends FieldDiagnosticsService {
  String name = '';
  bool on = false;
  final _updates = StreamController<void>.broadcast();

  @override
  bool get available => true;

  @override
  bool get enabled => on;

  @override
  Stream<void> get changes => _updates.stream;

  @override
  Future<void> setEnabled(bool value) async {
    on = value;
    _updates.add(null);
  }

  @override
  String get deviceName => name;

  @override
  Future<void> setDeviceName(String value) async => name = value;
}

class _Backup extends BackupSetting {
  bool on = true;
  bool fails = false;

  @override
  Future<bool> included() async => on;

  @override
  Future<void> setIncluded(bool value) async {
    if (fails) throw StateError('not stored');
    on = value;
  }
}

void main() {
  late _Profile profile;
  late _Diagnostics diagnostics;

  late _Backup backup;

  setUp(() {
    backup = _Backup();
    profile = _Profile();
    diagnostics = _Diagnostics();
  });

  Future<void> pump(
    WidgetTester tester, {
    ConnectionStatus status = ConnectionStatus.connected,
    Set<String> active = const {'a:1'},
  }) async {
    final client = FakeRedPandaClient();
    addTearDown(client.disconnect);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          redPandaClientProvider.overrideWithValue(client),
          profileRepositoryProvider.overrideWithValue(profile),
          backupSettingProvider.overrideWithValue(backup),
          fieldDiagnosticsServiceProvider.overrideWithValue(diagnostics),
          crashReportServiceProvider.overrideWithValue(
            CrashReportService(
              releaseMode: false,
              read: () async => null,
              write: (_) async => true,
            ),
          ),
          connectionStatusProvider.overrideWith((ref) => Stream.value(status)),
          peerStatsSnapshotProvider.overrideWith(
            (ref) => Stream.value(
              PeerStatsSnapshot(
                allPeers: const [],
                activePeerAddresses: active,
                connectingPeerAddresses: const {},
              ),
            ),
          ),
        ],
        child: const MaterialApp(home: SettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('the own name is changed in a dialog with the limit', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('Connected to 1 node'), findsOneWidget);
    await tester.tap(find.byKey(const Key('own-name')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'a' * 17);
    await tester.pump();
    expect(find.textContaining('Too long'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(profile.name, 'Mia');
    await tester.enterText(find.byType(TextField), ' Nora ');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(profile.name, 'Nora');
    expect(find.text('Nora'), findsOneWidget);
  });

  testWidgets('the connection in words', (tester) async {
    await pump(tester, status: ConnectionStatus.connecting);
    expect(find.text('Connecting…'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await pump(tester, active: const {});
    expect(find.text('Connected'), findsOneWidget);
  });

  testWidgets('a tap on the text of diagnostics shows what is sent', (
    tester,
  ) async {
    await pump(tester);
    diagnostics.on = true;
    final text = find.textContaining('with ids and addresses');
    await tester.ensureVisible(text);
    await tester.tap(text);
    await tester.pumpAndSettle();
    expect(find.textContaining('mailbox ids, message ids'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(diagnostics.on, isTrue);
  });

  testWidgets('diagnostics are switched on after the full text only', (
    tester,
  ) async {
    await pump(tester);
    final toggle = find.byKey(const Key('field-diagnostics-switch'));
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.textContaining('mailbox ids, message ids'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(diagnostics.on, isFalse);
    expect(tester.widget<Switch>(toggle).value, isFalse);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Turn on'));
    await tester.pumpAndSettle();
    expect(diagnostics.on, isTrue);
    expect(tester.widget<Switch>(toggle).value, isTrue);

    // Switching off asks nothing.
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(diagnostics.on, isFalse);
  });

  testWidgets('the name of this device', (tester) async {
    await pump(tester);
    final row = find.byKey(const Key('field-diagnostics-device-name'));
    await tester.scrollUntilVisible(row, 100);
    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Mi 10');
    await tester.tap(find.text('Save'));
    await tester.pump();
    expect(diagnostics.name, 'Mi 10');
  });

  final backupSwitch = find.widgetWithText(
    SwitchListTile,
    'Include chats in iPhone backup',
  );

  testWidgets('the iPhone has the backup switch, on at first', (tester) async {
    await pump(tester);
    expect(
      find.text('Whoever can open the backup can read them.'),
      findsOneWidget,
    );
    expect(tester.widget<SwitchListTile>(backupSwitch).value, isTrue);

    await tester.ensureVisible(backupSwitch);
    await tester.tap(backupSwitch);
    await tester.pumpAndSettle();
    expect(backup.on, isFalse);
    expect(tester.widget<SwitchListTile>(backupSwitch).value, isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('a backup switch which cannot be stored says so and stays', (
    tester,
  ) async {
    backup.fails = true;
    await pump(tester);
    await tester.ensureVisible(backupSwitch);
    await tester.tap(backupSwitch);
    await tester.pumpAndSettle();
    expect(find.text('Could not save this.'), findsOneWidget);
    expect(tester.widget<SwitchListTile>(backupSwitch).value, isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('Android has no backup switch', (tester) async {
    await pump(tester);
    expect(backupSwitch, findsNothing);
  });

  testWidgets('tapping the source code copies the address', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await pump(tester);
    await tester.ensureVisible(find.text('Source code'));
    await tester.tap(find.text('Source code'));
    await tester.pumpAndSettle();
    expect(copied, 'https://github.com/redPanda-project/redpanda-mobile');
    expect(find.text('Link copied'), findsOneWidget);
  });

  testWidgets(
    '320 px and text scale 2: no overflow',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pump(tester);
      await tester.ensureVisible(find.text('Source code'));
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );
}
