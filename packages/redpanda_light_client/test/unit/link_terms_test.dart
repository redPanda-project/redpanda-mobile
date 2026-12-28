/// What a later policy says about a standing connection. Java:
/// `LinkTermsV24.isFirstCommonChoice`.
library;

import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/policy/policy.dart';
import 'package:redpanda_light_client/src/network/v24/link_terms.dart';
import 'package:test/test.dart';

import '../crypto_core/support/policy_fixtures.dart';

const _first = 0x0111;
const _second = 0x0112;
const _both = [_first, _second];

/// The second suite preferred, the first one active.
const _secondFirst = {_second: 2, _first: 1, 0x0201: 2, 0x0301: 2};

/// The second suite sunset, which comes before the experimental first one and
/// is not offered.
const _sunsetFirst = {_second: 3, _first: 0, 0x0201: 2, 0x0301: 2};

void main() {
  late TestPolicies policies;

  setUpAll(() async => policies = await TestPolicies.create());

  for (final (name, suite, named, accepted, own, peer, rules, renews) in [
    // the policy in force is of epoch 3
    ('both on the policy', _first, _both, _both, 3, 3, _secondFirst, false),
    ('only the node on it', _first, _both, _both, 2, 3, _secondFirst, true),
    ('only this side on it', _first, _both, _both, 3, 2, _secondFirst, true),
    (
      'the node names the epoch and not the suite',
      _first,
      [_first],
      _both,
      2,
      3,
      _secondFirst,
      false,
    ),
    (
      'one older epoch that accepted the suite the node did not name',
      _first,
      [_first],
      _both,
      2,
      2,
      _secondFirst,
      false,
    ),
    (
      'one older epoch that did not accept it',
      _first,
      [_first],
      [_first],
      2,
      2,
      _secondFirst,
      true,
    ),
    ('two older epochs', _first, [_first], _both, 2, 1, _secondFirst, true),
    ('the node behind', _first, [_first], _both, 3, 2, _secondFirst, true),
    ('on the first choice', _second, _both, _both, 2, 2, _secondFirst, false),
    (
      'the first one is not offered',
      _first,
      _both,
      _both,
      2,
      2,
      _sunsetFirst,
      true,
    ),
  ]) {
    test('$name: ${renews ? 'renewed' : 'kept'}', () async {
      final service = await PolicyService.create(
        policies.registry,
        TrustedRoot(
          policies.profile(testnetProfile),
          1,
          await policies.signed(3, rules: rules),
        ),
        MemoryPolicyStore(),
      );
      final terms = LinkTerms(
        suite: suite,
        peerSuites: named,
        acceptedSuites: accepted,
        ownEpoch: own,
        peerEpoch: peer,
        signatureAlgorithms: const [AlgId(0x0201), AlgId(0x0203)],
      );
      expect(
        terms.judge(policies.registry, service.current),
        renews ? RenewalReason.suitePreference : null,
      );
    });
  }
}
