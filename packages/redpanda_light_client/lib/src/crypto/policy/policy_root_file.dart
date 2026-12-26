import 'dart:convert';
import 'dart:typed_data';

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
/// Base64 is the standard alphabet with padding. Java also takes it without;
/// Dart does not.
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
          _base64(key as String),
      ]),
      _whole(json, 'minPolicyEpoch'),
      _base64(json['signedBaseline'] as String),
    );
  } on FormatException {
    rethrow;
  } catch (e) {
    // whatever the text is, a caller has one thing to catch
    throw FormatException('not a root: $e');
  }
}

/// `base64.decode` alone takes the URL alphabet and `%3D` too.
Uint8List _base64(String text) {
  if (!_standardBase64.hasMatch(text)) {
    throw const FormatException('not standard Base64');
  }
  return base64.decode(text);
}

final RegExp _standardBase64 = RegExp(r'^[A-Za-z0-9+/]*={0,2}$');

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
