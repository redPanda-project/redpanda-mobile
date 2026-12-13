/// The error contract of a failed authenticated decryption (T189 / MS-CA
/// phase 1).
///
/// The class that reports a failed tag is renamed by the refactoring these
/// tests accompany, so the golden tests cannot name it. This pins what a
/// caller can rely on before and after:
///
/// - the failure arrives through the returned future, never synchronously;
/// - it is an [Exception] — not an [Error], and none of the exceptions the
///   client treats differently ([FormatException] for malformed input,
///   [ArgumentError] / [StateError] for misuse);
/// - its `toString()` is `<class name>: <message>` with today's message.
library;

import 'package:test/test.dart';

/// The message of a tag that does not verify.
const String authenticationFailed = 'GCM authentication failed';

/// Runs [call] and requires the failure described in the library comment,
/// with [message] as its message part. Returns what was thrown.
Future<Object> expectAuthenticationFailure(
  Future<Object?> Function() call, {
  required String what,
  String message = authenticationFailed,
}) async {
  final Future<Object?> pending;
  try {
    pending = call();
  } catch (e) {
    fail('$what: thrown synchronously instead of through the future: $e');
  }
  Object? thrown;
  try {
    await pending;
  } catch (e) {
    thrown = e;
  }
  expect(thrown, isNotNull, reason: '$what: no failure at all');
  expect(
    thrown,
    isA<Exception>(),
    reason: '$what: ${thrown.runtimeType} is not an Exception',
  );
  expect(thrown, isNot(isA<FormatException>()), reason: what);
  expect(
    thrown.toString(),
    endsWith(': $message'),
    reason: '$what: message of the failure',
  );
  return thrown!;
}
