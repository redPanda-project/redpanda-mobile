import 'dart:typed_data';

import '../api/api.dart';
import '../proto/proto.dart';
import '../suite/suite.dart';

/// The immutable keys of a direct identity (MS-CA spec §3.3): a typed key set
/// without a bundle, as used for mailbox auth and DHT record signers.
///
/// ```
/// tlv       = for each key, ascending AlgId: u16(alg_id) ‖ u16(len) ‖ key
/// signer_id = SHA-256("rp-direct-identity-v1" ‖ tlv)
/// ```
///
/// An instance holds exactly one valid key for every algorithm of the
/// signature set S-C. Java: `im.redpanda.crypto.identity.DirectIdentity`.
final class DirectIdentity {
  /// The encoded key set, unmodifiable.
  final Uint8List tlv;

  /// 32 bytes, unmodifiable.
  final Uint8List signerId;

  /// One key per algorithm, ascending.
  final List<PublicKey> keys;

  final SignatureSet _set;

  DirectIdentity._(this._set, this.keys, this.tlv, this.signerId);

  static const String _setName = 'S-C';

  static SignatureSet _setOf(SuiteRegistry registry) =>
      registry.signatureSet(_setName);

  static FormatException _refused(String why) =>
      FormatException('not a direct identity: $why');

  /// The identity of [publicKeys], one per algorithm of the set, strictly
  /// ascending. Throws [FormatException] for anything else.
  factory DirectIdentity.of(
    SuiteRegistry registry,
    List<PublicKey> publicKeys,
  ) {
    final set = _setOf(registry);
    final members = set.members;
    if (publicKeys.length != members.length) throw _refused('key count');
    final tlv = BytesBuilder();
    final keys = <PublicKey>[];
    for (var i = 0; i < members.length; i++) {
      final member = members[i];
      final key = publicKeys[i];
      if (key.alg != member.id) throw _refused('algorithms or their order');
      final bytes = key.bytes;
      if (bytes.length != member.publicKeyLength ||
          !member.verifier.isValidPublicKey(bytes)) {
        throw _refused('no public key of ${member.id}');
      }
      member.id.writeTo(tlv);
      tlv
        ..add([bytes.length >> 8, bytes.length & 0xff])
        ..add(bytes);
      keys.add(member.verifier.publicKeyFromBytes(bytes));
    }
    final encoded = tlv.takeBytes().asUnmodifiableView();
    final signerId = registry.fixedPurposeDigest(FixedPurpose.fingerprint).hash(
      [...latin1Bytes('rp-direct-identity-v1'), ...encoded],
    );
    return DirectIdentity._(
      set,
      List.unmodifiable(keys),
      encoded,
      signerId.asUnmodifiableView(),
    );
  }

  /// The identity of the values of a `repeated TypedKey` field, with the
  /// rules of [DirectIdentity.of].
  factory DirectIdentity.fromWire(
    SuiteRegistry registry,
    List<WireTypedKey> typedKeys,
  ) {
    final members = _setOf(registry).members;
    // before anything is copied
    if (typedKeys.length != members.length) throw _refused('key count');
    final publicKeys = <PublicKey>[];
    for (var i = 0; i < members.length; i++) {
      final typed = typedKeys[i];
      final member = members[i];
      if (typed.algId != algIdValue(member.id) ||
          typed.key.length != member.publicKeyLength ||
          !member.verifier.isValidPublicKey(typed.key)) {
        throw _refused('no key of ${member.id}');
      }
      publicKeys.add(member.verifier.publicKeyFromBytes(typed.key));
    }
    return DirectIdentity.of(registry, publicKeys);
  }

  /// The keys as the values of a `repeated TypedKey` field, ascending.
  List<WireTypedKey> toWire() => [
    for (final key in keys) WireTypedKey(algIdValue(key.alg), key.bytes),
  ];

  /// Whether [block] holds exactly one valid signature of every key.
  Future<bool> verify(
    List<int> context,
    List<int> message,
    SignatureBlock block,
  ) => _set.verify(
    {for (final key in keys) key.alg: key},
    context,
    message,
    block,
  );
}

/// A [DirectIdentity] together with its private keys.
final class DirectSigner {
  static const int seedLength = 32;

  final DirectIdentity identity;

  final Map<AlgId, PrivateKey> _privateKeys;

  DirectSigner._(this.identity, this._privateKeys);

  /// The same keys for the same secret seed: each algorithm of the set derives
  /// its pair from the seed with the empty label. Throws [ArgumentError] for a
  /// seed of another length than [seedLength].
  static Future<DirectSigner> fromSeed(
    SuiteRegistry registry,
    List<int> seed,
  ) async {
    if (seed.length != seedLength) {
      throw ArgumentError('the seed of a direct identity has 32 bytes');
    }
    final own = Uint8List.fromList(seed);
    final pairs = [
      for (final member in DirectIdentity._setOf(registry).members)
        await member.signer.deriveKeyPair(own, ''),
    ];
    return DirectSigner._(
      DirectIdentity.of(registry, [for (final pair in pairs) pair.publicKey]),
      {for (final pair in pairs) pair.privateKey.alg: pair.privateKey},
    );
  }

  /// One signature of every key, see [SignatureSet.sign].
  Future<SignatureBlock> sign(List<int> context, List<int> message) =>
      identity._set.sign(_privateKeys, context, message);
}
