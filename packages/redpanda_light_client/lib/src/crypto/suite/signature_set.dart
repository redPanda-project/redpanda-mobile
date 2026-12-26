import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../api/api.dart';
import 'registry_rows.dart';
import 'suites.dart';

/// A named signature set (MS-CA spec §2.3, for example `S-H`) or anchor set
/// (§3.1): a fixed list of signature algorithms, ascending by id. A message is
/// signed by every member; the result is a [SignatureBlock] with one entry per
/// member (§2.4). Java: `im.redpanda.crypto.suite.SignatureSet`.
///
/// Every member signs the same bytes, `rp-sig-v1`:
///
/// ```
/// "rp-sig-v1" ‖ u8(len(context)) ‖ context ‖ u16(n) ‖ u16(alg_id_i)… ‖ message
/// ```
///
/// with the ASCII prefix, big-endian `u16` and the complete id list of the
/// set. The id list is signed, so a component taken from a block of another
/// set does not verify here.
///
/// Registered, not yet used by protocol code; protocol 23 signs the message as
/// given with a single [SignatureScheme].
final class SignatureSet {
  /// Encoding name of the composite signature, also the ASCII prefix of the
  /// signed bytes.
  static const String encoding = 'rp-sig-v1';

  /// Largest context in bytes: its length is written as one byte.
  static const int maxContextLength = 0xFF;

  /// Registry name of the set.
  final String name;

  /// The algorithms with their ports, ascending by id; unmodifiable.
  final List<SignatureScheme> members;

  /// Throws [ArgumentError] for a blank name, without a member, or unless
  /// [members] are in strictly ascending id order (so none is named twice).
  SignatureSet({required this.name, required Iterable<SignatureScheme> members})
    : members = List.unmodifiable(members) {
    if (name.trim().isEmpty) {
      throw ArgumentError('a signature set needs a name');
    }
    if (this.members.isEmpty) {
      throw ArgumentError('signature set $name has no member');
    }
    for (var i = 1; i < this.members.length; i++) {
      final previous = this.members[i - 1].id;
      final current = this.members[i].id;
      if (compareUnsigned(previous.toBytes(), current.toBytes()) >= 0) {
        throw ArgumentError(
          'signature set $name must name its algorithms once each, in '
          'ascending AlgId order: $current follows $previous',
        );
      }
    }
  }

  /// The algorithms of the set, ascending: the id list every member signs.
  List<AlgId> get algIds => [for (final member in members) member.id];

  /// Signs [message] with every member, with exactly one private key per
  /// member in [keys].
  ///
  /// Throws [ArgumentError] for a missing or an additional key, a key of
  /// another algorithm than its map key, or a context over
  /// [maxContextLength].
  Future<SignatureBlock> sign(
    Map<AlgId, PrivateKey> keys,
    List<int> context,
    List<int> message,
  ) async {
    // Both taken before the first await: the caller may reuse its buffers.
    return _signBytes(Map.of(keys), signedBytes(context, message));
  }

  Future<SignatureBlock> _signBytes(
    Map<AlgId, PrivateKey> own,
    Uint8List signed,
  ) async {
    if (own.length != members.length ||
        members.any((member) => own[member.id]?.alg != member.id)) {
      throw ArgumentError(
        'signature set $name needs exactly one private key for each of '
        '$algIds, got ${own.values.toList()} for ${own.keys.toList()}',
      );
    }
    return SignatureBlock([
      for (final member in members)
        SignatureBlockEntry(
          member.id,
          await member.signer.sign(own[member.id]!, signed),
        ),
    ]);
  }

  /// True iff [block] holds exactly one entry for every member and no other,
  /// and every entry verifies. A block with another list of entries is
  /// rejected before any verifier runs; the members are then verified in
  /// ascending id order up to the first failure.
  ///
  /// `false` for everything the peer determines: the message, the block and
  /// the public keys (a missing, additional or wrong-algorithm key included).
  /// The context is the caller's fixed domain separation: one over
  /// [maxContextLength] is an [ArgumentError].
  ///
  /// As for [Verifier.verify], `false` is not a lasting proof that the block
  /// is invalid.
  Future<bool> verify(
    Map<AlgId, PublicKey> publicKeys,
    List<int> context,
    List<int> message,
    SignatureBlock block,
  ) async {
    // Both taken before the first await: the caller may reuse its buffers.
    return _verifyBytes(
      Map.of(publicKeys),
      signedBytes(context, message),
      block,
      members.length,
    );
  }

  /// Verifies the first [count] members over [signed]; block and keys must
  /// still be those of the whole set.
  Future<bool> _verifyBytes(
    Map<AlgId, PublicKey> keys,
    Uint8List signed,
    SignatureBlock block,
    int count,
  ) async {
    final entries = block.entries;
    if (entries.length != members.length || keys.length != members.length) {
      return false;
    }
    for (var i = 0; i < members.length; i++) {
      final id = members[i].id;
      if (entries[i].alg != id || keys[id]?.alg != id) return false;
    }
    for (var i = 0; i < count; i++) {
      final member = members[i];
      final valid = await member.verifier.verify(
        keys[member.id]!,
        signed,
        entries[i].signature,
      );
      if (!valid) return false;
    }
    return true;
  }

  /// The bytes every member signs (`rp-sig-v1`), unmodifiable; built here and
  /// nowhere else. Throws [ArgumentError] for a context over
  /// [maxContextLength].
  @visibleForTesting
  Uint8List signedBytes(List<int> context, List<int> message) {
    if (context.length > maxContextLength) {
      throw ArgumentError(
        'signature context is ${context.length} bytes, at most '
        '$maxContextLength are allowed',
      );
    }
    final count = members.length;
    final out = BytesBuilder()
      ..add(latin1Bytes(encoding))
      ..addByte(context.length)
      ..add(context)
      ..add([count >> 8, count & 0xff]);
    for (final member in members) {
      member.id.writeTo(out);
    }
    out.add(message);
    return out.takeBytes().asUnmodifiableView();
  }

  @override
  String toString() => 'SignatureSet($name, $algIds)';
}

/// What a root signature is for: the fixed prefix of the signed bytes.
enum RootPurpose {
  /// A crypto policy (MS-CA spec §6.1).
  policy('rp-policy-v1');

  const RootPurpose(this._prefix);

  final String _prefix;

  Uint8List _signedBytes(List<int> message) =>
      (BytesBuilder()
            ..add(latin1Bytes(_prefix))
            ..add(message))
          .takeBytes();
}

/// The algorithms of a root profile (MS-CA spec §7). Every member signs, every
/// signature must verify. Java: `im.redpanda.crypto.suite.RootSignatureSet`.
///
/// The signed bytes are the ASCII prefix of the [RootPurpose] followed by the
/// message, without an id list and without a context: the profile id is part
/// of the signed message. They differ from those of a [SignatureSet].
final class RootSignatureSet {
  final int profileId;

  /// Whether this is a testnet profile.
  final bool testnet;

  /// Member order and signature mechanics only; never handed out.
  final SignatureSet _set;

  /// The profile of [row] with its [members]. Throws [ArgumentError] for an id
  /// outside `1..0xFFFF`, or as [SignatureSet] does.
  RootSignatureSet(RootProfileRow row, Iterable<SignatureScheme> members)
    : profileId = row.id,
      testnet = row.testnet,
      _set = SignatureSet(name: row.name, members: members) {
    if (profileId <= 0 || profileId > 0xFFFF) {
      throw ArgumentError('root profile id out of range: $profileId');
    }
  }

  String get name => _set.name;

  /// The algorithms, ascending.
  List<AlgId> get algIds => _set.algIds;

  /// The key handles of one encoded public key per member, ascending by id.
  /// Throws [ArgumentError] for another number of keys, a key of the wrong
  /// length or one its [Verifier.isValidPublicKey] refuses.
  Map<AlgId, PublicKey> publicKeys(List<List<int>> encodedAscending) {
    final members = _set.members;
    if (encodedAscending.length != members.length) {
      throw ArgumentError(
        'root profile $name needs ${members.length} public keys',
      );
    }
    for (var i = 0; i < members.length; i++) {
      if (encodedAscending[i].length != members[i].publicKeyLength) {
        throw ArgumentError(
          'root profile $name: a public key of ${members[i].id} has '
          '${members[i].publicKeyLength} bytes',
        );
      }
      if (!members[i].verifier.isValidPublicKey(encodedAscending[i])) {
        throw ArgumentError(
          'root profile $name: not a public key of ${members[i].id}',
        );
      }
    }
    return Map.unmodifiable({
      for (var i = 0; i < members.length; i++)
        members[i].id: members[i].verifier.publicKeyFromBytes(
          encodedAscending[i],
        ),
    });
  }

  /// Signs with every member; keys as for [SignatureSet.sign].
  Future<SignatureBlock> sign(
    Map<AlgId, PrivateKey> keys,
    RootPurpose purpose,
    List<int> message,
  ) => _set._signBytes(Map.of(keys), purpose._signedBytes(message));

  /// Whether [block] has exactly one entry per member, each of the member's
  /// signature length. No signature is verified.
  bool hasShape(SignatureBlock block) {
    final members = _set.members;
    final entries = block.entries;
    if (entries.length != members.length) return false;
    for (var i = 0; i < members.length; i++) {
      if (entries[i].alg != members[i].id ||
          entries[i].signature.length != members[i].signatureLength) {
        return false;
      }
    }
    return true;
  }

  /// Whether every member's signature verifies, Ed25519 (the lowest id) first,
  /// stopping at the first failure. A block without [hasShape] or a wrong key
  /// set is `false` before any verifier runs.
  Future<bool> verify(
    Map<AlgId, PublicKey> publicKeys,
    RootPurpose purpose,
    List<int> message,
    SignatureBlock block,
  ) => _verifyFirst(publicKeys, purpose, message, block, _set.members.length);

  /// Like [verify], but runs the first member only. A `true` is not an
  /// acceptance.
  Future<bool> verifyCheapest(
    Map<AlgId, PublicKey> publicKeys,
    RootPurpose purpose,
    List<int> message,
    SignatureBlock block,
  ) => _verifyFirst(publicKeys, purpose, message, block, 1);

  Future<bool> _verifyFirst(
    Map<AlgId, PublicKey> publicKeys,
    RootPurpose purpose,
    List<int> message,
    SignatureBlock block,
    int count,
  ) async =>
      hasShape(block) &&
      await _set._verifyBytes(
        Map.of(publicKeys),
        purpose._signedBytes(message),
        block,
        count,
      );

  @override
  String toString() => 'RootSignatureSet($name, $profileId, $algIds)';
}
