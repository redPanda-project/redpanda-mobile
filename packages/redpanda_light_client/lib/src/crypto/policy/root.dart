import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../api/api.dart';
import '../suite/suite.dart';
import 'policy_root_file.dart';

/// A root profile bound to the public keys a build trusts.
final class RootProfile {
  final RootSignatureSet _algorithms;
  final Map<AlgId, PublicKey> _keys;

  RootProfile._(this._algorithms, this._keys);

  /// The profile [id] of [registry] with one encoded key per algorithm,
  /// ascending by algorithm. Throws [ArgumentError] for an unknown profile,
  /// another number of keys or a key that is none of its algorithm.
  factory RootProfile.of(
    SuiteRegistry registry,
    int id,
    List<List<int>> publicKeysAscending,
  ) {
    final algorithms =
        registry.rootProfile(id) ??
        (throw ArgumentError('unknown root profile: $id'));
    return RootProfile._(
      algorithms,
      algorithms.publicKeys(publicKeysAscending),
    );
  }

  int get id => _algorithms.profileId;

  bool get testnet => _algorithms.testnet;

  /// See [RootSignatureSet.verify]. The profile id is not compared: every
  /// signed message names a root profile, and the caller must require that it
  /// equals [id].
  Future<bool> verify(
    RootPurpose purpose,
    List<int> message,
    SignatureBlock block,
  ) => _algorithms.verify(_keys, purpose, message, block);

  /// See [RootSignatureSet.hasShape].
  bool hasShape(SignatureBlock block) => _algorithms.hasShape(block);

  /// See [RootSignatureSet.verifyCheapest].
  Future<bool> verifyCheapest(
    RootPurpose purpose,
    List<int> message,
    SignatureBlock block,
  ) => _algorithms.verifyCheapest(_keys, purpose, message, block);

  @override
  String toString() => 'RootProfile[${_algorithms.name} $id]';
}

/// Everything a build knows about its root.
final class TrustedRoot {
  final RootProfile profile;

  /// The lowest epoch this build accepts (`MIN_POLICY_EPOCH`), at least 1.
  final int minPolicyEpoch;

  /// The embedded `SignedPolicy`, unmodifiable; not verified here.
  final Uint8List signedBaseline;

  /// Throws [ArgumentError] if the epoch is below 1 or the baseline is empty.
  TrustedRoot(this.profile, this.minPolicyEpoch, List<int> signedBaseline)
    : signedBaseline = Uint8List.fromList(signedBaseline).asUnmodifiableView() {
    if (minPolicyEpoch < 1) {
      throw ArgumentError('minPolicyEpoch must be at least 1: $minPolicyEpoch');
    }
    if (signedBaseline.isEmpty) {
      throw ArgumentError('signedBaseline is empty');
    }
  }
}

/// The build switch for the embedded root, and which root a build therefore
/// trusts.
abstract final class EmbeddedRoot {
  /// Off on main: no root is embedded. The bridge release turns this on and
  /// embeds the testnet root.
  static const bool active = false;

  /// The embedded root in the format of [parsePolicyRoot].
  static const String? content = null;

  /// The root this build embeds, null if it has none. Throws [StateError] if
  /// [content] does not describe a root.
  static TrustedRoot? embedded(SuiteRegistry registry) {
    const text = content;
    if (text == null) return null;
    try {
      return parsePolicyRoot(registry, text);
    } on FormatException catch (e) {
      throw StateError('broken embedded root: ${e.message}');
    }
  }

  /// The root to trust, as [active] decides. With the switch on only the
  /// embedded one counts, with it off only the injected one; the other one is
  /// not asked for. The result can therefore be a test root and must never
  /// verify updates. Throws [StateError] if the switch is on and there is no
  /// embedded root.
  static TrustedRoot? choose(
    TrustedRoot? Function() embedded,
    TrustedRoot? Function() injected,
  ) => chooseWith(active, embedded, injected);

  /// [choose] with either position of the switch.
  @visibleForTesting
  static TrustedRoot? chooseWith(
    bool switchedOn,
    TrustedRoot? Function() embedded,
    TrustedRoot? Function() injected,
  ) {
    if (!switchedOn) return injected();
    return embedded() ??
        (throw StateError('the root switch is on but no root is embedded'));
  }
}
