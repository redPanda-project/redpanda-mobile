import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../api/api.dart';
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
    final signed = signedBytes(context, message);
    final own = Map.of(keys);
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
    final signed = signedBytes(context, message);
    final keys = Map.of(publicKeys);
    final entries = block.entries;
    if (entries.length != members.length || keys.length != members.length) {
      return false;
    }
    for (var i = 0; i < members.length; i++) {
      final id = members[i].id;
      if (entries[i].alg != id || keys[id]?.alg != id) return false;
    }
    for (var i = 0; i < members.length; i++) {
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
