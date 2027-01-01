import 'dart:typed_data';

import '../crypto/suite/suite.dart';
import '../domain/reverse_garlic_block.dart';
import 'garlic_builder.dart';

/// The hops of one onion path, first hop first.
class OnionPath {
  final List<GarlicHop> hops;

  /// The suite the keys of [hops] are for; null on protocol 23.
  final OnionSuite? suite;

  /// Unix seconds: the earliest end of validity of those keys; null if they
  /// have none.
  final int? notAfter;

  const OnionPath(this.hops, {this.suite, this.notAfter});

  static const OnionPath empty = OnionPath([]);

  int get length => hops.length;
  bool get isEmpty => hops.isEmpty;
  bool get isNotEmpty => hops.isNotEmpty;

  /// [hops] taken from this path, in any order.
  OnionPath withHops(List<GarlicHop> hops) =>
      OnionPath(hops, suite: suite, notAfter: notAfter);

  /// This path continued by [next], which was chosen for the same suite.
  OnionPath followedBy(OnionPath next) {
    assert(
      suite == null || next.suite == null || suite!.id == next.suite!.id,
      'one suite per path',
    );
    final a = notAfter;
    final b = next.notAfter;
    return OnionPath(
      [...hops, ...next.hops],
      suite: suite ?? next.suite,
      notAfter: a == null || (b != null && b < a) ? b : a,
    );
  }
}

/// The way an answer to a packet takes back to the own mailbox [ackOhId].
abstract interface class OnionReturnPath {
  Uint8List get ackOhId;
  Uint8List get ackSessionTag;
  OnionPath get path;
}

/// How much payload fits into one packet.
abstract interface class OnionBudgets {
  int maxPayload(int hopCount, {bool tagged = false, OnionSuite? suite});

  /// With a request for an R-ACK over [returnHopCount] hops.
  int maxAckedPayload(
    int hopCount, {
    required bool tagged,
    required int returnHopCount,
    OnionSuite? suite,
    OnionSuite? returnSuite,
  });
}

/// Chooses hops and builds onions for one protocol version.
abstract interface class OnionRouter implements OnionBudgets {
  /// Up to [count] relays; empty if none is eligible. [closingNodeId] names
  /// the node the caller will close the path with, so that the relays fit it.
  OnionPath selectPath({
    required int count,
    String? closingNodeId,
    Set<String> excludeAddresses = const {},
    Set<String> excludeNodeIds = const {},
    // Relays only if too few others do, see [HopSelector.choose].
    Set<String> preferWithout = const {},
  });

  /// The one hop of a node known from an own connection to it, by [nodeId]
  /// and the key of that handshake, to be used with the hops of [along].
  /// Null if no packet can be encrypted to it.
  OnionPath? hopOf({
    required String? nodeId,
    required String? handshakeKey,
    OnionPath along = OnionPath.empty,
  });

  /// The path of a received reply block; null if none can be built over it.
  OnionPath? blockPath(ReverseGarlicBlock block);

  OnionReturnPath returnPath({
    required List<int> ackOhId,
    required List<int> ackSessionTag,
    required OnionPath path,
  });

  /// A packet depositing [payload] in the mailbox [ohId].
  Future<Uint8List> deliver({
    required OnionPath path,
    required List<int> ohId,
    required List<int> payload,
    List<int>? sessionTag,
    OnionReturnPath? returnPath,
  });

  /// A packet storing a DHT record.
  Future<Uint8List> recordStore({
    required OnionPath path,
    required List<int> kademliaStore,
  });

  /// A packet looking a DHT record up, answered over [returnPath]. On
  /// protocol 24 [signerId] names the record with [recordKey]; 23 has none.
  Future<Uint8List> recordLookup({
    required OnionPath path,
    required List<int> recordKey,
    required List<int> signerId,
    required OnionReturnPath returnPath,
  });
}
