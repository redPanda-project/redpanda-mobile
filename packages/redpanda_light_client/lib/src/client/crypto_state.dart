import 'dart:async';
import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/identity/bundle_verifier.dart';
import 'package:redpanda_light_client/src/crypto/identity/fingerprint.dart';
import 'package:redpanda_light_client/src/crypto/policy/policy.dart';
import 'package:redpanda_light_client/src/crypto/suite/suite.dart';
import 'package:redpanda_light_client/src/domain/crypto_state_update.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';
import 'package:redpanda_light_client/src/logging/logger.dart';

/// The policy store of a client whose database belongs to somebody else: a
/// save is a [PolicyStoreRequest] that the app confirms, and what counts as
/// stored is what the app handed over or confirmed.
final class AppPolicyStore implements PolicyStore {
  final void Function(StateUpdate) _emit;
  final Duration timeout;

  Uint8List? _stored;
  bool _readable = false;
  ({Uint8List bytes, Completer<bool> answer})? _waiting;

  AppPolicyStore(this._emit, {required this.timeout});

  /// What the app read from its database.
  void restore(Uint8List? signedPolicy, {required bool unreadable}) {
    if (unreadable) return;
    _stored = signedPolicy;
    _readable = true;
  }

  /// The app's answer to a [PolicyStoreRequest] for [signedPolicy], possibly
  /// one of an earlier holder of the database. True if what is stored changed
  /// without a [save] waiting for it.
  bool confirm(Uint8List signedPolicy, {required bool stored}) {
    final waiting = _waiting;
    // only the same bytes answer a save
    final answers = waiting != null && sameBytes(waiting.bytes, signedPolicy);
    if (stored) {
      _stored = signedPolicy;
      _readable = true;
    }
    if (!answers) return stored;
    _waiting = null;
    waiting.answer.complete(stored);
    return false;
  }

  @override
  Future<Uint8List?> load() async {
    if (!_readable) throw PolicyStoreException('the app could not read it');
    return _stored;
  }

  @override
  Future<void> save(Uint8List signedPolicy) async {
    final answer = Completer<bool>();
    _waiting = (bytes: signedPolicy, answer: answer);
    _emit(PolicyStoreRequest(signedPolicy: signedPolicy, replaces: _stored));
    final stored = await answer.future.timeout(timeout, onTimeout: () => false);
    _waiting = null;
    if (!stored) throw PolicyStoreException('not confirmed by the app');
  }

  /// Fails a waiting save.
  void close() {
    _waiting?.answer.complete(false);
    _waiting = null;
  }
}

/// The signed crypto policy and the identity bundles of a protocol-24 client.
///
/// Nothing is in effect before [restore]: a policy judged without knowing what
/// is stored could be written over a newer one.
final class ClientCryptoState {
  final SuiteRegistry _registry;
  final TrustedRoot _root;
  final void Function(StateUpdate) _emit;
  final int Function() _unixSeconds;
  final AppPolicyStore _store;

  final Completer<void> _ready = Completer();
  bool _restoring = false;
  PolicyService? _service;
  BundleVerifier? _bundles;
  StreamSubscription<AppliedPolicy>? _changes;

  // what has been logged already
  StoredPolicy? _reportedStored;
  int _reportedProof = 0;
  int _reportedSuspicion = 0;
  bool _reportedStoreFailure = false;

  ClientCryptoState(
    this._registry,
    this._root,
    this._emit, {
    required this._unixSeconds,
    Duration persistTimeout = const Duration(seconds: 10),
  }) : _store = AppPolicyStore(_emit, timeout: persistTimeout) {
    // the failure is logged where it happens
    _ready.future.ignore();
  }

  /// Completes once the policy in effect is known.
  Future<void> get ready => _ready.future;

  PolicyService? get policy => _service;

  BundleVerifier? get bundles => _bundles;

  /// The app's stored content. The first call puts a policy into effect; a
  /// later one adds what could be read since: the stored policy, and bundles
  /// next to those already known.
  Future<void> restore(StoredCryptoState state) async {
    _store.restore(state.signedPolicy, unreadable: state.policyUnreadable);
    if (_restoring) {
      await ready;
      _bundles!.restore(_entries(state.bundles));
      await _storeChanged();
      return;
    }
    _restoring = true;
    try {
      final service = await PolicyService.create(_registry, _root, _store);
      _changes = service.changes.listen(_applied);
      _bundles = BundleVerifier(
        registry: _registry,
        unixSeconds: _unixSeconds,
        acceptsSigSet: (ids) => service.current.acceptsSigSet(ids),
        onChanged: _bundlesChanged,
      )..restore(_entries(state.bundles));
      _service = service;
      final origin = service.storedPolicy == StoredPolicy.inUse
          ? 'the stored policy'
          : 'the baseline of the root';
      RpLog.info(
        'crypto policy epoch ${service.current.epoch} in effect, from $origin',
      );
      _report(service);
      _publish(service.current);
      // a confirmation may have arrived while the service was created
      await _storeChanged();
      _ready.complete();
    } catch (e, stack) {
      RpLog.info('crypto policy cannot be set up: $e');
      _ready.completeError(e, stack);
    }
  }

  static List<BundleCacheEntry> _entries(List<StoredBundle> bundles) => [
    for (final bundle in bundles)
      BundleCacheEntry(
        fingerprint: bundle.fingerprint,
        seq: bundle.seq,
        bundleHash: bundle.bundleHash,
        keepUntil: bundle.keepUntil,
        signedBundle: bundle.signedBundle,
      ),
  ];

  /// See [AppPolicyStore.confirm].
  Future<void> confirmPersisted(
    Uint8List signedPolicy, {
    required bool stored,
  }) async {
    if (_store.confirm(signedPolicy, stored: stored)) await _storeChanged();
  }

  /// See [PolicyService.accept]. Before [restore] has finished, the answer is
  /// [PolicyDecision.notStored]: bytes from the network are not queued, and
  /// their sender can offer them again.
  Future<PolicyResult> accept(List<int> signedPolicy) async {
    final service = _service;
    if (service == null) {
      return const PolicyResult(PolicyDecision.notStored, 0);
    }
    final result = await service.accept(signedPolicy);
    _report(service);
    if (result.decision == PolicyDecision.notStored && !_reportedStoreFailure) {
      _reportedStoreFailure = true;
      RpLog.info('crypto policy not stored; no newer policy is applied');
    }
    return result;
  }

  void close() {
    _changes?.cancel();
    _store.close();
  }

  Future<void> _storeChanged() async {
    final service = _service;
    if (service == null) return;
    await service.storeChanged();
    _report(service);
  }

  void _applied(AppliedPolicy current) {
    _reportedStoreFailure = false;
    RpLog.info('crypto policy epoch ${current.epoch} applied');
    _publish(current);
  }

  void _publish(AppliedPolicy current) {
    final unusable = current.unusableLayers;
    if (unusable.isNotEmpty) {
      RpLog.info(
        'FATAL: the crypto policy leaves no usable '
        '${unusable.map((layer) => layer.name).join(', ')} suite, '
        'update required',
      );
    }
    _emit(
      CryptoPolicyStatus(
        epoch: current.epoch,
        updateRequired: unusable.isNotEmpty,
      ),
    );
  }

  /// Says once what keeps the stored policy from being used, and once per
  /// epoch that two policies of it exist.
  void _report(PolicyService service) {
    final stored = service.storedPolicy;
    if (stored != _reportedStored) {
      _reportedStored = stored;
      final reason = service.storedRejection?.name;
      final line = switch (stored) {
        StoredPolicy.rejected =>
          'the stored crypto policy is not acceptable ($reason); '
              'it is ignored and kept',
        StoredPolicy.unsupported =>
          'the stored crypto policy is not supported by this build '
              '($reason); it is kept, and only a newer epoch replaces it',
        StoredPolicy.unreadable => 'the stored crypto policy cannot be read',
        StoredPolicy.outdated =>
          'the stored crypto policy is older and not used',
        StoredPolicy.none || StoredPolicy.inUse => null,
      };
      if (line != null) RpLog.info(line);
    }
    final proof = service.provenEquivocation;
    if (proof != null && proof.epoch != _reportedProof) {
      _reportedProof = proof.epoch;
      RpLog.info(
        'two validly signed crypto policies of epoch ${proof.epoch} exist; '
        'keeping the one in effect',
      );
    }
    final seen = service.equivocation;
    if (seen != null && !seen.proven && seen.epoch != _reportedSuspicion) {
      _reportedSuspicion = seen.epoch;
      RpLog.info(
        'another crypto policy of epoch ${seen.epoch} has been seen, '
        'not fully verified',
      );
    }
  }

  /// Must not throw: the verifier would report the same identities again with
  /// every call.
  void _bundlesChanged(Map<Fingerprint, BundleCacheEntry?> changes) {
    try {
      _emit(
        BundleCacheUpdate(
          upserts: [
            for (final entry in changes.values)
              if (entry != null)
                StoredBundle(
                  fingerprint: entry.fingerprint,
                  seq: entry.seq,
                  bundleHash: entry.bundleHash,
                  keepUntil: entry.keepUntil,
                  signedBundle: entry.signedBundle,
                ),
          ],
          removed: [
            for (final MapEntry(:key, :value) in changes.entries)
              if (value == null) key.bytes,
          ],
        ),
      );
    } catch (e) {
      RpLog.info('changed key bundles cannot be handed to the app: $e');
    }
  }
}
