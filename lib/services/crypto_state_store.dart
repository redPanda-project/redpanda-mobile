import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

/// The database side of the client's crypto state (protocol 24): reads it for
/// the start and writes what the client asks for. Nothing here judges a policy
/// or a bundle; the network isolate does.
class CryptoStateStore {
  final RedPandaClient _client;
  final AppDatabase _db;

  CryptoStateStore(this._client, this._db);

  /// Hands the stored state to the client. Never throws; does nothing, and
  /// reads nothing, without [RedPandaClient.keepsCryptoState].
  Future<void> restore() async {
    if (!_client.keepsCryptoState) return;
    Uint8List? policy;
    var unreadable = false;
    try {
      policy = await _storedPolicy();
    } catch (e) {
      debugPrint('CryptoStateStore: failed to read the stored policy: $e');
      unreadable = true;
    }
    var bundles = const <StoredBundle>[];
    try {
      bundles = await _bundles();
    } catch (e) {
      debugPrint('CryptoStateStore: failed to read the key bundles: $e');
    }
    try {
      await _client.restoreCryptoState(
        StoredCryptoState(
          signedPolicy: policy,
          policyUnreadable: unreadable,
          bundles: bundles,
        ),
      );
    } catch (e) {
      debugPrint('CryptoStateStore: failed to hand over the crypto state: $e');
    }
  }

  /// Writes the policy and tells the client whether it is stored. It is not
  /// written over anything else than what the client knew: a request of an
  /// earlier network worker may have been written in between.
  Future<void> storePolicy(PolicyStoreRequest request) async {
    var stored = false;
    try {
      stored = await _db.transaction(() async {
        final current = await _storedPolicy();
        if (listEquals(current, request.signedPolicy)) return true;
        if (!listEquals(current, request.replaces)) return false;
        await _db
            .into(_db.storedPolicies)
            .insertOnConflictUpdate(
              StoredPoliciesCompanion.insert(
                id: const Value(0),
                signedPolicy: request.signedPolicy,
              ),
            );
        return true;
      });
    } catch (e) {
      debugPrint('CryptoStateStore: failed to store the policy: $e');
    }
    if (!stored) await _reportStored(request);
    _client.confirmPolicyPersisted(request.signedPolicy, stored: stored);
  }

  /// After a refused or failed write: tells the client what is stored, if that
  /// is not what it believes.
  Future<void> _reportStored(PolicyStoreRequest request) async {
    try {
      final current = await _storedPolicy();
      if (current != null && !listEquals(current, request.replaces)) {
        _client.confirmPolicyPersisted(current, stored: true);
      }
    } catch (e) {
      debugPrint('CryptoStateStore: failed to read the stored policy: $e');
    }
  }

  Future<void> storeBundles(BundleCacheUpdate update) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return _db.transaction(() async {
      for (final fingerprint in update.removed) {
        await (_db.delete(
          _db.keyBundles,
        )..where((row) => row.fingerprint.equals(fingerprint))).go();
      }
      for (final bundle in update.upserts) {
        await _db
            .into(_db.keyBundles)
            .insertOnConflictUpdate(
              KeyBundlesCompanion.insert(
                fingerprint: bundle.fingerprint,
                seq: bundle.seq,
                bundleHash: bundle.bundleHash,
                keepUntil: bundle.keepUntil,
                signedBundle: Value(bundle.signedBundle),
                updatedAt: now,
              ),
            );
      }
    });
  }

  Future<Uint8List?> _storedPolicy() async =>
      (await _db.select(_db.storedPolicies).getSingleOrNull())?.signedPolicy;

  /// Least recently changed first. Rows of no use are deleted.
  Future<List<StoredBundle>> _bundles() async {
    final rows =
        await (_db.select(_db.keyBundles)..orderBy([
              (row) => OrderingTerm.asc(row.updatedAt),
              (row) => OrderingTerm.asc(row.rowId),
            ]))
            .get();
    final bundles = <StoredBundle>[];
    for (final row in rows) {
      final bundle = StoredBundle(
        fingerprint: row.fingerprint,
        seq: row.seq,
        bundleHash: row.bundleHash,
        keepUntil: row.keepUntil,
        signedBundle: row.signedBundle,
      );
      if (bundle.hasUsableLengths) {
        bundles.add(bundle);
      } else {
        await (_db.delete(
          _db.keyBundles,
        )..where((r) => r.fingerprint.equals(row.fingerprint))).go();
      }
    }
    return bundles;
  }
}
