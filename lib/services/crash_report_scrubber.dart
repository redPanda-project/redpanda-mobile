import 'package:sentry/sentry.dart';

/// Error texts can quote what was being processed: a failed database write
/// prints the statement with its parameters (chat text, channel secrets), a
/// parse error prints its input. Crash reports therefore carry only the start
/// of the first line of a text, and only the fields listed here.

/// Longest text sent.
const maxCrashTextLength = 200;

final _lineBreak = RegExp('[\r\n\u0085\u2028\u2029]');

/// Where quoted input starts within a first line; everything from there on is
/// dropped. The first group, if any, is kept.
final _inputStarts = [
  // SqliteException, also inside the text of a wrapping error.
  RegExp('causing statement|parameters:', caseSensitive: false),
  // ArgumentError.value: "Invalid argument (name): message: value". The
  // form "Invalid argument(s): message" has no value.
  RegExp(r'(Invalid argument(?!\(s\))(?: \([^)]*\))?).*'),
  // PlatformException(code, message, details, stacktrace).
  RegExp(r'(PlatformException\([^,)]*).*'),
  // drift's InvalidDataException and data classes print their values.
  RegExp(r'Sorry, |\w+Companion\('),
  // File paths, peer addresses and URLs of dart:io exceptions.
  RegExp(', (?:path|address|uri) ?='),
  // HEX.decode of package:hex appends the whole input.
  RegExp(r'(Non-hex character detected).*'),
  // SocketException of a name that does not resolve.
  RegExp(r'(Failed host lookup).*'),
];

/// The part of an error text that may be sent.
String scrubCrashText(String text) {
  var line = text
      .split(_lineBreak)
      .firstWhere((l) => l.trim().isNotEmpty, orElse: () => '')
      .trim();
  for (final pattern in _inputStarts) {
    final match = pattern.firstMatch(line);
    if (match == null) continue;
    final kept = match.groupCount > 0 ? match.group(1)! : '';
    line = '${line.substring(0, match.start)}$kept';
  }
  return line.length > maxCrashTextLength
      ? line.substring(0, maxCrashTextLength)
      : line;
}

/// The contexts the SDK fills in itself (device, OS, runtimes, app, locale).
const _contexts = {
  SentryDevice.type,
  SentryOperatingSystem.type,
  SentryRuntime.listType,
  SentryApp.type,
  SentryCulture.type,
  SentryTraceContext.type,
  'dart_context',
};

/// Removes from [event] everything that can carry error text or app data,
/// except the shortened texts. Exception types and stack traces stay.
void scrubCrashEvent(SentryEvent event, Hint hint) {
  for (final exception in event.exceptions ?? <SentryException>[]) {
    final value = exception.value;
    if (value != null) exception.value = scrubCrashText(value);
    final mechanism = exception.mechanism;
    if (mechanism != null) {
      // Without description, data and meta.
      exception.mechanism = Mechanism(
        type: mechanism.type,
        handled: mechanism.handled,
        synthetic: mechanism.synthetic,
        isExceptionGroup: mechanism.isExceptionGroup,
        source: mechanism.source,
        exceptionId: mechanism.exceptionId,
        parentId: mechanism.parentId,
      );
    }
  }
  final message = event.message;
  if (message != null) {
    // Without template and parameters.
    event.message = SentryMessage(scrubCrashText(message.formatted));
  }
  event
    // Filled by the SDK from the address or URL of dart:io exceptions.
    ..request = null
    // ignore: deprecated_member_use
    ..extra = null
    ..tags = null
    ..breadcrumbs = null
    ..user = null
    ..culprit = null
    ..transaction = null
    ..fingerprint = null
    ..logger = null
    ..modules = null;
  event.contexts.removeWhere((key, _) => !_contexts.contains(key));
  // Attachments are added after beforeSend.
  hint.attachments.clear();
  hint.screenshot = null;
  hint.viewHierarchy = null;
}
