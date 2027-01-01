import 'dart:typed_data';

import 'package:redpanda_light_client/src/domain/state_update.dart';

/// What a protocol-24 client keeps in the app's database: the newest signed
/// crypto policy and what it knows about other identities. The client asks for
/// writes with state updates; the app hands the stored content back at start
/// (`restoreCryptoState`).

/// One identity: its verified key bundle or, without the bytes, a tombstone.
class StoredBundle {
  final Uint8List fingerprint;
  final int seq;
  final Uint8List bundleHash;

  /// Unix seconds.
  final int keepUntil;
  final Uint8List? signedBundle;

  const StoredBundle({
    required this.fingerprint,
    required this.seq,
    required this.bundleHash,
    required this.keepUntil,
    this.signedBundle,
  });

  /// Both are SHA-256 hashes. A row with another length is of no use.
  bool get hasUsableLengths =>
      fingerprint.length == 32 && bundleHash.length == 32;
}

/// What the app read from its database.
class StoredCryptoState {
  /// The stored `SignedPolicy`, null if nothing is stored.
  final Uint8List? signedPolicy;

  /// Reading failed, so it is unknown what is stored: nothing is written
  /// over it.
  final bool policyUnreadable;

  /// Least recently changed first.
  final List<StoredBundle> bundles;

  const StoredCryptoState({
    this.signedPolicy,
    this.policyUnreadable = false,
    this.bundles = const [],
  });
}

/// Store [signedPolicy] durably and then call `confirmPolicyPersisted`; it
/// takes effect only after that.
class PolicyStoreRequest extends StateUpdate {
  final Uint8List signedPolicy;

  /// What the client knows to be stored, null for nothing. If something else
  /// is stored by now, it must not be overwritten.
  final Uint8List? replaces;

  const PolicyStoreRequest({required this.signedPolicy, this.replaces});

  @override
  // The policy belongs to no chat.
  String? get batchChannelId => null;
}

/// Identities whose stored state changed.
class BundleCacheUpdate extends StateUpdate {
  final List<StoredBundle> upserts;

  /// Fingerprints to delete.
  final List<Uint8List> removed;

  const BundleCacheUpdate({this.upserts = const [], this.removed = const []});

  @override
  // Identities are not kept per chat.
  String? get batchChannelId => null;
}

/// The crypto policy in effect, published once it is known and on every change.
class CryptoPolicyStatus extends StateUpdate {
  final int epoch;

  /// The policy leaves a layer without a suite this build can use.
  final bool updateRequired;

  const CryptoPolicyStatus({required this.epoch, required this.updateRequired});

  @override
  // Only shown, never stored.
  String? get batchChannelId => null;
}
