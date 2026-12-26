import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

/// The database side of the client's crypto state (protocol 24): reads it for
/// the start and writes what the client asks for. Nothing here judges a policy
/// or a bundle; the network isolate does.
class CryptoStateStore {
  static const firstRetry = Duration(seconds: 5);
  static const maxRetry = Duration(minutes: 5);
  static const _maxBundleTimeout = Duration(minutes: 1);

  final RedPandaClient _client;
  final AppDatabase _db;

  /// How long [restore] waits for a read.
  final Duration _readTimeout;

  /// The bundles can be large: each attempt that fails to read them waits
  /// longer for the next.
  late Duration _bundleTimeout = _readTimeout;
  final Timer Function(Duration, void Function()) _createTimer;

  Timer? _retry;
  Duration _retryDelay = firstRetry;
  bool _disposed = false;

  CryptoStateStore(
    this._client,
    this._db, {
    this._readTimeout = const Duration(seconds: 5),
    this._createTimer = Timer.new,
  });

  /// Hands the stored state to the client. Never throws; does nothing, and
  /// reads nothing, without [RedPandaClient.keepsCryptoState].
  ///
  /// What cannot be read in time is handed over as unreadable or left out, so
  /// that the start does not depend on the database. It is then read again,
  /// after longer and longer waits, and handed over once more.
  Future<void> restore() async {
    if (!_client.keepsCryptoState || _disposed) return;
    // One after the other, as both use one connection. The policy last, so
    // that a write during a long read of the bundles is not missed.
    final bundles = await _read('key bundles', _bundles, _bundleTimeout);
    if (bundles == null) {
      final longer = _bundleTimeout * 2;
      _bundleTimeout = longer < _maxBundleTimeout ? longer : _maxBundleTimeout;
    }
    final policy = await _read('stored policy', _storedPolicy, _readTimeout);
    if (_disposed) return;
    try {
      await _client.restoreCryptoState(
        StoredCryptoState(
          signedPolicy: policy?.value,
          policyUnreadable: policy == null,
          bundles: bundles?.value ?? const [],
        ),
      );
    } catch (e) {
      debugPrint('CryptoStateStore: failed to hand over the crypto state: $e');
    }
    if (_disposed || (policy != null && bundles != null)) return;
    _retry = _createTimer(_retryDelay, () => unawaited(restore()));
    final doubled = _retryDelay * 2;
    _retryDelay = doubled < maxRetry ? doubled : maxRetry;
  }

  /// Ends the retries of [restore].
  void dispose() {
    _disposed = true;
    _retry?.cancel();
  }

  /// Null if [read] fails or takes too long.
  Future<({T value})?> _read<T>(
    String what,
    Future<T> Function() read,
    Duration timeout,
  ) async {
    try {
      return (value: await read().timeout(timeout));
    } catch (e) {
      debugPrint('CryptoStateStore: failed to read the $what: $e');
      return null;
    }
  }

  /// Writes the policy and tells the client whether it is stored. It is not
  /// written over anything else than what the client knew: a request of an
  /// earlier network worker may have been written in between. Where nothing is
  /// stored, writing loses nothing.
  Future<void> storePolicy(PolicyStoreRequest request) async {
    var stored = false;
    try {
      stored = await _db.transaction(() async {
        final current = await _storedPolicy();
        if (listEquals(current, request.signedPolicy)) return true;
        if (current != null && !listEquals(current, request.replaces)) {
          return false;
        }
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

  /// Changes whose write failed wait for the next one, as the client reports
  /// each only once; null deletes. Keyed by fingerprint.
  final Map<String, ({Uint8List fingerprint, StoredBundle? bundle})>
  _unwritten = {};

  /// Calls must not overlap.
  Future<void> storeBundles(BundleCacheUpdate update) async {
    void queue(Uint8List fingerprint, StoredBundle? bundle) {
      final key = base64.encode(fingerprint);
      _unwritten.remove(key);
      _unwritten[key] = (fingerprint: fingerprint, bundle: bundle);
    }

    for (final fingerprint in update.removed) {
      queue(fingerprint, null);
    }
    for (final bundle in update.upserts) {
      queue(bundle.fingerprint, bundle);
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    await _db.transaction(() async {
      for (final (:fingerprint, :bundle) in _unwritten.values) {
        if (bundle == null) {
          // The client says which identity, not which seq. It drops what has
          // expired or no longer fits its bounds, judged by what it knows: a
          // row it could not read may be newer.
          await (_db.delete(
            _db.keyBundles,
          )..where((row) => row.fingerprint.equals(fingerprint))).go();
        } else {
          await _upsert(bundle, now);
        }
      }
    });
    _unwritten.clear();
  }

  /// Never lowers the stored seq of an identity that is still kept: the client
  /// may not know the row, if it could not be read.
  Future<void> _upsert(StoredBundle bundle, int now) => _db
      .into(_db.keyBundles)
      .insert(
        KeyBundlesCompanion.insert(
          fingerprint: bundle.fingerprint,
          seq: bundle.seq,
          bundleHash: bundle.bundleHash,
          keepUntil: bundle.keepUntil,
          signedBundle: Value(bundle.signedBundle),
          updatedAt: now,
        ),
        onConflict: DoUpdate.withExcluded(
          (old, excluded) => KeyBundlesCompanion.custom(
            seq: excluded.seq,
            bundleHash: excluded.bundleHash,
            keepUntil: FunctionCallExpression<int>('max', [
              old.keepUntil,
              excluded.keepUntil,
            ]),
            signedBundle: excluded.signedBundle,
            updatedAt: excluded.updatedAt,
          ),
          where: (old, excluded) =>
              excluded.seq.isBiggerOrEqual(old.seq) |
              old.keepUntil.isSmallerOrEqualValue(now ~/ 1000),
        ),
      );

  Future<Uint8List?> _storedPolicy() async =>
      (await _db.select(_db.storedPolicies).getSingleOrNull())?.signedPolicy;

  /// Least recently changed first. Rows of no use are left out and deleted.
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
        try {
          await (_db.delete(
            _db.keyBundles,
          )..where((r) => r.fingerprint.equals(row.fingerprint))).go();
        } catch (e) {
          debugPrint('CryptoStateStore: failed to delete a key bundle: $e');
        }
      }
    }
    return bundles;
  }
}
