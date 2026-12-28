import 'dart:collection';
import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../api/api.dart';
import '../suite/suite.dart';
import 'bundle_content.dart';
import 'bundle_exception.dart';
import 'fingerprint.dart';
import 'proof_of_work.dart';

/// A key bundle whose anchor signatures and proof of work were verified; only
/// [BundleVerifier] creates one. It may have expired since:
/// [BundleVerifier.find] hands out current ones only.
final class VerifiedBundle {
  final BundleContent content;

  /// The verified `SignedKeyBundle` bytes, encoded anew; unmodifiable.
  final Uint8List signedBundle;

  VerifiedBundle._(this.content, this.signedBundle);

  Fingerprint get fingerprint => content.anchor.fingerprint;
}

/// What is known about one identity, as data to store: a cached bundle or,
/// without its bytes, a tombstone.
final class BundleCacheEntry {
  final Uint8List fingerprint;

  /// The highest `seq` accepted from this identity.
  final int seq;

  /// The hash of the signed `bundle` field with that [seq].
  final Uint8List bundleHash;

  /// Unix seconds up to which lower [seq] values are rejected.
  final int keepUntil;

  /// The cached `SignedKeyBundle`, or null for a tombstone. **Data to store,
  /// not proof of a verification:** after [BundleVerifier.restore] it may not
  /// have been verified yet.
  final Uint8List? signedBundle;

  BundleCacheEntry({
    required List<int> fingerprint,
    required this.seq,
    required List<int> bundleHash,
    required this.keepUntil,
    List<int>? signedBundle,
  }) : fingerprint = Uint8List.fromList(fingerprint).asUnmodifiableView(),
       bundleHash = Uint8List.fromList(bundleHash).asUnmodifiableView(),
       signedBundle = signedBundle == null
           ? null
           : Uint8List.fromList(signedBundle).asUnmodifiableView();
}

/// What a ref resolves to.
enum RefState {
  /// The cached bundle of exactly this `seq`, acceptable now.
  found,

  /// Unknown fingerprint, a higher `seq`, or the bytes are not cached.
  needsBundle,

  /// A lower `seq` than the highest one known.
  outdated,

  /// The bundle of the ref is stored and not acceptable now.
  refused,
}

/// The state of a ref and, only if it is [RefState.found], its bundle.
typedef Resolution = ({RefState state, VerifiedBundle? bundle});

final class _Known {
  final Fingerprint fingerprint;
  int seq = 0;
  String bundleHash = '';
  int keepUntil = 0;

  /// Its key in the tombstones while its bytes are not cached, else null.
  (int, int)? tombstone;

  _Known(this.fingerprint);
}

/// A bundle whose bytes are held; [verified] is null until its anchor
/// signatures were verified in this run.
final class _Cached {
  final BundleContent content;

  /// Not the [SignedBundle]: its `bundle` is a view into a second copy of the
  /// whole input, and `content.bytes` holds the same.
  /// Dropped once verified.
  SignatureBlock? anchorSigs;
  final Uint8List signedBundle;
  VerifiedBundle? verified;

  _Cached.restored(this.content, this.anchorSigs, this.signedBundle);

  _Cached.of(VerifiedBundle this.verified)
    : content = verified.content,
      signedBundle = verified.signedBundle;
}

/// Verifies the key bundles of other identities and keeps the verified ones in
/// memory (MS-CA spec §3.2), cheapest check first (rule (d)). Three bounded
/// stores, sized by the registry's [BundleLimits]:
///
/// - the cache of verified bundles, least recently used first out;
/// - per fingerprint the highest `seq` and the hash of its signed `bundle`
///   field, kept until the latest `not_after` accepted from it, also after the
///   bytes were evicted (a tombstone);
/// - the negative cache: hashes of `SignedKeyBundle` bytes with a bad anchor
///   signature.
///
/// No IO: [onChanged] reports what a store has to write. Signatures are
/// expensive on a phone, so this belongs in the worker isolate. The work is not
/// limited here: every bundle with a new identity and proof of work is verified
/// in full, so the caller bounds the rate per peer.
final class BundleVerifier {
  final SuiteRegistry _registry;
  final int Function() _unixSeconds;
  final bool Function(List<AlgId>) _acceptsSigSet;
  final void Function(Map<Fingerprint, BundleCacheEntry?>)? _onChanged;
  final BundleLimits _limits;
  final Digest _digest;

  final Map<Fingerprint, _Known> _known = {};

  /// Least recently used first.
  final Map<Fingerprint, _Cached> _cache = {};

  /// By `keepUntil`, then by a serial number that makes the key unique.
  final SplayTreeMap<(int, int), _Known> _tombstones = SplayTreeMap(
    (a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2),
  );

  /// Wire hash to expiry, oldest first.
  final Map<String, int> _failed = {};

  /// Running anchor signature verifications by wire hash.
  final Map<String, Future<bool>> _running = {};

  final Set<Fingerprint> _changed = {};
  bool _reported = false;
  int _serials = 0;

  /// [unixSeconds] is the clock bundles are judged by. [acceptsSigSet] is rule
  /// (c): whether the policy accepts `sig_keys` of these algorithms,
  /// ascending; the answer may change over time. [onChanged] gets every
  /// identity whose stored state changed, with null for one to delete. The
  /// order of use of the cache is not reported. If it throws, the exception is
  /// swallowed, so that it does not replace the result of the call, and the
  /// identities are reported again with the next call.
  BundleVerifier({
    required SuiteRegistry registry,
    required this._unixSeconds,
    required this._acceptsSigSet,
    this._onChanged,
  }) : _registry = registry,
       _limits = registry.bundleLimits,
       _digest = registry.fixedPurposeDigest(FixedPurpose.negativeCache);

  /// Verifies `SignedKeyBundle` bytes from the other side and caches the
  /// result. The cached bytes are encoded anew from the signed field and the
  /// verified signatures, so that nothing unsigned is kept or passed on. For a
  /// bundle that is already cached the cached one is returned.
  ///
  /// Fails with a [BundleException] that names the reason.
  Future<VerifiedBundle> verify(List<int> signedBundle) =>
      _verify(signedBundle, null);

  /// [verify] for a bundle asked for by its fingerprint: another one is
  /// rejected right after decoding.
  Future<VerifiedBundle> verifyRequested(
    List<int> signedBundle,
    Fingerprint fingerprint,
  ) => _verify(signedBundle, null, expected: fingerprint);

  /// [verify] for a bundle that a ref announced, together with the signature
  /// its sender has to prove itself with. Another fingerprint or `seq`, or
  /// `sig_keys` of other algorithms than the entries of [signature], are
  /// rejected right after decoding, before any signature is verified and
  /// before anything is cached. The signature itself is for
  /// [verifySignature].
  Future<VerifiedBundle> verifyAnnounced(
    List<int> signedBundle, {
    required Fingerprint fingerprint,
    required int seq,
    required SignatureBlock signature,
  }) => _verify(signedBundle, (
    fingerprint: fingerprint,
    seq: seq,
    algIds: signature.algIds,
  ));

  Future<VerifiedBundle> _verify(
    List<int> signedBundle,
    ({Fingerprint fingerprint, int seq, List<AlgId> algIds})? ref, {
    Fingerprint? expected,
  }) async {
    if (signedBundle.length > _limits.maxSignedBundleBytes) {
      throw BundleException(BundleReason.tooLarge);
    }
    // everything up to the first await is synchronous: no copy of the input
    final wireHash = _hash(signedBundle);
    _rejectKnownBad(wireHash);
    final signed = SignedBundle.decode(_registry, signedBundle);
    final content = BundleContent.decode(_registry, signed.bundle);
    final fingerprint = content.anchor.fingerprint;
    if (expected != null && expected != fingerprint) {
      throw BundleException(BundleReason.unexpectedRef);
    }
    if (ref != null) {
      if (ref.fingerprint != fingerprint || ref.seq != content.seq) {
        throw BundleException(BundleReason.unexpectedRef);
      }
      if (!_sameIds(ref.algIds, [for (final k in content.sigKeys) k.alg])) {
        throw BundleException(BundleReason.signatureAlgorithms);
      }
    }
    final bundleHash = _hash(signed.bundle);

    try {
      // Again from the top after every await: the state may have changed.
      while (true) {
        final known = _current(fingerprint);
        var same = false;
        if (known != null) {
          same = known.bundleHash == bundleHash && known.seq == content.seq;
          if (!same && content.seq <= known.seq) {
            throw BundleException(BundleReason.seqNotHigher);
          }
        }
        _checkValidNow(content);
        final cached = same ? _use(fingerprint) : null;
        if (cached == null) break;
        final verified = cached.verified;
        if (verified != null) return verified;
        await _checkRestored(cached);
        // the same bytes as the stored ones: this call does not verify them
        // a second time
        if (cached.verified == null && _hash(cached.signedBundle) == wireHash) {
          throw BundleException(BundleReason.anchorSignature);
        }
      }
      // also for a known hash: a restored tombstone does not vouch for the work
      if (!ProofOfWork.satisfies(_registry, fingerprint, content.powNonce)) {
        throw BundleException(BundleReason.proofOfWork);
      }
      if (!_hasShape(content, signed.anchorSigs)) {
        throw BundleException(BundleReason.anchorSignatureShape);
      }
      if (!await _anchorSignaturesVerify(
        wireHash,
        content,
        signed.anchorSigs,
      )) {
        _rememberFailed(wireHash);
        throw BundleException(BundleReason.anchorSignature);
      }
      // the policy may have changed meanwhile
      _checkSigSet(content);
      return _accept(content, signed, bundleHash);
    } finally {
      _report();
    }
  }

  /// Resolves a ref against the highest `seq` known of its fingerprint.
  Future<Resolution> resolve(Fingerprint fingerprint, int seq) async {
    try {
      while (true) {
        final known = _current(fingerprint);
        if (known != null && seq < known.seq) {
          return (state: RefState.outdated, bundle: null);
        }
        final cached = known == null || seq > known.seq
            ? null
            : _use(fingerprint);
        if (cached == null) return (state: RefState.needsBundle, bundle: null);
        if (!_acceptable(cached.content)) {
          return (state: RefState.refused, bundle: null);
        }
        final verified = cached.verified;
        if (verified != null) return (state: RefState.found, bundle: verified);
        await _checkRestored(cached);
      }
    } finally {
      _report();
    }
  }

  /// The cached bundle of this identity, if it is acceptable now.
  Future<VerifiedBundle?> find(Fingerprint fingerprint) async {
    try {
      while (true) {
        final cached = _current(fingerprint) == null ? null : _use(fingerprint);
        if (cached == null || !_acceptable(cached.content)) return null;
        final verified = cached.verified;
        if (verified != null) return verified;
        await _checkRestored(cached);
      }
    } finally {
      _report();
    }
  }

  /// The identities whose bundle bytes are cached.
  List<Fingerprint> get cachedFingerprints => List.of(_cache.keys);

  /// [find] without verifying anything and without touching the order of use:
  /// null also for restored bytes that have not been used yet.
  VerifiedBundle? peek(Fingerprint fingerprint) {
    final verified = _cache[fingerprint]?.verified;
    return verified != null && _acceptable(verified.content) ? verified : null;
  }

  /// Whether `not_after` and the policy accept the bundle at this moment.
  bool isAcceptable(VerifiedBundle bundle) => _acceptable(bundle.content);

  /// Whether the block is the signature of this identity over the message: one
  /// entry for every algorithm of the bundle's `sig_keys` and no other, which
  /// is compared before anything is verified, and every entry verifies. The
  /// algorithms must form a signature set of the registry.
  Future<bool> verifySignature(
    VerifiedBundle bundle,
    List<int> context,
    List<int> message,
    SignatureBlock block,
  ) async {
    final keys = {for (final key in bundle.content.sigKeys) key.alg: key};
    final set = _registry.signatureSetOf(keys.keys.toList());
    return set != null && await set.verify(keys, context, message, block);
  }

  /// What is known about other identities now: tombstones first, then the
  /// cached bundles, least recently used first.
  List<BundleCacheEntry> snapshot() => [
    for (final known in _tombstones.values) _entry(known),
    for (final fingerprint in _cache.keys) _entry(_known[fingerprint]!),
  ];

  /// Takes over stored entries, within the limits of this build. An entry
  /// whose retention has passed or that is malformed is dropped. Bytes that do
  /// not match their entry, that have expired or whose proof of work or shape
  /// of signatures is wrong leave the tombstone, so that a good copy is
  /// accepted and cached again. Of an identity that is already known the higher
  /// `seq` and the longer retention are kept.
  ///
  /// The anchor signatures are not verified here but at the first use of each
  /// bundle, which leaves the tombstone if it fails.
  ///
  /// [entries] is what the store held when it was read. If something was
  /// reported before this call, the store may differ by now, so every
  /// identity of [entries] is reported again.
  void restore(List<BundleCacheEntry> entries) {
    final now = _unixSeconds();
    final usable = List<_Cached?>.filled(entries.length, null);
    var left = _limits.bundleCacheEntries;
    // from the end: the most recently used bundles are last
    for (var i = entries.length - 1; i >= 0 && left > 0; i--) {
      if (entries[i].signedBundle != null) {
        usable[i] = _restored(entries[i], now);
        left--;
      }
    }
    for (var i = 0; i < entries.length; i++) {
      _takeOver(entries[i], usable[i], now);
    }
    // only what differs from what was stored
    final overtaken = _reported;
    for (final stored in entries) {
      if (stored.fingerprint.length != Fingerprint.length) continue;
      final fingerprint = Fingerprint(stored.fingerprint);
      final known = _known[fingerprint];
      if (overtaken || known == null || !_sameEntry(_entry(known), stored)) {
        _changed.add(fingerprint);
      }
    }
    _report();
  }

  void _takeOver(BundleCacheEntry stored, _Cached? usable, int now) {
    if (stored.fingerprint.length != Fingerprint.length ||
        stored.bundleHash.length != _digest.length ||
        stored.seq <= 0 ||
        stored.keepUntil <= now) {
      return;
    }
    final fingerprint = Fingerprint(stored.fingerprint);
    final bundleHash = String.fromCharCodes(stored.bundleHash);
    var known = _current(fingerprint);
    final newer = known == null || stored.seq > known.seq;
    known ??= _known[fingerprint] = _Known(fingerprint);
    // its position depends on keepUntil, so it is taken out before that changes
    _unbury(known);
    if (stored.keepUntil > known.keepUntil) known.keepUntil = stored.keepUntil;
    if (newer) {
      known.seq = stored.seq;
      known.bundleHash = bundleHash;
      _cache.remove(fingerprint);
    }
    // also the bytes a tombstone of the same bundle lacks
    if (usable != null &&
        known.seq == stored.seq &&
        known.bundleHash == bundleHash) {
      _cache.putIfAbsent(fingerprint, () => usable);
    }
    if (!_cache.containsKey(fingerprint)) {
      _bury(known);
    } else {
      _trimCache();
    }
  }

  /// The stored bytes of an entry, checked without their signatures, or null if
  /// they are unusable.
  _Cached? _restored(BundleCacheEntry stored, int now) {
    try {
      final signed = SignedBundle.decode(_registry, stored.signedBundle!);
      final content = BundleContent.decode(_registry, signed.bundle);
      final matches =
          constantTimeEquals(
            content.anchor.fingerprint.bytes,
            stored.fingerprint,
          ) &&
          content.seq == stored.seq &&
          content.notAfter <= stored.keepUntil &&
          content.notAfter > now &&
          _hash(signed.bundle) == String.fromCharCodes(stored.bundleHash);
      if (!matches ||
          !ProofOfWork.satisfies(
            _registry,
            content.anchor.fingerprint,
            content.powNonce,
          ) ||
          !_hasShape(content, signed.anchorSigs)) {
        return null;
      }
      return _Cached.restored(content, signed.anchorSigs, signed.encode());
    } on BundleException {
      return null;
    }
  }

  /// The first use of restored bytes: verifies them, or drops them and keeps
  /// the tombstone.
  Future<void> _checkRestored(_Cached cached) async {
    final wireHash = _hash(cached.signedBundle);
    final valid = await _anchorSignaturesVerify(
      wireHash,
      cached.content,
      cached.anchorSigs!,
    );
    if (valid) {
      cached.verified ??= VerifiedBundle._(cached.content, cached.signedBundle);
      cached.anchorSigs = null;
      return;
    }
    _rememberFailed(wireHash);
    final fingerprint = cached.content.anchor.fingerprint;
    if (identical(_cache[fingerprint], cached)) _evict(fingerprint);
  }

  bool _acceptable(BundleContent content) {
    try {
      _checkValidNow(content);
      return true;
    } on BundleException {
      return false;
    }
  }

  /// Rule (c) and `not_after`: what depends on the policy and the time.
  void _checkValidNow(BundleContent content) {
    _checkSigSet(content);
    _checkNotAfter(content);
  }

  void _checkSigSet(BundleContent content) {
    if (!_acceptsSigSet([for (final key in content.sigKeys) key.alg])) {
      throw BundleException(BundleReason.sigSet);
    }
  }

  void _checkNotAfter(BundleContent content) {
    final now = _unixSeconds();
    if (now >= content.notAfter) throw BundleException(BundleReason.expired);
    // subtracted, so that no not_after up to 2^63-1 overflows
    if (content.notAfter - now >
        _limits.maxLifetimeSeconds + _limits.notAfterToleranceSeconds) {
      throw BundleException(BundleReason.notAfterTooFar);
    }
  }

  static bool _sameIds(List<AlgId> a, List<AlgId> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static bool _hasShape(BundleContent content, SignatureBlock block) {
    final set = content.anchor.signatureSet;
    if (!_sameIds(set.algIds, block.algIds)) return false;
    for (var i = 0; i < set.members.length; i++) {
      if (block.entries[i].signature.length != set.members[i].signatureLength) {
        return false;
      }
    }
    return true;
  }

  /// One verification per wire bytes at a time: callers that arrive while it
  /// runs share it.
  Future<bool> _anchorSignaturesVerify(
    String wireHash,
    BundleContent content,
    SignatureBlock anchorSigs,
  ) => _running[wireHash] ??= content.anchor.signatureSet
      // ascending by AlgId, which is cheapest first for the anchor sets
      .verify(
        {for (final key in content.anchor.keys) key.alg: key},
        latin1Bytes(SignedBundle.signatureContext),
        content.bytes,
        anchorSigs,
      )
      // a block body: returning the removed future would wait for itself
      .whenComplete(() {
        _running.remove(wireHash);
      });

  /// Stores a verified bundle unless, while its signatures were verified, a
  /// newer one arrived or it expired.
  VerifiedBundle _accept(
    BundleContent content,
    SignedBundle signed,
    String bundleHash,
  ) {
    _checkNotAfter(content);
    final fingerprint = content.anchor.fingerprint;
    var known = _current(fingerprint);
    if (known == null) {
      known = _known[fingerprint] = _Known(fingerprint);
    } else if (known.bundleHash == bundleHash && known.seq == content.seq) {
      final cached = _use(fingerprint)?.verified;
      if (cached != null) return cached;
    } else if (content.seq <= known.seq) {
      throw BundleException(BundleReason.seqNotHigher);
    }
    known.seq = content.seq;
    known.bundleHash = bundleHash;
    _unbury(known);
    // never shorter: an older bundle that is valid longer must stay rejected
    if (content.notAfter > known.keepUntil) known.keepUntil = content.notAfter;
    final verified = VerifiedBundle._(content, signed.encode());
    _cache.remove(fingerprint);
    _cache[fingerprint] = _Cached.of(verified);
    _changed.add(fingerprint);
    _trimCache();
    return verified;
  }

  /// The cached entry, marked as the most recently used.
  _Cached? _use(Fingerprint fingerprint) {
    final cached = _cache.remove(fingerprint);
    if (cached != null) _cache[fingerprint] = cached;
    return cached;
  }

  void _trimCache() {
    if (_cache.length > _limits.bundleCacheEntries) _evict(_cache.keys.first);
  }

  /// Drops the bytes and keeps the tombstone.
  void _evict(Fingerprint fingerprint) {
    _cache.remove(fingerprint);
    _changed.add(fingerprint);
    _bury(_known[fingerprint]!);
  }

  void _unbury(_Known known) {
    _tombstones.remove(known.tombstone);
    known.tombstone = null;
  }

  void _bury(_Known known) {
    final key = known.tombstone = (known.keepUntil, _serials++);
    _tombstones[key] = known;
    final now = _unixSeconds();
    while (_tombstones.isNotEmpty &&
        (_tombstones.length > _limits.tombstoneEntries ||
            _tombstones.firstKey()!.$1 <= now)) {
      final dropped = _tombstones.remove(_tombstones.firstKey())!.fingerprint;
      _known.remove(dropped);
      _changed.add(dropped);
    }
  }

  /// The entry of an identity; one whose retention has passed is dropped.
  _Known? _current(Fingerprint fingerprint) {
    final known = _known[fingerprint];
    if (known == null || _unixSeconds() < known.keepUntil) return known;
    _known.remove(fingerprint);
    _cache.remove(fingerprint);
    _unbury(known);
    _changed.add(fingerprint);
    return null;
  }

  BundleCacheEntry _entry(_Known known) => BundleCacheEntry(
    fingerprint: known.fingerprint.bytes,
    seq: known.seq,
    bundleHash: known.bundleHash.codeUnits,
    keepUntil: known.keepUntil,
    signedBundle: _cache[known.fingerprint]?.signedBundle,
  );

  static bool _sameEntry(BundleCacheEntry a, BundleCacheEntry b) {
    final x = a.signedBundle;
    final y = b.signedBundle;
    return a.seq == b.seq &&
        a.keepUntil == b.keepUntil &&
        constantTimeEquals(a.bundleHash, b.bundleHash) &&
        (x == null || y == null ? x == y : constantTimeEquals(x, y));
  }

  void _report() {
    if (_changed.isEmpty) return;
    final changes = {
      for (final fingerprint in _changed)
        fingerprint: _known[fingerprint] == null
            ? null
            : _entry(_known[fingerprint]!),
    };
    _changed.clear();
    _reported = true;
    try {
      _onChanged?.call(changes);
    } catch (_) {
      _changed.addAll(changes.keys);
    }
  }

  void _rejectKnownBad(String wireHash) {
    final expiry = _failed[wireHash];
    if (expiry != null && _unixSeconds() < expiry) {
      throw BundleException(BundleReason.knownBad);
    }
  }

  /// Only failed signature verifications are remembered: cheap rejections would
  /// let anyone flush the cache, and those for time, `seq` or rule (c) may not
  /// hold later.
  void _rememberFailed(String wireHash) {
    _failed.remove(wireHash);
    _failed[wireHash] = _unixSeconds() + _limits.negativeCacheSeconds;
    // insertion order is expiry order, so the oldest goes first
    if (_failed.length > _limits.negativeCacheEntries) {
      _failed.remove(_failed.keys.first);
    }
  }

  /// How many entries the stores hold, for the tests of their bookkeeping.
  @visibleForTesting
  ({int known, int cached, int tombstones, int negative}) get sizes => (
    known: _known.length,
    cached: _cache.length,
    tombstones: _tombstones.length,
    negative: _failed.length,
  );

  String _hash(List<int> bytes) => String.fromCharCodes(_digest.hash(bytes));
}
