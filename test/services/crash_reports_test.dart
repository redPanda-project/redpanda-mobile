import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show ErrorCallback, PlatformDispatcher;

import 'package:drift/drift.dart'
    show CouldNotRollBackException, DriftWrappedException, InvalidDataException;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:hex/hex.dart';
import 'package:redpanda/services/crash_report_scrubber.dart';
import 'package:redpanda/services/crash_reports.dart';
import 'package:redpanda/services/field_diagnostics.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';
import 'package:sentry/sentry.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: implementation_imports
import 'package:sentry/src/sentry_isolate.dart';
import 'package:sqlite3/common.dart' show SqliteException;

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

/// Fails when its text is read, but not when it is serialized.
class _BrokenMessage extends SentryMessage {
  _BrokenMessage() : super('MY-SECRET');

  @override
  String get formatted => throw StateError('broken');

  @override
  Map<String, dynamic> toJson() => {'formatted': 'MY-SECRET'};
}

/// The real uploader, without the network probe.
class _Uploader extends SentryDiagUploader {
  final _sends = <Future<void>>[];

  @override
  Future<bool> probe() async => true;

  @override
  Future<void> send(String body, Map<String, SentryAttribute> attributes) {
    final sent = super.send(body, attributes);
    _sends.add(sent);
    return sent;
  }

  /// Completes once every log sent so far is in the SDK's buffer.
  Future<void> buffered() => Future.wait(_sends);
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
    late _Uploader uploader;
    FlutterExceptionHandler? flutterOnError;
    ErrorCallback? platformOnError;
    FieldDiagnosticsService? diagnostics;
    var marker = 0;

    setUp(() {
      RpDiag.resetForTesting();
      SharedPreferences.setMockInitialValues({});
      dir = Directory.systemTemp.createTempSync('crash_reports');
      transport = _Transport();
      uploader = _Uploader();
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
          uploader: uploader,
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

    /// Feedback is no crash report and is never sent.
    bool isReport(String name) => !name.startsWith('feedback');

    bool sent(String marker) =>
        transport.items.any((item) => item.$2.contains(marker));

    Future<void> flushLogs() async {
      await uploader.buffered();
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
          await Sentry.logger.info('plain log');
          final names = await raise();
          if (diag) await service.uploadNow();
          await flushLogs();

          for (final name in names) {
            expect(sent(name), stored == 'yes' && isReport(name), reason: name);
          }
          expect(sent('secret-crumb'), isFalse);
          expect(transport.types, {
            if (stored == 'yes') 'event',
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

    group('scrubbing', () {
      const secret = 'MY-SECRET';
      const secretBytes = 'c2VjcmV0';

      SqliteException sqlite() => SqliteException(
        1811,
        'database or disk is full',
        null,
        'INSERT INTO messages (content) VALUES (?)',
        ['$secret-CHAT', secretBytes],
        'executing statement',
      );

      /// What package:hex really throws, so a new wording is noticed.
      FormatException hexError() {
        try {
          HEX.decode('$secret key');
        } on FormatException catch (e) {
          return e;
        }
        throw StateError('decoded');
      }

      final errors = <String, Object Function()>{
        'sqlite': sqlite,
        'wrapped by drift': () =>
            DriftWrappedException(message: 'hint', cause: sqlite()),
        'in a failed rollback': () =>
            CouldNotRollBackException(sqlite(), StackTrace.current, sqlite()),
        'chained': () => StateError('saving failed, caused by: ${sqlite()}'),
        'on one line': () =>
            Exception('x Causing statement: INSERT, parameters: $secret'),
        'format source': () =>
            const FormatException('bad input', '$secret source'),
        'int.parse': () {
          try {
            return int.parse('$secret number');
          } on FormatException catch (e) {
            return e;
          }
        },
        'hex': hexError,
        'hex wrapped': () =>
            DriftWrappedException(message: 'hint', cause: hexError()),
        'hex prefixed': () => StateError('loading failed: ${hexError()}'),
        'host lookup': () =>
            const SocketException("Failed host lookup: '$secret.invalid'"),
        'argument value': () =>
            ArgumentError.value('$secret: value', 'name', 'too long'),
        'argument value alone': () => ArgumentError.value('$secret value'),
        'platform': () => PlatformException(
          code: 'failed',
          message: '$secret message',
          details: secret,
        ),
        'drift invalid data': () => InvalidDataException(
          'Sorry, MessagesCompanion(content: Value($secret)) cannot be used',
        ),
        'file path': () => const FileSystemException(
          'Cannot open file',
          '/data/$secret',
          OSError('denied', 13),
        ),
        'socket address': () => SocketException(
          'Connection refused',
          address: InternetAddress('10.11.12.13'),
          port: 59558,
        ),
        'long text': () => Exception('${'x' * 300}$secret'),
      };

      /// The routes an error takes into the SDK.
      final routes = <String, Future<void> Function(Object, StackTrace)>{
        'FlutterError': (e, st) async => FlutterError.onError!(
          FlutterErrorDetails(exception: e, stack: st, silent: true),
        ),
        'PlatformDispatcher': (e, st) async =>
            PlatformDispatcher.instance.onError!(e, st),
        'captureException': (e, st) async =>
            Sentry.captureException(e, stackTrace: st),
        'captureMessage': (e, st) async => Sentry.captureMessage('$e'),
        // What the SDK's isolate listener receives: two strings.
        'isolate': (e, st) async =>
            // ignore: invalid_use_of_internal_member
            SentryIsolate.handleIsolateError(Sentry.currentHub, ['$e', '$st']),
      };

      for (final MapEntry(key: route, value: capture) in routes.entries) {
        test('no input leaves through $route', () async {
          await start('yes');
          for (final error in errors.values) {
            await capture(error(), StackTrace.current);
          }
          await Future<void>.delayed(const Duration(milliseconds: 500));

          final events = transport.of('event');
          expect(events, hasLength(errors.length));
          for (final body in events) {
            expect(body, isNot(contains(secret)));
            expect(body, isNot(contains(secretBytes)));
            expect(body, isNot(contains('10.11.12.13')));
            final event = jsonDecode(body) as Map<String, dynamic>;
            expect(event['contexts'], contains('os'));
            if (route == 'captureMessage') {
              expect(body, contains('"threads"'));
              continue;
            }
            final exception =
                (event['exception']['values'] as List).first as Map;
            expect(exception['type'], isNotEmpty);
            expect(exception['stacktrace']['frames'], isNotEmpty);
            expect(
              (exception['value'] as String).length,
              lessThanOrEqualTo(200),
            );
          }
        });
      }

      test('type and the harmless start of the text stay', () async {
        await start('yes');
        await Sentry.captureException(sqlite(), stackTrace: StackTrace.current);
        final event = jsonDecode(transport.of('event').single) as Map;
        final exception = (event['exception']['values'] as List).single as Map;
        expect(exception['type'], 'SqliteException');
        expect(
          exception['value'],
          'SqliteException(1811): while executing statement, '
          'database or disk is full',
        );
        expect(event['contexts'], containsPair('dart', isNotNull));
      });

      test('the start of a hex or host lookup error stays', () {
        expect(
          scrubCrashText('${hexError()}'),
          'FormatException: Non-hex character detected',
        );
        expect(
          scrubCrashText("SocketException: Failed host lookup: '$secret'"),
          'SocketException: Failed host lookup',
        );
      });

      test('a mechanism keeps no description, data or meta', () {
        final exception = SentryException(
          type: 'StateError',
          value: 'failed',
          mechanism: Mechanism(
            type: 'generic',
            description: secret,
            helpLink: secret,
            data: {'d': secret},
            meta: {'m': secret},
            handled: false,
            synthetic: true,
            isExceptionGroup: true,
            source: 'cause',
            exceptionId: 2,
            parentId: 1,
          ),
        );
        scrubCrashEvent(SentryEvent(exceptions: [exception]), Hint());
        expect(exception.mechanism!.toJson(), {
          'type': 'generic',
          'handled': false,
          'synthetic': true,
          'is_exception_group': true,
          'source': 'cause',
          'exception_id': 2,
          'parent_id': 1,
        });
      });

      test('message template, extra, tags and hints are dropped', () async {
        await start('yes');
        await Sentry.captureEvent(
          SentryEvent(
            message: SentryMessage(
              'failed',
              template: '$secret %s',
              params: [secret],
            ),
            // ignore: deprecated_member_use
            extra: {'e': secret},
            tags: {'t': secret},
            transaction: secret,
          ),
          hint: Hint()
            ..attachments.add(
              SentryAttachment.fromIntList(utf8.encode(secret), 'a.txt'),
            ),
          withScope: (scope) => scope.setContexts('custom', {'v': secret}),
        );
        expect(transport.types, {'event'});
        expect(sent(secret), isFalse);
        expect(sent('failed'), isTrue);
      });

      test('an event that cannot be scrubbed is not sent', () async {
        await start('yes');
        await Sentry.captureEvent(SentryEvent(message: _BrokenMessage()));
        expect(transport.items, isEmpty);
      });
    });

    test('the consent switch takes effect at once, both ways', () async {
      final service = await start();
      for (final name in await raise()) {
        expect(sent(name), isFalse, reason: name);
      }
      await service.setGranted(true);
      for (final name in await raise()) {
        expect(sent(name), isReport(name), reason: name);
      }
      await service.setGranted(false);
      for (final name in await raise()) {
        expect(sent(name), isFalse, reason: name);
      }
      expect(transport.types, {'event'});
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
      await Sentry.logger.info('after off');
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
