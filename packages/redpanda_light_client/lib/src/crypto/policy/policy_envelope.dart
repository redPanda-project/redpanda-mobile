import 'dart:typed_data';

import '../api/api.dart';
import '../proto/proto.dart';
import '../suite/suite.dart';
import 'policy_decision.dart';

/// The two parts of a `SignedPolicy`, not verified and the policy not yet
/// decoded.
final class PolicyEnvelope {
  /// The signed bytes, unmodifiable.
  final Uint8List policy;
  final SignatureBlock rootSigs;

  PolicyEnvelope._(this.policy, this.rootSigs);

  /// Splits wire bytes from the other side; the size is checked before
  /// anything is parsed. Throws [PolicyException].
  factory PolicyEnvelope.decode(PolicyLimits limits, List<int> wire) {
    if (wire.length > limits.maxSignedPolicyBytes) {
      throw PolicyException(PolicyDecision.tooLarge);
    }
    try {
      final message = WireSignedPolicy.parse(wire);
      // before any entry is translated; a root profile is a signature set
      if (message.rootSigs.length > limits.maxSigSetAlgorithms) {
        throw PolicyException(PolicyDecision.tooLarge);
      }
      return PolicyEnvelope._(message.policy, signatureBlock(message.rootSigs));
    } on MalformedCryptoMessageException {
      throw PolicyException(PolicyDecision.malformed);
    }
  }

  /// The wire bytes of a policy and its root signatures, with nothing that is
  /// not signed, unmodifiable.
  static Uint8List encode(List<int> policy, SignatureBlock rootSigs) =>
      WireSignedPolicy(
        policy: policy,
        rootSigs: wireSignatures(rootSigs),
      ).encode().asUnmodifiableView();
}
