import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:redpanda/services/crash_report_scrubber.dart';
import 'package:redpanda/services/field_diagnostics.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';
import 'package:sentry/sentry.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The stored answer to "may this app send crash reports?".
enum CrashReportConsent { notAsked, granted, denied }

/// Consent for crash reports: off unless the user has agreed.
///
/// Only release builds can report ([available]). Field diagnostics have their
/// own switch and do not depend on this one.
class CrashReportService {
  CrashReportService({
    bool? releaseMode,
    Future<Object?> Function()? read,
    Future<bool> Function(String value)? write,
  }) : _releaseMode = releaseMode ?? kReleaseMode,
       _read = read ?? _readPrefs,
       _write = write ?? _writePrefs;

  /// The process-wide service (set up by `main.dart`).
  static CrashReportService instance = CrashReportService();

  static const String prefsKey = 'crash_report_consent';
  static const String _yes = 'yes';
  static const String _no = 'no';

  final bool _releaseMode;
  final Future<Object?> Function() _read;
  final Future<bool> Function(String value) _write;

  CrashReportConsent _consent = CrashReportConsent.notAsked;
  bool _stopped = false;
  bool _saveFailed = false;
  int _requests = 0;
  Future<void> _tail = Future.value();

  final _changes = StreamController<void>.broadcast();

  /// Fires after every change the UI shows.
  Stream<void> get changes => _changes.stream;

  /// Whether this build can send crash reports at all.
  bool get available => _releaseMode;

  /// The answer as far as it is known to be stored.
  CrashReportConsent get consent => _consent;

  /// Whether the last answer could not be stored.
  bool get saveFailed => _saveFailed;

  /// Whether a crash report may leave the device now.
  bool get allowsSending =>
      available && !_stopped && _consent == CrashReportConsent.granted;

  /// Restores the stored answer. Anything unset or unreadable counts as not
  /// asked.
  Future<void> init() async {
    Object? value;
    try {
      value = await _read();
    } catch (e) {
      debugPrint('Failed to restore crash report setting: $e');
    }
    _consent = switch (value) {
      _yes => CrashReportConsent.granted,
      _no => CrashReportConsent.denied,
      _ => CrashReportConsent.notAsked,
    };
    _notify();
  }

  /// Stores the answer. Switching off stops sending at once, whether or not
  /// the write succeeds; switching on takes effect once it is stored. Writes
  /// are serialized and the last request wins.
  Future<void> setGranted(bool granted) {
    final request = ++_requests;
    if (!granted) {
      _stopped = true;
      _notify();
    }
    return _tail = _tail.then((_) async {
      var saved = false;
      try {
        saved = await _write(granted ? _yes : _no);
      } catch (e) {
        debugPrint('Failed to store crash report setting: $e');
      }
      if (saved) {
        _consent = granted
            ? CrashReportConsent.granted
            : CrashReportConsent.denied;
      }
      if (request == _requests) {
        _saveFailed = !saved;
        if (saved && granted) _stopped = false;
      }
      _notify();
    });
  }

  void _notify() {
    if (!_changes.isClosed) _changes.add(null);
  }

  static Future<Object?> _readPrefs() async =>
      (await SharedPreferences.getInstance()).get(prefsKey);

  static Future<bool> _writePrefs(String value) async =>
      (await SharedPreferences.getInstance()).setString(prefsKey, value);
}

/// Public client key for the redpanda-mobile Sentry project (no tracing, no
/// PII). Pure Dart `sentry` package on purpose: the `sentry_flutter` native
/// plugin (JNI interop since 9.x) destabilized the light client's
/// worker-isolate networking in the emulator E2E gate.
const _sentryDsn =
    'https://193dc757933e3ea94c9b1c7ca51aba5d@o235168.ingest.us.sentry.io/4511756564496384';

/// Starts Sentry and installs the global error handlers.
///
/// The SDK runs whatever the two switches say, so that either takes effect
/// without a restart; by itself it sends nothing. Crash reports pass
/// `beforeSend`, which asks [crashReports] each time and then shortens their
/// texts ([scrubCrashEvent]); the structured logs of
/// the field diagnostics pass `beforeSendLog`. Everything else the SDK could
/// send is switched off.
Future<void> startSentry(
  CrashReportService crashReports, {
  @visibleForTesting void Function(SentryOptions options)? configure,
}) async {
  await Sentry.init((options) {
    options.dsn = _sentryDsn;
    options.sendDefaultPii = false;
    // The one gate for every event: errors from any source (the handlers
    // below, the SDK's own isolate listener, direct captures). Feedback and
    // transactions are no crash reports and are not sent.
    options.beforeSend = (event, hint) {
      if (!crashReports.allowsSending) return null;
      if (event is SentryTransaction || event.type == 'feedback') return null;
      // The SDK sends the event unchanged if this callback throws.
      try {
        scrubCrashEvent(event, hint);
        return event;
      } catch (_) {
        return null;
      }
    };
    // Log lines could end up in a report as breadcrumbs: keep none.
    options.maxBreadcrumbs = 0;
    // Counts of dropped events would go out past the gate, and so would
    // metrics (`enableMetrics` is not read by this SDK version).
    options.sendClientReports = false;
    options.beforeSendMetric = (_) => null;
    // T180 field diagnostics (testnet only, opt-in): structured logs are
    // on only while the switch is; beforeSendLog drops any log otherwise
    // and restores each event's original device time.
    options.enableLogs = RpDiag.enabled;
    options.beforeSendLog = FieldDiagnosticsService.beforeSendLog;
    SentryDiagUploader.options = options;
    SentryDiagUploader.probeHost = Uri.parse(_sentryDsn).host;
    configure?.call(options);
  });

  Future<void> report(Object error, StackTrace? stack) async {
    if (!crashReports.allowsSending) return;
    await Sentry.captureException(error, stackTrace: stack);
  }

  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    unawaited(report(details.exception, details.stack));
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    unawaited(report(error, stack));
    return true;
  };
}

/// UI state of the crash report setting.
@immutable
class CrashReportState {
  final bool available;
  final CrashReportConsent consent;
  final bool sending;
  final bool saveFailed;

  const CrashReportState({
    required this.available,
    required this.consent,
    required this.sending,
    required this.saveFailed,
  });

  factory CrashReportState.of(CrashReportService s) => CrashReportState(
    available: s.available,
    consent: s.consent,
    sending: s.allowsSending,
    saveFailed: s.saveFailed,
  );

  /// Whether the one-time question is still open.
  bool get askNeeded => available && consent == CrashReportConsent.notAsked;
}

final crashReportServiceProvider = Provider<CrashReportService>(
  (ref) => CrashReportService.instance,
);

class CrashReportNotifier extends Notifier<CrashReportState> {
  @override
  CrashReportState build() {
    final service = ref.watch(crashReportServiceProvider);
    final sub = service.changes.listen(
      (_) => state = CrashReportState.of(service),
    );
    ref.onDispose(sub.cancel);
    return CrashReportState.of(service);
  }

  Future<void> setGranted(bool granted) =>
      ref.read(crashReportServiceProvider).setGranted(granted);
}

final crashReportProvider =
    NotifierProvider<CrashReportNotifier, CrashReportState>(
      CrashReportNotifier.new,
    );
