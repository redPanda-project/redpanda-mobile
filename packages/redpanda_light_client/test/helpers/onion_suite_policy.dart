/// Test policies that decide which onion suite clients and nodes produce.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:hex/hex.dart';
import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/policy/policy.dart';
import 'package:redpanda_light_client/src/crypto/provider/standard_crypto_provider.dart';
import 'package:redpanda_light_client/src/crypto/suite/suite.dart';

import '../crypto_core/support/policy_fixtures.dart';
import 'policy_vectors.dart';

/// The registry numbers of the onion suites.
const Map<String, int> onionSuites = {'O-C1': 0x0201, 'O-C2': 0x0202};

/// The registry name of the onion suite [id], or null.
String? onionSuiteName(SuiteId? id) {
  for (final MapEntry(:key, :value) in onionSuites.entries) {
    if (SuiteId(value) == id) return key;
  }
  return null;
}

/// The onion suite `RP_LAB_ONION_SUITE` asks for, or null. It needs protocol 24
/// and brings its own root, so none may be given besides.
String? labOnionSuite(
  String? value, {
  required bool protocol24,
  required bool ownRoot,
}) {
  final name = value?.trim() ?? '';
  if (name.isEmpty) return null;
  if (!onionSuites.containsKey(name)) {
    throw ArgumentError.value(name, 'RP_LAB_ONION_SUITE', 'O-C1 or O-C2');
  }
  if (!protocol24 || ownRoot) {
    throw ArgumentError.value(
      name,
      'RP_LAB_ONION_SUITE',
      'needs RP_PROTOCOL24=true and no RP_TEST_ROOT',
    );
  }
  return name;
}

/// The testnet root of the vectors with a baseline that prefers the onion suite
/// [name] and keeps the other one active, or forbids it with [forbidOther]. Signed with the private keys that
/// derive from the public seeds of `policy.json`, which takes some seconds.
Future<String> onionSuiteRootJson(
  String name, {
  bool forbidOther = false,
}) async {
  final preferred =
      onionSuites[name] ??
      (throw ArgumentError.value(name, 'name', 'O-C1 or O-C2'));
  final provider = StandardCryptoProvider();
  final registry = SuiteRegistry.standard(provider);
  final file =
      jsonDecode(
            File(
              'test/crypto_core/vectors/redpandaj/policy.json',
            ).readAsStringSync(),
          )
          as Map<String, dynamic>;
  final keys = <AlgId, PrivateKey>{};
  for (final member in (file['roots'] as List).first['members'] as List) {
    final alg = AlgId(int.parse(member['algId'] as String, radix: 16));
    final pair = await provider
        .signer(alg)
        .deriveKeyPair(HEX.decode(member['seed'] as String), '');
    keys[alg] = pair.privateKey;
  }
  final bytes = policyBytes(
    1,
    rules: {
      ...baselineRules,
      for (final suite in onionSuites.values)
        suite: suite == preferred
            ? 2
            : forbidOther
            ? 4
            : 1,
    },
  );
  final Uint8List signed = PolicyEnvelope.encode(
    bytes,
    await registry
        .rootProfile(testnetProfile)!
        .sign(keys, RootPurpose.policy, bytes),
  );
  return testnetRootJson.replaceFirst(
    RegExp('"signedBaseline"\\s*:\\s*"[^"]*"'),
    '"signedBaseline": "${base64Encode(signed)}"',
  );
}
