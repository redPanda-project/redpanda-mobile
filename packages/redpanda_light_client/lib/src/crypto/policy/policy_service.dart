import 'dart:async';
import 'dart:typed_data';

import '../suite/suite.dart';
import 'equivocation.dart';
import 'policy_decision.dart';
import 'policy_store.dart';
import 'policy_verifier.dart';
import 'policy_view.dart';
import 'root.dart';

/// What became of the stored policy when it was last read, for a log line.
enum StoredPolicy {
  /// Nothing is stored.
  none,

  /// The stored policy is in effect.
  inUse,

  /// Older than the policy in effect, or another one of its epoch. The one in
  /// effect stays.
  outdated,

  /// Not acceptable to this build; ignored and left where it is.
  rejected,

  /// Signed by the root, but beyond the limits or the form this build knows.
  /// It is not in effect and only a policy of a higher epoch replaces it.
  unsupported,

  /// It could not be read.
  unreadable,
}

/// Holds the policy in effect: the newer of the embedded baseline and the
/// stored one, then whatever newer policy [accept] is given (MS-CA spec §6.2).
///
/// **State.**
///
///  * The *effective* policy: the baseline or one that is stored.
///  * A *pending* one: verified, but not known to be stored. A newer one takes
///    effect once it has been written, which every [accept] tries first. It is
///    the effective one if the store turns out to have lost that.
///  * Whether it is *unknown what is stored*, because reading or writing
///    failed. Then the store is read before anything is verified or written.
///  * The epoch of an *unsupported* stored policy, which only a higher one
///    replaces.
///
/// A policy is stored before it takes effect and this service never stores a
/// lower epoch than before. Within one run the effective epoch never decreases,
/// and once a stored policy is in effect only a new epoch replaces it; if the
/// store is found without it, it is written again. A restart starts from what
/// the store then holds. A baseline is not stored.
///
/// Calls that touch this state run one after the other, in the order they were
/// made. The caller bounds their rate and how many run at once: each waits its
/// turn holding its bytes, and while the store fails each may cost an attempt
/// at it, as long as the adapter lets one take.
final class PolicyService {
  final SuiteRegistry _registry;
  final PolicyStore _store;
  final PolicyVerifier _verifier;
  final bool _testnetRoot;
  final EquivocationWatch _watch = EquivocationWatch();
  final StreamController<AppliedPolicy> _changes = StreamController.broadcast();

  late final VerifiedPolicy _baseline;
  late VerifiedPolicy _effective;
  late AppliedPolicy _current; // the view of _effective
  Future<void> _queue = Future.value();

  VerifiedPolicy? _pending;
  bool _storeUnknown = true;
  bool _unreadable = false; // the last read failed
  Uint8List? _judged; // the stored bytes the three fields below are about
  StoredPolicy _stored = StoredPolicy.none;
  PolicyDecision? _storedRejection;
  int _unsupportedEpoch = 0;

  PolicyService._(this._registry, TrustedRoot root, this._store)
    : _verifier = PolicyVerifier(_registry, root),
      _testnetRoot = root.profile.testnet;

  /// Throws [StateError] if the embedded baseline is not acceptable under its
  /// own root, which is an error of the build.
  static Future<PolicyService> create(
    SuiteRegistry registry,
    TrustedRoot root,
    PolicyStore store,
  ) async {
    final service = PolicyService._(registry, root, store);
    final baseline = await service._verifier.verifyAlone(
      root.signedBaseline,
      service._watch,
    );
    final verified =
        baseline.verified ??
        (throw StateError(
          'embedded baseline policy rejected: ${baseline.decision.name}',
        ));
    service._baseline = service._effective = verified;
    service._current = service._view(verified);
    await service._readStore();
    return service;
  }

  /// The policy in effect now; it does not change.
  AppliedPolicy get current => _current;

  /// Every policy that takes effect after [create].
  Stream<AppliedPolicy> get changes => _changes.stream;

  /// The other policy of the highest epoch one was seen of, proven or only
  /// suspected.
  Equivocation? get equivocation => _watch.latest;

  /// The proof of the highest epoch; it stays when a later epoch is only
  /// suspected.
  Equivocation? get provenEquivocation => _watch.lastProof;

  StoredPolicy get storedPolicy =>
      _unreadable ? StoredPolicy.unreadable : _stored;

  /// Why the stored policy is [StoredPolicy.rejected] or
  /// [StoredPolicy.unsupported].
  PolicyDecision? get storedRejection => _unreadable ? null : _storedRejection;

  /// Verifies a `SignedPolicy` from anybody and, if it is newer than the
  /// effective one, stores it and puts it into effect. May also put a policy
  /// into effect that was not handed in, a pending or a stored one, whatever
  /// the answer: compare [current].
  ///
  /// What size, envelope, epoch range, epoch floor or root profile rule out is
  /// refused without touching the store. Otherwise costs at most one
  /// verification per signature of the root, plus the cheap one again for a
  /// policy of the effective epoch, and after a failure of the store those of
  /// a stored policy not seen before. A policy that failed is not remembered,
  /// and while nothing can be stored, a policy that passes the checks of its
  /// header, signed or not, is enough for another attempt.
  Future<PolicyResult> accept(List<int> signedPolicy) async {
    final PolicyCandidate candidate;
    try {
      candidate = _verifier.screen(signedPolicy);
    } on PolicyException catch (e) {
      return PolicyResult(e.decision, 0);
    }
    final decision =
        _verifier.refusedByHeader(candidate) ??
        await _serialized<PolicyDecision>(() => _judge(candidate));
    return PolicyResult(decision, candidate.epoch);
  }

  /// Reads the store again: it changed outside a [PolicyStore.save] that was
  /// waited for, by a late write of this or an earlier holder of the store. A
  /// newer policy found there takes effect. Then writes, once, what is pending:
  /// a newer policy, or the effective one if the store has lost it.
  Future<void> storeChanged() => _serialized(() async {
    if (await _readStore() && _pending != null) await _commit();
  });

  /// Whether what was read last has less than the effective policy, which was
  /// stored before. A stored one of a higher epoch that this build cannot use
  /// is more, not less.
  bool get _storeLacksEffective =>
      !identical(_effective, _baseline) &&
      _stored != StoredPolicy.inUse &&
      _unsupportedEpoch <= _current.epoch;

  Future<T> _serialized<T>(Future<T> Function() task) {
    final result = _queue.then((_) => task());
    // a task that failed must not stop the ones after it
    _queue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<PolicyDecision> _judge(PolicyCandidate candidate) async {
    if (_storeUnknown && !await _readStore()) return PolicyDecision.notStored;
    if (_pending != null && !await _commit()) return PolicyDecision.notStored;
    final result = await _verifier.verify(
      candidate,
      _current.content,
      _unsupportedEpoch,
      _watch,
    );
    final verified = result.verified;
    if (verified == null) return result.decision;
    _pending = verified;
    return await _commit() ? PolicyDecision.applied : PolicyDecision.notStored;
  }

  /// Writes the pending policy and puts it into effect.
  Future<bool> _commit() async {
    final pending = _pending!;
    // stays set if save throws, which may leave either policy behind
    _storeUnknown = true;
    try {
      await _store.save(Uint8List.fromList(pending.signedPolicy));
    } on Exception {
      return false;
    }
    _storeUnknown = false;
    _unreadable = false;
    _judged = pending.signedPolicy;
    _stored = StoredPolicy.inUse;
    _storedRejection = null;
    _unsupportedEpoch = 0;
    _pending = null;
    _apply(pending);
    return true;
  }

  /// Reads the store. A newer policy there takes effect, and so does another
  /// one of the baseline's epoch while the baseline is in effect. Writes
  /// nothing, but makes the effective policy pending if the store lacks it;
  /// bytes judged before are not verified again. False if the store could not
  /// be read.
  Future<bool> _readStore() async {
    // until the bytes are judged, it stays unknown what is stored
    _storeUnknown = true;
    final Uint8List? loaded;
    try {
      loaded = await _store.load();
    } on Exception {
      _unreadable = true;
      return false;
    }
    _unreadable = false;
    final bytes = loaded == null ? null : Uint8List.fromList(loaded);
    if (bytes != null && sameBytes(bytes, _judged)) {
      _storeUnknown = false;
      return true;
    }
    _judged = null;
    _storedRejection = null;
    _unsupportedEpoch = 0;
    final pending = _pending;
    if (bytes == null) {
      _stored = StoredPolicy.none;
    } else if (pending != null && sameBytes(bytes, pending.signedPolicy)) {
      _stored = StoredPolicy.inUse;
      _apply(pending);
    } else {
      await _judgeStored(bytes);
    }
    // overtaken by what is stored
    final waiting = _pending;
    if (waiting != null &&
        (waiting.content.epoch <= _current.epoch ||
            waiting.content.epoch <= _unsupportedEpoch)) {
      // both verified in full
      if (waiting.content.epoch == _current.epoch &&
          !sameBytes(waiting.content.bytes, _current.content.bytes)) {
        _watch.proven(_current.epoch);
      }
      _pending = null;
    }
    if (_storeLacksEffective) _pending ??= _effective;
    _judged = bytes;
    _storeUnknown = false;
    return true;
  }

  Future<void> _judgeStored(Uint8List bytes) async {
    final result = await _verifier.verifyAlone(bytes, _watch);
    final verified = result.verified;
    if (verified == null) {
      _stored = StoredPolicy.rejected;
      _storedRejection = result.decision;
      if (result.decision == PolicyDecision.tooLarge ||
          result.decision == PolicyDecision.malformed) {
        final signed = await _verifier.signed(bytes);
        if (signed != null) _keepUnsupported(signed);
      }
      return;
    }
    final epoch = verified.content.epoch;
    if (epoch < _current.epoch) {
      _stored = StoredPolicy.outdated;
      return;
    }
    _stored = StoredPolicy.inUse;
    if (epoch == _current.epoch &&
        !sameBytes(verified.content.bytes, _current.content.bytes)) {
      _watch.proven(epoch);
      // only a new epoch replaces a stored policy
      if (!identical(_effective, _baseline)) {
        _stored = StoredPolicy.outdated;
        return;
      }
    }
    _apply(verified);
  }

  /// Takes note of a stored policy this build cannot use. Unless the effective
  /// one is newer anyway, only a higher epoch may replace it. Another policy of
  /// the effective or the pending epoch is a proof.
  void _keepUnsupported(RootSignedPolicy signed) {
    if (signed.epoch < _current.epoch) {
      _stored = StoredPolicy.outdated;
      _storedRejection = null;
      return;
    }
    for (final content in [_current.content, ?_pending?.content]) {
      if (signed.epoch == content.epoch &&
          !sameBytes(signed.policy, content.bytes)) {
        _watch.proven(signed.epoch);
      }
    }
    _stored = StoredPolicy.unsupported;
    _unsupportedEpoch = signed.epoch;
  }

  AppliedPolicy _view(VerifiedPolicy verified) =>
      AppliedPolicy(_registry, verified, testnetRoot: _testnetRoot);

  /// Nothing changes, and nobody is told, for the policy already in effect.
  void _apply(VerifiedPolicy verified) {
    if (sameBytes(verified.content.bytes, _current.content.bytes)) return;
    _effective = verified;
    _current = _view(verified);
    _changes.add(_current);
  }
}
