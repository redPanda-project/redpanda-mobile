import 'dart:typed_data';

import 'package:hex/hex.dart';

import '../crypto/crypto_root.dart';
import '../crypto/suite/suite.dart';
import '../domain/reverse_garlic_block.dart';
import 'garlic_builder.dart';
import 'hop_selector.dart';
import 'onion_router.dart';
import 'return_path.dart';

/// The sizes of protocol 23 packets (see [GarlicBuilder]).
class OnionBudgets23 implements OnionBudgets {
  const OnionBudgets23();

  @override
  int maxPayload(int hopCount, {bool tagged = false, OnionSuite? suite}) =>
      GarlicBuilder.maxPayloadLength(hopCount, tagged: tagged);

  @override
  int maxAckedPayload(
    int hopCount, {
    required bool tagged,
    required int returnHopCount,
    OnionSuite? suite,
    OnionSuite? returnSuite,
  }) => GarlicBuilder.maxAckedPayloadLength(
    hopCount,
    tagged: tagged,
    returnHopCount: returnHopCount,
  );
}

/// [OnionRouter] on protocol 23: hops from the peer list and own handshakes,
/// packets from [GarlicBuilder].
class OnionRouter23 extends OnionBudgets23 implements OnionRouter {
  final HopSelector _selector;

  OnionRouter23(this._selector);

  @override
  OnionPath selectPath({
    required int count,
    String? closingNodeId,
    Set<String> excludeAddresses = const {},
    Set<String> excludeNodeIds = const {},
    Set<String> preferWithout = const {},
  }) => OnionPath(
    _selector.selectHops(
      count: count,
      excludeAddresses: excludeAddresses,
      excludeNodeIds: excludeNodeIds,
      preferWithout: preferWithout,
    ),
  );

  @override
  OnionPath? hopOf({
    required String? nodeId,
    required String? handshakeKey,
    OnionPath along = OnionPath.empty,
  }) {
    if (nodeId == null || nodeId.length != GarlicHop.nodeIdLength * 2) {
      return null;
    }
    if (handshakeKey == null ||
        handshakeKey.length != crypto.onion.dh.publicKeyLength * 2) {
      return null;
    }
    return OnionPath([
      GarlicHop(
        nodeId: HEX.decode(nodeId),
        encryptionPublicKey: HEX.decode(handshakeKey),
      ),
    ]);
  }

  // a block with a suite belongs to protocol 24
  @override
  OnionPath? blockPath(ReverseGarlicBlock block) =>
      block.suite == null ? OnionPath(block.hops) : null;

  @override
  OnionReturnPath returnPath({
    required List<int> ackOhId,
    required List<int> ackSessionTag,
    required OnionPath path,
  }) => _ReturnPath23(
    ReturnPathBlock(
      ackOhId: ackOhId,
      ackSessionTag: ackSessionTag,
      hops: path.hops,
    ),
    path,
  );

  @override
  Future<Uint8List> deliver({
    required OnionPath path,
    required List<int> ohId,
    required List<int> payload,
    List<int>? sessionTag,
    OnionReturnPath? returnPath,
  }) => GarlicBuilder.build(
    hops: path.hops,
    ohId: ohId,
    payload: payload,
    sessionTag: sessionTag,
    returnPath: (returnPath as _ReturnPath23?)?.block,
  );

  @override
  Future<Uint8List> recordStore({
    required OnionPath path,
    required List<int> kademliaStore,
  }) => GarlicBuilder.buildRecordStore(
    hops: path.hops,
    kademliaStore: kademliaStore,
  );

  @override
  Future<Uint8List> recordLookup({
    required OnionPath path,
    required List<int> recordKey,
    required List<int> signerId,
    required OnionReturnPath returnPath,
  }) => GarlicBuilder.buildRecordLookup(
    hops: path.hops,
    recordKey: recordKey,
    returnPath: (returnPath as _ReturnPath23).block,
  );
}

class _ReturnPath23 implements OnionReturnPath {
  final ReturnPathBlock block;

  @override
  final OnionPath path;

  _ReturnPath23(this.block, this.path);

  @override
  Uint8List get ackOhId => block.ackOhId;

  @override
  Uint8List get ackSessionTag => block.ackSessionTag;
}
