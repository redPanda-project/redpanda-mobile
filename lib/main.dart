import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:redpanda/repositories/channel_repository.dart';
import 'package:redpanda/router.dart';
import 'package:redpanda/services/crash_reports.dart';
import 'package:redpanda/services/field_diagnostics.dart';
import 'package:redpanda/services/field_logging.dart';
import 'package:redpanda/services/foreground_service.dart';
import 'package:redpanda/services/group_service.dart';
import 'package:redpanda/services/message_sync_service.dart';
import 'package:redpanda/services/outbox_service.dart';
import 'package:redpanda/shared/providers.dart';
import 'package:redpanda/shared/widgets/new_message_host.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // T17: restore the opt-in logcat sink before the client's first logs.
  try {
    await FieldLogging.init();
  } catch (e) {
    debugPrint('Failed to restore field logging setting: $e');
  }
  // T180: restore the diagnostics switch before the network client exists,
  // so the worker is switched on before its first connection events.
  try {
    await FieldDiagnosticsService.instance.init();
  } catch (e) {
    debugPrint('Failed to restore field diagnostics setting: $e');
  }
  final crashReports = CrashReportService.instance;
  await crashReports.init();
  RpDiag.emit(DiagEvt.appLifecycle, {DiagKey.state: 'start'});
  // Debug and profile runs (dev, E2E gate) report errors locally only;
  // Sentry runs in field release builds.
  if (crashReports.available) await startSentry(crashReports);
  runApp(const ProviderScope(child: MyApp()));
}

/// RedPanda seed color: a warm rust tone (the app's namesake). Feeds
/// `ColorScheme.fromSeed` so every derived surface/container color stays
/// harmonized instead of the previous unthemed Material pink default.
const _seedColor = Color(0xFFB1502C);

/// Shared shape/chrome tokens across light and dark: transparent app bars
/// (the glass chrome screens draw their own translucent bar; other screens
/// get a flat borderless one, which reads as intentionally minimal rather
/// than unstyled), pill-shaped inputs, and generous corner radii to match
/// the floating-capsule chrome used on the home and chat screens.
ThemeData _buildTheme(Brightness brightness) {
  final colorScheme = ColorScheme.fromSeed(
    seedColor: _seedColor,
    brightness: brightness,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: colorScheme,
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: colorScheme.surfaceContainerHighest,
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(999),
        borderSide: BorderSide.none,
      ),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: colorScheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    listTileTheme: ListTileThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: const StadiumBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      ),
    ),
  );
}

/// The first connection of a start. A client that keeps a crypto state is
/// handed the stored one before, and its policy status is watched from before
/// that; otherwise neither is touched.
void connectAtStart(
  RedPandaClient client, {
  required void Function() watchPolicyStatus,
  required Future<void> Function() restoreCryptoState,
}) {
  if (!client.keepsCryptoState) {
    // Synchronous connection trigger (KeyPair gen is now fast)
    client.connect();
    return;
  }
  watchPolicyStatus();
  unawaited(restoreCryptoState().then((_) => client.connect()));
}

class MyApp extends ConsumerStatefulWidget {
  const MyApp({super.key});

  @override
  ConsumerState<MyApp> createState() => _MyAppState();
}

class _MyAppState extends ConsumerState<MyApp> {
  @override
  void initState() {
    super.initState();
    connectAtStart(
      ref.read(redPandaClientProvider),
      watchPolicyStatus: () => _cryptoStatus = ref.listenManual(
        cryptoPolicyStatusProvider,
        (_, _) {},
      ),
      restoreCryptoState: () =>
          ref.read(messageSyncServiceProvider).restoreCryptoState(),
    );
    // T180: net.ifaces snapshots on every connected/disconnected change.
    ref
        .read(fieldDiagnosticsServiceProvider)
        .attachConnectionStatus(
          ref.read(redPandaClientProvider).connectionStatus,
        );

    // MS02: persist incoming messages/cursors, restore OHs, retry sends
    final syncService = ref.read(messageSyncServiceProvider);
    syncService.start();
    unawaited(
      syncService.restorePersistedState().catchError(
        (Object e) => debugPrint('Failed to restore persisted OH state: $e'),
      ),
    );

    // MS08: handshake handling + restore persisted groups into the client
    final groupService = ref.read(groupServiceProvider);
    groupService.start();
    unawaited(
      groupService.restorePersistedGroups().catchError(
        (Object e) => debugPrint('Failed to restore persisted groups: $e'),
      ),
    );
    // Also re-queues what the previous process left `sent` (TD137).
    ref.read(outboxServiceProvider).start();

    // T16: keep the process (and with it the network isolate) alive in the
    // background on Android once there is at least one channel to receive
    // for; stop when the last channel is gone.
    _channelsSubscription = ref.listenManual(
      channelsProvider,
      fireImmediately: true,
      (_, next) {
        final channels = next.value;
        if (channels == null) return;
        unawaited(_foregroundService.setEnabled(channels.isNotEmpty));
      },
    );

    // Lifecycle listener
    _lifecycleListener = AppLifecycleListener(onStateChange: _onStateChanged);
  }

  final _foregroundService = ForegroundReceptionService();
  ProviderSubscription<AsyncValue<CryptoPolicyStatus>>? _cryptoStatus;
  ProviderSubscription<AsyncValue<List<Channel>>>? _channelsSubscription;

  late final AppLifecycleListener _lifecycleListener;

  void _onStateChanged(AppLifecycleState state) {
    // T26: onPause/onResume are part of the RedPandaClient facade — the old
    // `is RedPandaLightClient` type check never matched the production
    // isolate client, so lifecycle signals silently never reached the
    // network worker (iOS resume waited for the next poll tick).
    final client = ref.read(redPandaClientProvider);
    final diagnostics = ref.read(fieldDiagnosticsServiceProvider);
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      RpDiag.emit(DiagEvt.appLifecycle, {DiagKey.state: state.name});
      client.onPause();
      unawaited(diagnostics.onPause());
    } else if (state == AppLifecycleState.resumed) {
      RpDiag.emit(DiagEvt.appLifecycle, {DiagKey.state: state.name});
      client.onResume();
      unawaited(diagnostics.onResume());
    }
  }

  @override
  void dispose() {
    _channelsSubscription?.close();
    _cryptoStatus?.close();
    _lifecycleListener.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final router = ref.watch(routerProvider);

    return MaterialApp.router(
      title: 'RedPanda Chat',
      theme: _buildTheme(Brightness.light),
      darkTheme: _buildTheme(Brightness.dark),
      routerConfig: router,
      builder: (context, child) =>
          NewMessageHost(child: child ?? const SizedBox.shrink()),
    );
  }
}
