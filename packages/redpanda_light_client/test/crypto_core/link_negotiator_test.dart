import 'package:redpanda_light_client/src/crypto/policy/policy.dart';
import 'package:redpanda_light_client/src/crypto/provider/standard_crypto_provider.dart';
import 'package:redpanda_light_client/src/crypto/suite/suite.dart';
import 'package:test/test.dart';

import 'support/hex.dart';
import 'support/policy_fixtures.dart';

void main() {
  final registry = SuiteRegistry.standard(StandardCryptoProvider());
  late TestPolicies policies;

  setUpAll(() async => policies = await TestPolicies.create());

  /// The policy of `epoch` with [rules] in force.
  Future<PolicyView> policy(Map<int, int?> rules) async {
    final service = await PolicyService.create(
      policies.registry,
      TrustedRoot(
        policies.profile(testnetProfile),
        1,
        await policies.signed(1, rules: rules),
      ),
      MemoryPolicyStore(),
    );
    return service.current;
  }

  test('offers the suites over a KEM, preferred first', () async {
    final negotiator = LinkNegotiator(
      registry,
      await policy({0x0100: 2, 0x0112: 2, 0x0111: 1, 0x0201: 2}),
    );
    expect(negotiator.offer(), [0x0112, 0x0111]);
    expect(hex(negotiator.select(0x0111)!.tag), '0111');
    expect(negotiator.select(0x0112)!.suite.kem.ciphertextLength, 1600);
    // the protocol-23 link, a suite of another layer, numbers that are none
    for (final number in [0x0100, 0x0201, 0x0113, -1, 0x10111]) {
      expect(negotiator.select(number), isNull, reason: '$number');
    }
  });

  test('accepts a sunset suite without offering it', () async {
    final negotiator = LinkNegotiator(
      registry,
      await policy({0x0111: 3, 0x0112: 1}),
    );
    expect(negotiator.offer(), [0x0112]);
    expect(negotiator.select(0x0111), isNotNull);
  });

  test('checks a selected suite against a later policy', () async {
    final negotiator = LinkNegotiator(registry, await policy(baselineRules));
    final selected = negotiator.select(0x0111)!;
    expect(
      negotiator.stillAcceptable(selected, await policy({0x0111: 3})),
      isTrue,
    );
    expect(
      negotiator.stillAcceptable(selected, await policy({0x0111: 4})),
      isFalse,
    );
  });
}
