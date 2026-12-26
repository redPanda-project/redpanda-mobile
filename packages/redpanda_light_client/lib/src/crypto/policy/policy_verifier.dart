import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../proto/proto.dart';
import '../suite/suite.dart';
import 'equivocation.dart';
import 'policy_content.dart';
import 'policy_decision.dart';
import 'policy_envelope.dart';
import 'policy_store.dart';
import 'root.dart';

/// A signed policy split and parsed, nothing about it judged yet.
final class PolicyCandidate {
  final PolicyEnvelope envelope;
  final WireCryptoPolicy message;

  PolicyCandidate._(this.envelope, this.message);

  /// The epoch it states, 0 if out of range.
  int get epoch => message.epoch < 0 ? 0 : message.epoch;
}

/// A policy whose root signatures verified, with its wire bytes encoded anew.
final class VerifiedPolicy {
  final PolicyContent content;
  final Uint8List signedPolicy;

  VerifiedPolicy._(this.content, this.signedPolicy);
}

/// The epoch and the signed bytes of a policy whose root signatures verified.
typedef RootSignedPolicy = ({int epoch, Uint8List policy});

/// The judgement of a verifier. [PolicyDecision.applied] means verified and to
/// be applied; [verified] is set for it only.
typedef Verification = ({PolicyDecision decision, VerifiedPolicy? verified});

Verification _refused(PolicyDecision decision) =>
    (decision: decision, verified: null);

/// Judges a signed policy against one trusted root, cheapest check first:
/// size, envelope, protobuf, epoch range, epoch floor, root profile,
/// comparison with the effective and the unsupported stored policy, content,
/// form of the signatures, signatures (the cheap one first). Nothing is
/// verified cryptographically before the last step.
@internal
final class PolicyVerifier {
  final PolicyLimits _limits;
  final RootProfile _root;
  final int _minPolicyEpoch;

  PolicyVerifier(SuiteRegistry registry, TrustedRoot root)
    : _limits = registry.policyLimits,
      _root = root.profile,
      _minPolicyEpoch = root.minPolicyEpoch;

  /// Size, envelope and protobuf of a `SignedPolicy`. Throws
  /// [PolicyException].
  PolicyCandidate screen(List<int> wire) {
    final envelope = PolicyEnvelope.decode(_limits, wire);
    try {
      return PolicyCandidate._(
        envelope,
        WireCryptoPolicy.parse(envelope.policy),
      );
    } on MalformedCryptoMessageException {
      throw PolicyException(PolicyDecision.malformed);
    }
  }

  /// What epoch range, epoch floor and root profile alone rule out.
  PolicyDecision? refusedByHeader(PolicyCandidate candidate) {
    final message = candidate.message;
    // uint64 on the wire: values from 2^63 are negative here
    if (message.epoch <= 0) return PolicyDecision.malformed;
    if (message.epoch < _minPolicyEpoch) return PolicyDecision.belowFloor;
    if (message.rootProfile != _root.id) return PolicyDecision.wrongRoot;
    return null;
  }

  /// A policy on its own: everything, compared with no other.
  Future<Verification> verifyAlone(
    List<int> wire,
    EquivocationWatch watch,
  ) async {
    try {
      final candidate = screen(wire);
      final refused = refusedByHeader(candidate);
      if (refused != null) return _refused(refused);
      return await verify(candidate, null, 0, watch);
    } on PolicyException catch (e) {
      return _refused(e.decision);
    }
  }

  /// The rest of the checks, for a candidate that [refusedByHeader] lets pass.
  ///
  /// [effective] is the policy in effect, null to verify a policy on its own.
  /// [unsupportedEpoch] is the epoch of a stored policy this build cannot use,
  /// 0 if there is none; nothing up to it is verified except another policy of
  /// the effective epoch, which is only reported. [watch] is told about such a
  /// one.
  Future<Verification> verify(
    PolicyCandidate candidate,
    PolicyContent? effective,
    int unsupportedEpoch,
    EquivocationWatch watch,
  ) async {
    final envelope = candidate.envelope;
    final bytes = envelope.policy;
    final message = candidate.message;
    var sameEpoch = false;
    if (effective != null) {
      if (message.epoch < effective.epoch) {
        return _refused(PolicyDecision.lowerEpoch);
      }
      sameEpoch = message.epoch == effective.epoch;
    }
    if (sameEpoch && sameBytes(bytes, effective!.bytes)) {
      return _refused(PolicyDecision.same);
    }
    if (!sameEpoch && message.epoch <= unsupportedEpoch) {
      return _refused(PolicyDecision.superseded);
    }
    final PolicyContent content;
    try {
      content = PolicyContent.of(_limits, message, bytes);
    } on PolicyException catch (e) {
      return _refused(e.decision);
    }
    if (!_root.hasShape(envelope.rootSigs)) {
      return _refused(PolicyDecision.signatureShape);
    }
    if (sameEpoch) {
      return _refused(await _secondOfItsEpoch(content, envelope, watch));
    }
    if (!await _root.verify(RootPurpose.policy, bytes, envelope.rootSigs)) {
      return _refused(PolicyDecision.badSignature);
    }
    return (
      decision: PolicyDecision.applied,
      verified: VerifiedPolicy._(
        content,
        PolicyEnvelope.encode(bytes, envelope.rootSigs),
      ),
    );
  }

  /// A policy that this root signed, whatever this build makes of its content:
  /// the limits of the registry do not apply, only
  /// [PolicyStore.maxStoredBytes]. For the stored policy only; null if it is
  /// not such a policy.
  Future<RootSignedPolicy?> signed(List<int> wire) async {
    if (wire.length > PolicyStore.maxStoredBytes) return null;
    try {
      final envelope = WireSignedPolicy.parse(wire);
      final message = WireCryptoPolicy.parse(envelope.policy);
      if (message.epoch > 0 &&
          message.rootProfile == _root.id &&
          await _root.verify(
            RootPurpose.policy,
            envelope.policy,
            signatureBlock(envelope.rootSigs),
          )) {
        return (epoch: message.epoch, policy: envelope.policy);
      }
      return null;
    } on MalformedCryptoMessageException {
      return null;
    }
  }

  Future<PolicyDecision> _secondOfItsEpoch(
    PolicyContent content,
    PolicyEnvelope envelope,
    EquivocationWatch watch,
  ) async {
    final bytes = envelope.policy;
    if (!await _root.verifyCheapest(
      RootPurpose.policy,
      bytes,
      envelope.rootSigs,
    )) {
      return PolicyDecision.badSignature;
    }
    // reported from here on: a mangled copy sent first must not silence the
    // genuine one
    if (watch.suspect(content.epoch)) {
      if (!await _root.verify(RootPurpose.policy, bytes, envelope.rootSigs)) {
        return PolicyDecision.badSignature;
      }
      watch.proven(content.epoch);
    }
    return PolicyDecision.equivocation;
  }
}

@internal
bool sameBytes(List<int> a, List<int>? b) {
  if (b == null || a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
