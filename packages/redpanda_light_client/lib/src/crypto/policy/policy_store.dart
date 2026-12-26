import 'dart:typed_data';

/// The stored policy cannot be read or written.
final class PolicyStoreException implements Exception {
  final String message;

  PolicyStoreException(this.message);

  @override
  String toString() => 'PolicyStoreException: $message';
}

/// Port: the one place where the newest applied signed policy is kept.
///
/// An adapter bounds the time of every call and throws [PolicyStoreException]
/// when it is up: a call that never completes stops all policy handling. Any
/// other [Exception] counts the same.
///
/// Writes must not overtake each other: a [save] that was given up on may not
/// land after a later one, also not one of an earlier holder of the store.
abstract interface class PolicyStore {
  /// No policy is larger than this, whatever the limits of a build. An adapter
  /// reads up to here, so that a policy written by a later release with wider
  /// limits is still handed over.
  static const int maxStoredBytes = 1 << 20;

  /// The stored `SignedPolicy`, not verified; null if nothing is stored.
  /// Something that is there but holds no readable policy is empty bytes, so
  /// that it is judged and reported as rejected.
  ///
  /// Only what is stored durably is returned: a policy read here takes effect
  /// without being written again. Throws [PolicyStoreException] if it cannot be
  /// read just now, so that it is unknown what is stored.
  Future<Uint8List?> load();

  /// Replaces the stored policy as a whole, durably when the future completes.
  /// Throws [PolicyStoreException] if that is not confirmed; the old or the new
  /// policy is then stored, never a mixture.
  ///
  /// Another holder of the store may have written since the last [load]. A
  /// newer policy of it must not be lost: in the transaction that writes,
  /// compare with what was last handed over as stored, and throw if something
  /// else is there. Where nothing is stored, writing loses nothing.
  Future<void> save(Uint8List signedPolicy);
}
