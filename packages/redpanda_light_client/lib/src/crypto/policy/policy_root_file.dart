import 'dart:convert';

import '../suite/suite.dart';
import 'policy_store.dart';
import 'root.dart';

/// Room for a baseline of [PolicyStore.maxStoredBytes] as Base64 in JSON, and
/// the keys.
const int maxPolicyRootLength = 2 * PolicyStore.maxStoredBytes;

/// Reads a trusted root, public data only:
///
/// ```
/// {"format":"redpanda-policy-root","version":1,"rootProfile":32769,
///  "minPolicyEpoch":1,"publicKeys":["..."],"signedBaseline":"..."}
/// ```
///
/// The keys are Base64, one per algorithm of the profile, ascending by
/// algorithm; the baseline is the Base64 of a `SignedPolicy`. Java:
/// `im.redpanda.core.PolicyRootFile`.
///
/// Every fault in [text] is a [FormatException].
TrustedRoot parsePolicyRoot(SuiteRegistry registry, String text) {
  if (text.length > maxPolicyRootLength) {
    throw const FormatException('too large to describe a root');
  }
  try {
    final json = jsonDecode(text) as Map<String, dynamic>;
    if (json['format'] != 'redpanda-policy-root' || json['version'] != 1) {
      throw const FormatException('not a redpanda-policy-root of version 1');
    }
    return TrustedRoot(
      RootProfile.of(registry, _whole(json, 'rootProfile'), [
        for (final key in json['publicKeys'] as List<dynamic>)
          base64.decode(key as String),
      ]),
      _whole(json, 'minPolicyEpoch'),
      base64.decode(json['signedBaseline'] as String),
    );
  } on FormatException {
    rethrow;
  } catch (e) {
    // whatever the text is, a caller has one thing to catch
    throw FormatException('not a root: $e');
  }
}

/// A number without a fraction that fits into 64 bits.
int _whole(Map<String, dynamic> json, String member) {
  final value = json[member];
  if (value is int) return value;
  // 2^63
  const limit = 9223372036854775808.0;
  if (value is double &&
      value >= -limit &&
      value < limit &&
      value == value.truncateToDouble()) {
    return value.toInt();
  }
  throw FormatException("member '$member' is not a whole number");
}
