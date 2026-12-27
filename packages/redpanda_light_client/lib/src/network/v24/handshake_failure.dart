import 'package:meta/meta.dart';

import '../../crypto/identity/identity.dart';
import 'frame_reader.dart';

/// Why a protocol-24 connection is given up; every one of them closes it. The
/// values are those of `im.redpanda.transport.v24.HandshakeFailureV24` that a
/// dialer without an identity can meet.
enum HandshakeFailure {
  unexpectedType,
  frameTooLong,
  frameTooShort,
  malformedMessage,
  bodyNotEmpty,
  badNonce,
  badSuiteList,
  badSuiteId,
  duplicateSuite,
  badSelectedSuite,
  badPolicyEpoch,
  badRetry,
  badAlert,
  policyRejected,
  kemWrongLength,
  kemDecapsulationRejected,
  badIdentity,
  refOutdated(refusal: true),
  pinMismatch,
  badSignatureBlock,
  macMismatch,
  noCommonSuite(refusal: true),
  recordFailed,
  bundleMismatch,
  bundleRefused,
  bundleUnacceptable(refusal: true),
  signatureInvalid,
  suiteNotAccepted(refusal: true),

  /// An unexpected error on this side, not a rule of the protocol.
  internalError,

  /// The handshake was given up with `abort` before the call ended.
  aborted;

  const HandshakeFailure({this.refusal = false});

  /// Whether it can be met with a node that is as it should be: one side
  /// refuses a suite or a bundle by its policy, clock or what it knows. Every
  /// other value tells of the peer's messages or of this side. A
  /// [noCommonSuite] that answers an `Alert` is not authenticated.
  final bool refusal;

  static HandshakeFailure ofFrameFault(FrameFault fault) => switch (fault) {
    FrameFault.unexpectedType => unexpectedType,
    FrameFault.tooLong => frameTooLong,
    FrameFault.tooShort => frameTooShort,
  };
}

/// The connection has to be closed.
final class HandshakeException implements Exception {
  final HandshakeFailure failure;

  /// The fingerprint the node has named, for [HandshakeFailure.pinMismatch].
  @visibleForTesting
  final Fingerprint? found;

  HandshakeException(this.failure, {this.found});

  @override
  String toString() => 'HandshakeException: ${failure.name}';
}
