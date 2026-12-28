import 'dart:io';

/// The protocol 24 switch of a test run, read from the environment of the test
/// process. It drives both sides together: the clients get [protocol24] and
/// [testRootJson], the launched nodes get [nodeEnvironment].
///
/// - `RP_PROTOCOL24=true` (or `1`) switches protocol 24 on; empty, `false` and
///   `0` leave it off, anything else is an [ArgumentError].
/// - `RP_TEST_ROOT=<path>` names a test root file for the crypto policy.
/// - `RP_SEED_PINS=<pins>` pins node identities, see `SeedPins.parse`.
class Protocol24Env {
  Protocol24Env(Map<String, String> environment)
    : protocol24 = _switch(environment['RP_PROTOCOL24']),
      testRootPath = _absolute(environment['RP_TEST_ROOT']),
      seedPins = environment['RP_SEED_PINS']?.trim() ?? '';

  final bool protocol24;

  /// Absolute, because a node runs in its own working directory.
  final String? testRootPath;

  /// `RP_SEED_PINS=ip:port=<64 hex>,...`, for runs against nodes whose
  /// identity is known beforehand; the clients read it with protocol 24 only.
  final String seedPins;

  String? get testRootJson {
    final path = testRootPath;
    return path == null ? null : File(path).readAsStringSync();
  }

  /// Throws [StateError] for a node that would get the switch of the run and no
  /// root: without a crypto policy it neither dials nor accepts links, and a
  /// suite only times out. A launch that names [protocol24] or [testRootJson]
  /// itself is left alone.
  void checkRoot({bool? protocol24, String? testRootJson}) {
    if (this.protocol24 &&
        protocol24 == null &&
        testRootJson == null &&
        testRootPath == null) {
      throw StateError(
        'RP_PROTOCOL24 is on without a test root: set RP_TEST_ROOT, for '
        'example test/crypto_core/vectors/redpandaj/policy-root-testnet.json '
        '(the lab also takes RP_LAB_ONION_SUITE instead)',
      );
    }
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

  static bool _switch(String? value) =>
      switch (value?.trim().toLowerCase() ?? '') {
        'true' || '1' => true,
        '' || 'false' || '0' => false,
        _ => throw ArgumentError.value(
          value,
          'RP_PROTOCOL24',
          'expected true or false',
        ),
      };

  static String? _absolute(String? path) => path == null || path.trim().isEmpty
      ? null
      : File(path.trim()).absolute.path;
}

final testProtocol24Env = Protocol24Env(Platform.environment);
final bool testProtocol24 = testProtocol24Env.protocol24;
final String? testRootJson = testProtocol24Env.testRootJson;
final String testSeedPins = testProtocol24Env.seedPins;
