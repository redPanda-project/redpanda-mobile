import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/policy/policy.dart';
import 'package:redpanda_light_client/src/crypto/provider/standard_crypto_provider.dart';
import 'package:redpanda_light_client/src/crypto/suite/suite.dart';
import 'package:test/test.dart';

import '../crypto_core/support/policy_fixtures.dart';
import '../helpers/onion_suite_policy.dart';

void main() {
  final registry = SuiteRegistry.standard(StandardCryptoProvider());

  for (final name in onionSuites.keys) {
    test('the test policy for $name is valid and prefers it', () async {
      final service = await PolicyService.create(
        registry,
        parsePolicyRoot(registry, await onionSuiteRootJson(name)),
        MemoryPolicyStore(),
      );
      final order = service.current.preferenceOrder(Layer.onion);
      expect(onionSuiteName(order.first), name);
      // the other one stays usable
      expect(order, hasLength(2));
    }, timeout: const Timeout(Duration(minutes: 3)));
  }

  test('with the other suite forbidden only one is left', () async {
    final service = await PolicyService.create(
      registry,
      parsePolicyRoot(
        registry,
        await onionSuiteRootJson('O-C2', forbidOther: true),
      ),
      MemoryPolicyStore(),
    );
    final order = service.current.acceptanceOrder(Layer.onion);
    expect(order, hasLength(1));
    expect(onionSuiteName(order.single), 'O-C2');
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('RP_LAB_ONION_SUITE needs protocol 24 and no other root', () {
    String? ask(String? value, {bool on = true, bool root = false}) =>
        labOnionSuite(value, protocol24: on, ownRoot: root);

    expect(ask(null, on: false), isNull);
    expect(ask(' '), isNull);
    expect(ask('O-C2'), 'O-C2');
    expect(() => ask('o-c3'), throwsArgumentError);
    expect(() => ask('O-C1', on: false), throwsArgumentError);
    expect(() => ask('O-C1', root: true), throwsArgumentError);
  });
}
