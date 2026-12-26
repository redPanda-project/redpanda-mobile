import 'dart:typed_data';

import 'bytes.dart';
import 'ids.dart';

/// One component of a [SignatureBlock]: the algorithm and its signature.
final class SignatureBlockEntry {
  final AlgId alg;
  final Uint8List _signature;

  /// Copies [signature]. Its length is not checked here: a verifier answers
  /// `false` for a wrong one.
  SignatureBlockEntry(this.alg, List<int> signature)
    : _signature = Uint8List.fromList(signature);

  /// The signature as an unmodifiable view (no copy).
  Uint8List get signature => _signature.asUnmodifiableView();

  @override
  String toString() => '$alg:${_signature.length}B';
}

/// A composite signature (MS-CA spec §2.4): one `(AlgId, signature)` entry per
/// member of the signer's signature set, in strictly ascending id order. Java:
/// `im.redpanda.crypto.SignatureBlock`.
///
/// Immutable, and never reordered or deduplicated. Whether its entries are the
/// right ones is not a property of the block: the required set comes from the
/// signer's identity, and `SignatureSet.verify` (`suite/`) checks it. The
/// wire encoding is in `proto/`.
final class SignatureBlock {
  /// The components, ascending by id; unmodifiable.
  final List<SignatureBlockEntry> entries;

  /// A block comes from the peer, so a list that is not strictly ascending by
  /// id (which includes two entries for one id) is a [FormatException].
  factory SignatureBlock(Iterable<SignatureBlockEntry> entries) {
    final copy = List<SignatureBlockEntry>.unmodifiable(entries);
    for (var i = 1; i < copy.length; i++) {
      if (compareUnsigned(copy[i - 1].alg.toBytes(), copy[i].alg.toBytes()) >=
          0) {
        throw FormatException(
          'signature block entries must be in strictly ascending AlgId order '
          'without duplicates: ${copy[i].alg} follows ${copy[i - 1].alg}',
        );
      }
    }
    return SignatureBlock._(copy);
  }

  const SignatureBlock._(this.entries);

  /// The ids of the entries, ascending.
  List<AlgId> get algIds => [for (final entry in entries) entry.alg];

  @override
  String toString() => 'SignatureBlock$entries';
}
