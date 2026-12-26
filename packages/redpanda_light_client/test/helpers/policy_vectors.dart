/// The node's signed policies and its testnet root, for tests of the client's
/// crypto state.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:hex/hex.dart';

const _directory = 'test/crypto_core/vectors/redpandaj';

final String testnetRootJson = File(
  '$_directory/policy-root-testnet.json',
).readAsStringSync();

final Map<String, Uint8List> _policies = {
  for (final policy
      in (jsonDecode(File('$_directory/policy.json').readAsStringSync())
              as Map<String, dynamic>)['policies']
          as List<dynamic>)
    (policy as Map<String, dynamic>)['name'] as String: Uint8List.fromList(
      HEX.decode(policy['signedPolicy'] as String),
    ),
};

/// `switch` (epoch 2), `other-switch` (another policy of epoch 2),
/// `everything` (3), `update-required`, `production` (of another root), ...
Uint8List vectorPolicy(String name) => _policies[name]!;
