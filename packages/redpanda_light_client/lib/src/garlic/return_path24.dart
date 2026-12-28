import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/suite/suite.dart';
import 'package:redpanda_light_client/src/garlic/garlic_builder.dart';

/// The return path block of protocol 24, which names its onion suite and its
/// expiry. Mirrors the node's `ReturnPathV24`.
///
/// ```
/// [1  version = 0x02]
/// [2  suite_id]
/// [8  expires_at]       // Unix seconds
/// [20 ack_oh_id]
/// [16 ack_session_tag]
/// [1  hop_count 0..4]
/// [hop_count × (20 kademlia_id + encryption key of the suite)]
/// ```
class ReturnPath24 {
  static const int version = 0x02;
  static const int maxHops = 4;

  /// How far the expiry may lie beyond the lifetime, for the sender's clock.
  static const int clockToleranceSeconds = 600;

  /// version, suite_id, expires_at, ack_oh_id, tag and hop_count.
  static const int _headerLength =
      1 + 2 + 8 + GarlicHop.nodeIdLength + GarlicBuilder.sessionTagLength + 1;

  final OnionSuite suite;
  final int expiresAt;
  final Uint8List ackOhId;
  final Uint8List ackSessionTag;
  final List<GarlicHop> hops;

  ReturnPath24({
    required this.suite,
    required this.expiresAt,
    required List<int> ackOhId,
    required List<int> ackSessionTag,
    required List<GarlicHop> hops,
  }) : ackOhId = Uint8List.fromList(ackOhId),
       ackSessionTag = Uint8List.fromList(ackSessionTag),
       hops = List.unmodifiable(hops) {
    if (this.ackOhId.length != GarlicHop.nodeIdLength) {
      throw ArgumentError.value(this.ackOhId.length, 'ackOhId');
    }
    if (this.ackSessionTag.length != GarlicBuilder.sessionTagLength) {
      throw ArgumentError.value(this.ackSessionTag.length, 'ackSessionTag');
    }
    if (this.hops.length > maxHops) {
      throw ArgumentError.value(this.hops.length, 'hops', 'at most $maxHops');
    }
  }

  static int serializedLength(OnionSuite suite, int hopCount) =>
      _headerLength +
      hopCount * (GarlicHop.nodeIdLength + suite.dh.publicKeyLength);

  Uint8List serialize() {
    final expiry = ByteData(8)..setInt64(0, expiresAt);
    final out = BytesBuilder()
      ..addByte(version)
      ..add(suite.id.toBytes())
      ..add(expiry.buffer.asUint8List())
      ..add(ackOhId)
      ..add(ackSessionTag)
      ..addByte(hops.length);
    for (final hop in hops) {
      out
        ..add(hop.nodeId)
        ..add(hop.encryptionPublicKey);
    }
    return out.toBytes();
  }

  /// Parses exactly one block; [findSuite] is the registry's lookup of the
  /// shipped onion suites. Throws [FormatException] for anything else. Says
  /// nothing about expiry or policy.
  factory ReturnPath24.deserialize(
    List<int> bytes,
    OnionSuite? Function(SuiteId) findSuite,
  ) {
    final data = Uint8List.fromList(bytes);
    if (data.length < _headerLength || data[0] != version) {
      throw const FormatException('ReturnPath24: no block of this version');
    }
    final suite = findSuite(SuiteId.readFrom(data, 1));
    if (suite == null) {
      throw const FormatException('ReturnPath24: unknown suite');
    }
    final hopCount = data[_headerLength - 1];
    if (hopCount > maxHops ||
        data.length != serializedLength(suite, hopCount)) {
      throw const FormatException('ReturnPath24: hop count or length');
    }
    var offset = 11;
    Uint8List take(int length) => data.sublist(offset, offset += length);
    final ackOhId = take(GarlicHop.nodeIdLength);
    final tag = take(GarlicBuilder.sessionTagLength);
    offset = _headerLength;
    return ReturnPath24(
      suite: suite,
      expiresAt: ByteData.sublistView(data).getInt64(3),
      ackOhId: ackOhId,
      ackSessionTag: tag,
      hops: [
        for (var i = 0; i < hopCount; i++)
          GarlicHop(
            nodeId: take(GarlicHop.nodeIdLength),
            encryptionPublicKey: take(suite.dh.publicKeyLength),
          ),
      ],
    );
  }

  /// Whether the path has not expired at [now] (Unix seconds) and does not
  /// reach further than [maxLifetimeSeconds] plus the clock tolerance. A value
  /// with the top bit set reads as negative and never counts.
  bool isValidAt(int now, int maxLifetimeSeconds) =>
      expiresAt > now &&
      expiresAt <= now + maxLifetimeSeconds + clockToleranceSeconds;
}
