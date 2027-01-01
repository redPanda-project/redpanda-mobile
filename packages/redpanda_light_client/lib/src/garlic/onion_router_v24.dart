import 'dart:math';
import 'dart:typed_data';

import 'package:hex/hex.dart';

import '../crypto/api/api.dart';
import '../crypto/crypto_root.dart';
import '../crypto/policy/policy_view.dart';
import '../crypto/suite/suite.dart';
import '../domain/reverse_garlic_block.dart';
import 'bundle_hop_selector.dart';
import 'garlic_builder.dart';
import 'onion_packet_v24.dart';
import 'onion_router.dart';
import 'return_path24.dart';

/// The sizes of protocol 24 packets (see [OnionPacketV24]). Without a suite the
/// smallest budget over the offered ones, so that it holds under any of them.
class OnionBudgets24 implements OnionBudgets {
  final Iterable<OnionSuite> Function()? _offered;

  const OnionBudgets24([this._offered]);

  Iterable<OnionSuite> _suites(OnionSuite? suite) {
    if (suite != null) return [suite];
    final offered = _offered?.call().toList() ?? const <OnionSuite>[];
    if (offered.isNotEmpty) return offered;
    return [
      for (final id in crypto.registry.shipped(Layer.onion))
        ?crypto.registry.findOnion(id),
    ];
  }

  @override
  int maxPayload(int hopCount, {bool tagged = false, OnionSuite? suite}) => [
    for (final s in _suites(suite))
      OnionPacketV24.maxPayloadLength(s, hopCount, tagged: tagged),
  ].reduce(min);

  @override
  int maxAckedPayload(
    int hopCount, {
    required bool tagged,
    required int returnHopCount,
    OnionSuite? suite,
    OnionSuite? returnSuite,
  }) => [
    for (final s in _suites(suite))
      for (final r in _suites(returnSuite))
        OnionPacketV24.maxAckedPayloadLength(
          s,
          hopCount,
          tagged: tagged,
          returnSuite: r,
          returnHopCount: returnHopCount,
        ),
  ].reduce(min);
}

/// [OnionRouter] on protocol 24: hops and suite from verified key bundles,
/// packets from [OnionPacketV24]. Throws [StateError] if a packet cannot be
/// built now; a later attempt may choose another path.
class OnionRouter24 extends OnionBudgets24 implements OnionRouter {
  /// Null until the policy is known.
  final BundleHopSelector? Function() _hops;
  final PolicyView? Function() _policy;
  final DateTime Function() _now;

  OnionRouter24({
    required this._hops,
    required this._policy,
    required this._now,
  }) : super(() => _offeredSuites(_policy()));

  static Iterable<OnionSuite> _offeredSuites(PolicyView? policy) => [
    for (final id in policy?.preferenceOrder(Layer.onion) ?? const <SuiteId>[])
      ?crypto.registry.findOnion(id),
  ];

  static OnionPath _path(HopPath path, [List<GarlicHop>? hops]) =>
      OnionPath(hops ?? path.hops, suite: path.suite, notAfter: path.notAfter);

  /// The relays only; [closingNodeId] decides with them about the suite. If no
  /// path can include it, the path stays open.
  @override
  OnionPath selectPath({
    required int count,
    String? closingNodeId,
    Set<String> excludeAddresses = const {},
    Set<String> excludeNodeIds = const {},
    Set<String> preferWithout = const {},
  }) {
    HopPath? select(String? closing) => _hops()?.selectPath(
      count: count,
      closingNodeId: closing,
      excludeAddresses: excludeAddresses,
      excludeNodeIds: {...excludeNodeIds, ?closingNodeId},
      preferWithout: preferWithout,
    );
    var closed = closingNodeId != null;
    var path = closed ? select(closingNodeId) : null;
    // a path of the closing node alone leaves no relay
    if (path == null || (closed && path.hops.length < 2)) {
      closed = false;
      path = select(null);
    }
    if (path == null) return OnionPath.empty;
    return _path(
      path,
      closed ? path.hops.sublist(0, path.hops.length - 1) : null,
    );
  }

  // the key is that of the node's bundle, not the one of its handshake
  @override
  OnionPath? hopOf({
    required String? nodeId,
    required String? handshakeKey,
    OnionPath along = OnionPath.empty,
  }) {
    if (nodeId == null) return null;
    final path = _hops()?.hopFor(nodeId, suite: along.suite);
    return path == null ? null : _path(path);
  }

  @override
  OnionPath? blockPath(ReverseGarlicBlock block) {
    final id = block.suite;
    final suite = id == null ? null : crypto.registry.findOnion(id);
    if (suite == null || !(_policy()?.accepts(suite.id) ?? false)) return null;
    final unusable = _hops()?.unusableKeys ?? const <String>{};
    if (block.hops.any(
      (hop) => unusable.contains(HEX.encode(hop.encryptionPublicKey)),
    )) {
      return null;
    }
    return _BlockPath(block.hops, suite);
  }

  int get _seconds => _now().millisecondsSinceEpoch ~/ 1000;

  @override
  OnionReturnPath returnPath({
    required List<int> ackOhId,
    required List<int> ackSessionTag,
    required OnionPath path,
  }) {
    final suite = path.suite ?? _offeredSuites(_policy()).firstOrNull;
    if (suite == null) throw StateError('no onion suite for a return path');
    final now = _seconds;
    final end = path.notAfter;
    return _ReturnPath24(
      ReturnPath24(
        suite: suite,
        expiresAt:
            (end != null && end < now ? end : now) +
            ReverseGarlicBlock.lifetime.inSeconds,
        ackOhId: ackOhId,
        ackSessionTag: ackSessionTag,
        hops: path.hops,
      ),
      path,
    );
  }

  @override
  Future<Uint8List> deliver({
    required OnionPath path,
    required List<int> ohId,
    required List<int> payload,
    List<int>? sessionTag,
    OnionReturnPath? returnPath,
  }) {
    final back = returnPath == null ? null : _valid(returnPath);
    return _build(
      path,
      back,
      (policy, suite) => OnionPacketV24.deliver(
        policy: policy,
        suite: suite,
        hops: path.hops,
        ohId: ohId,
        payload: payload,
        sessionTag: sessionTag,
        returnPath: back,
      ),
    );
  }

  @override
  Future<Uint8List> recordStore({
    required OnionPath path,
    required List<int> kademliaStore,
  }) => _build(
    path,
    null,
    (policy, suite) => OnionPacketV24.recordStore(
      policy: policy,
      suite: suite,
      hops: path.hops,
      kademliaStore: kademliaStore,
    ),
  );

  @override
  Future<Uint8List> recordLookup({
    required OnionPath path,
    required List<int> recordKey,
    required List<int> signerId,
    required OnionReturnPath returnPath,
  }) async {
    if (signerId.length != OnionPacketV24.signerIdLength) {
      throw ArgumentError.value(signerId.length, 'signerId');
    }
    final back = _valid(returnPath);
    return _build(
      path,
      back,
      (policy, suite) => OnionPacketV24.recordLookup(
        policy: policy,
        suite: suite,
        hops: path.hops,
        recordKey: recordKey,
        signerId: signerId,
        returnPath: back,
      ),
    );
  }

  ReturnPath24 _valid(OnionReturnPath returnPath) {
    final block = (returnPath as _ReturnPath24).block;
    if (!block.isValidAt(_seconds, ReverseGarlicBlock.lifetime.inSeconds)) {
      throw StateError('the return path has expired');
    }
    return block;
  }

  Future<Uint8List> _build(
    OnionPath path,
    ReturnPath24? back,
    Future<Uint8List> Function(PolicyView policy, OnionSuite suite) build,
  ) async {
    final policy = _policy();
    final suite = path.suite;
    if (policy == null || suite == null || path.isEmpty) {
      throw StateError('no onion path');
    }
    // accepted is enough for the path of a block only
    final offered = policy.preferenceOrder(Layer.onion);
    if ((path is! _BlockPath && !offered.contains(suite.id)) ||
        (back != null && !offered.contains(back.suite.id))) {
      throw StateError('the suite of the path is not produced any more');
    }
    try {
      return await build(policy, suite);
    } on ArgumentError catch (e) {
      // the builder names no hop: find the ones whose key gives no secret
      await _skipUnusable(suite, path.hops);
      if (back != null) await _skipUnusable(back.suite, back.hops);
      throw StateError('cannot build the packet: ${e.message}');
    }
  }

  Future<void> _skipUnusable(OnionSuite suite, List<GarlicHop> hops) async {
    for (final hop in hops) {
      final own = await suite.dh.generateKeyPair();
      final shared = await suite.dh.agree(
        own.privateKey,
        suite.dh.publicKeyFromBytes(hop.encryptionPublicKey),
      );
      if (OnionPacketV24.isDegenerate(shared)) {
        _hops()?.unusableKeys.add(HEX.encode(hop.encryptionPublicKey));
      }
    }
  }
}

/// The path of a received reply block, whose suite is the partner's choice.
class _BlockPath extends OnionPath {
  const _BlockPath(super.hops, OnionSuite suite) : super(suite: suite);
}

class _ReturnPath24 implements OnionReturnPath {
  final ReturnPath24 block;

  @override
  final OnionPath path;

  _ReturnPath24(this.block, this.path);

  @override
  Uint8List get ackOhId => block.ackOhId;

  @override
  Uint8List get ackSessionTag => block.ackSessionTag;
}
