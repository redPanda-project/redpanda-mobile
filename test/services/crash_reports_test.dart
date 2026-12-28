import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show ErrorCallback, PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/services/crash_reports.dart';
import 'package:redpanda/services/field_diagnostics.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';
import 'package:sentry/sentry.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Records everything the SDK would put on the wire.
class _Transport implements Transport {
  final items = <(String, String)>[];

  @override
  Future<SentryId?> send(SentryEnvelope envelope) async {
    for (final item in envelope.items) {
      items.add((item.header.type, utf8.decode(await item.dataFactory())));
    }
    return SentryId.newId();
  }

  List<String> of(String type) => [
    for (final (t, body) in items)
      if (t == type) body,
  ];

  Set<String> get types => {for (final (t, _) in items) t};
}

/// The real uploader, without the network probe.
class _Uploader extends SentryDiagUploader {
  @override
  Future<bool> probe() async => true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('consent', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    Future<CrashReportService> restored({bool releaseMode = true}) async {
      final service = CrashReportService(releaseMode: releaseMode);
      await service.init();
      return service;
    }

    test('unset is not asked and does not allow sending', () async {
      final service = await restored();
      expect(service.consent, CrashReportConsent.notAsked);
      expect(service.allowsSending, isFalse);
    });

    test('an unreadable value is not asked', () async {
      SharedPreferences.setMockInitialValues({CrashReportService.prefsKey: 1});
      expect((await restored()).consent, CrashReportConsent.notAsked);
      final broken = CrashReportService(
        releaseMode: true,
        read: () async => throw StateError('no prefs'),
      );
      await broken.init();
      expect(broken.consent, CrashReportConsent.notAsked);
    });

    test('both answers survive a restart', () async {
      await (await restored()).setGranted(true);
      final second = await restored();
      expect(second.consent, CrashReportConsent.granted);
      expect(second.allowsSending, isTrue);
      await second.setGranted(false);
      final third = await restored();
      expect(third.consent, CrashReportConsent.denied);
      expect(third.allowsSending, isFalse);
    });

    test('a build that cannot report never allows sending', () async {
      final service = await restored(releaseMode: false);
      await service.setGranted(true);
      expect(service.allowsSending, isFalse);
    });

    for (final throws in [false, true]) {
      final how = throws ? 'throws' : 'returns false';

      test('a write that $how does not switch on', () async {
        final service = CrashReportService(
          releaseMode: true,
          write: (_) async => throws ? throw StateError('disk') : false,
        );
        await service.setGranted(true);
        expect(service.consent, CrashReportConsent.notAsked);
        expect(service.allowsSending, isFalse);
        expect(service.saveFailed, isTrue);
      });

      test('a write that $how still switches off at once', () async {
        final service = CrashReportService(
          releaseMode: true,
          read: () async => 'yes',
          write: (_) async => throws ? throw StateError('disk') : false,
        );
        await service.init();
        expect(service.allowsSending, isTrue);
        final done = service.setGranted(false);
        expect(service.allowsSending, isFalse);
        await done;
        expect(service.allowsSending, isFalse);
        expect(service.consent, CrashReportConsent.granted);
        expect(service.saveFailed, isTrue);
      });
    }

    test('off while on is still being stored ends off', () async {
      final gate = Completer<bool>();
      final written = <String>[];
      final service = CrashReportService(
        releaseMode: true,
        write: (value) {
          written.add(value);
          return written.length == 1 ? gate.future : Future.value(true);
        },
      );
      final on = service.setGranted(true);
      final off = service.setGranted(false);
      gate.complete(true);
      await on;
      expect(service.allowsSending, isFalse);
      await off;
      expect(written, ['yes', 'no']);
      expect(service.consent, CrashReportConsent.denied);
      expect(service.allowsSending, isFalse);
    });
  });

  group('what is sent', () {
    late _Transport transport;
    late SentryOptions options;
    late Directory dir;
    FlutterExceptionHandler? flutterOnError;
    ErrorCallback? platformOnError;
    FieldDiagnosticsService? diagnostics;
    var marker = 0;

    setUp(() {
      RpDiag.resetForTesting();
      SharedPreferences.setMockInitialValues({});
      dir = Directory.systemTemp.createTempSync('crash_reports');
      transport = _Transport();
      flutterOnError = FlutterError.onError;
      platformOnError = PlatformDispatcher.instance.onError;
    });

    tearDown(() async {
      await diagnostics?.setEnabled(false);
      await diagnostics?.dispose();
      diagnostics = null;
      FlutterError.onError = flutterOnError;
      PlatformDispatcher.instance.onError = platformOnError;
      await Sentry.close();
      SentryDiagUploader.options = null;
      SentryDiagUploader.probeHost = null;
      RpDiag.resetForTesting();
      dir.deleteSync(recursive: true);
    });

    Future<CrashReportService> start([String? stored]) async {
      SharedPreferences.setMockInitialValues({
        CrashReportService.prefsKey: ?stored,
      });
      final service = CrashReportService(releaseMode: true);
      await service.init();
      await startSentry(
        service,
        configure: (o) {
          options = o..transport = transport;
        },
      );
      return service;
    }

    Future<FieldDiagnosticsService> newDiagnostics() async =>
        diagnostics = FieldDiagnosticsService(
          directory: () async => dir,
          uploader: _Uploader(),
          uploadInterval: const Duration(hours: 1),
          releaseMode: true,
        );

    /// Raises an error on every route and returns the messages used.
    Future<List<String>> raise() async {
      final n = marker++;
      final names = [
        'flutter-$n',
        'platform-$n',
        'direct-$n',
        'message-$n',
        'feedback-$n',
      ];
      FlutterError.onError!(
        FlutterErrorDetails(
          exception: StateError(names[0]),
          stack: StackTrace.current,
          silent: true,
        ),
      );
      PlatformDispatcher.instance.onError!(
        StateError(names[1]),
        StackTrace.current,
      );
      await Sentry.captureException(StateError(names[2]));
      await Sentry.captureMessage(names[3]);
      await Sentry.captureFeedback(SentryFeedback(message: names[4]));
      // The handlers do not wait for their capture.
      await Future<void>.delayed(const Duration(milliseconds: 300));
      return names;
    }

    bool sent(String marker) =>
        transport.items.any((item) => item.$2.contains(marker));

    Future<void> flushLogs() async {
      // ignore: invalid_use_of_internal_member
      await options.telemetryProcessor.flush();
    }

    for (final stored in [null, 'yes', 'no']) {
      for (final diag in [false, true]) {
        test('consent ${stored ?? 'not asked'}, diagnostics '
            '${diag ? 'on' : 'off'}', () async {
          await start(stored);
          final service = await newDiagnostics();
          if (diag) await service.setEnabled(true);
          await Sentry.addBreadcrumb(Breadcrumb(message: 'secret-crumb'));
          Sentry.startTransaction('tx', 'op').finish();
          Sentry.metrics.count('metric', 1);
          Sentry.logger.info('plain log');
          final names = await raise();
          if (diag) await service.uploadNow();
          await flushLogs();

          for (final name in names) {
            expect(sent(name), stored == 'yes', reason: name);
          }
          expect(sent('secret-crumb'), isFalse);
          expect(transport.types, {
            if (stored == 'yes') ...['event', 'feedback'],
            if (diag) 'log',
          });
          if (stored != 'yes' && !diag) expect(transport.items, isEmpty);
          if (diag) {
            final logs = transport.of('log').join();
            expect(logs, contains(DiagEvt.diagState));
            for (final name in names) {
              expect(logs, isNot(contains(name)));
            }
          }
        });
      }
    }

    test('the consent switch takes effect at once, both ways', () async {
      final service = await start();
      for (final name in await raise()) {
        expect(sent(name), isFalse, reason: name);
      }
      await service.setGranted(true);
      for (final name in await raise()) {
        expect(sent(name), isTrue, reason: name);
      }
      await service.setGranted(false);
      for (final name in await raise()) {
        expect(sent(name), isFalse, reason: name);
      }
      expect(transport.types, {'event', 'feedback'});
    });

    test('the diagnostics switch takes effect at once, both ways', () async {
      await start('no');
      final service = await newDiagnostics();
      expect(options.enableLogs, isFalse);
      expect(service.uploadsActive, isTrue);

      await service.setEnabled(true);
      await service.uploadNow();
      await flushLogs();
      expect(transport.of('log'), hasLength(1));

      await service.setEnabled(false);
      expect(options.enableLogs, isFalse);
      Sentry.logger.info('after off');
      await raise();
      await flushLogs();
      expect(transport.of('log'), hasLength(1));

      await service.setEnabled(true);
      await service.uploadNow();
      await flushLogs();
      expect(transport.of('log'), hasLength(2));
      expect(transport.types, {'log'});
    });
  });
}
