import 'dart:io';

/// The protocol 24 switch of a test run, read from the environment of the test
/// process. It drives both sides together: the clients get [protocol24] and
/// [testRootJson], the launched nodes get [nodeEnvironment].
///
/// - `RP_PROTOCOL24=1` (or `true`) switches protocol 24 on.
/// - `RP_TEST_ROOT=<path>` names a test root file for the crypto policy.
class Protocol24Env {
  Protocol24Env(Map<String, String> environment)
    : protocol24 = const {
        '1',
        'true',
      }.contains(environment['RP_PROTOCOL24']?.trim().toLowerCase()),
      testRootPath = _absolute(environment['RP_TEST_ROOT']);

  final bool protocol24;

  /// Absolute, because a node runs in its own working directory.
  final String? testRootPath;

  String? get testRootJson {
    final path = testRootPath;
    return path == null ? null : File(path).readAsStringSync();
  }

  /// What to add to the environment of a node. A node inherits [inherited], so
  /// a node variable set there without its counterpart here is overridden:
  /// otherwise the nodes would switch while the clients do not.
  Map<String, String> nodeEnvironment(Map<String, String> inherited) => {
    if (protocol24)
      'REDPANDA_PROTOCOL24': 'true'
    else if (inherited.containsKey('REDPANDA_PROTOCOL24'))
      'REDPANDA_PROTOCOL24': 'false',
    if (testRootPath != null)
      'REDPANDA_TEST_ROOT': testRootPath!
    // A blank value counts as not configured.
    else if (inherited.containsKey('REDPANDA_TEST_ROOT'))
      'REDPANDA_TEST_ROOT': '',
  };

  static String? _absolute(String? path) => path == null || path.trim().isEmpty
      ? null
      : File(path.trim()).absolute.path;
}

final testProtocol24Env = Protocol24Env(Platform.environment);
final bool testProtocol24 = testProtocol24Env.protocol24;
final String? testRootJson = testProtocol24Env.testRootJson;
