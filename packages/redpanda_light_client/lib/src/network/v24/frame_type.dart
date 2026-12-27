/// The type bytes of protocol-24 frames and the largest `length` field each may
/// carry, counted as on the wire (with the tag, if the body is encrypted).
/// Handshake types and commands share one u8 space. The values are those of the
/// wire registry of the node.
library;

import 'dart:math' as math;

import '../../crypto/suite/suite.dart';

/// The handshake messages. Java: `im.redpanda.transport.v24.FrameTypeV24`.
abstract final class HandshakeType {
  static const int clientHello = 0x20;
  static const int serverHello = 0x21;
  static const int policyOffer = 0x22;
  static const int identity = 0x23;
  static const int needBundle = 0x24;
  static const int verify = 0x25;
  static const int finished = 0x26;
  static const int alert = 0x27;

  /// Whether [type] is one of them; after the handshake such a frame closes
  /// the connection.
  static bool includes(int type) => type >= clientHello && type <= alert;

  /// The limit of the handshake message [type].
  static int maxLength(int type, HandshakeLimits limits) => switch (type) {
    identity => limits.identityMaxBytes,
    verify => limits.verifyMaxBytes,
    policyOffer => limits.offerMaxBytes,
    alert => limits.alertMaxBytes,
    _ => limits.messageMaxBytes,
  };
}

/// The frames after the handshake. Java: `im.redpanda.transport.v24.CommandV24`.
enum Command24 {
  ping(5, 64, fromClient: true, toClient: true),
  pong(6, 64, fromClient: true, toClient: true),
  requestPeerList(7, 64, fromClient: true),
  sendPeerList(8, 65536, toClient: true),
  updateV2Offer(17, 65536),
  updateV2Request(18, 64),
  updateV2Answer(19, 65536),
  keyBundleRequest(40, 1024, fromClient: true),
  keyBundleAnswer(41, 65536, toClient: true),
  policyAnnounce(42, 64, fromClient: true, toClient: true),
  policyRequest(43, 64, fromClient: true, toClient: true),
  policyAnswer(44, 49152, fromClient: true, toClient: true),
  kademliaStore(120, 65536),
  kademliaGet(121, 1024),
  kademliaGetAnswer(122, 65536),
  jobAck(130, 1024),
  flaschenpostPut(141, 73728, fromClient: true),
  flaschenpostV2(142, 32768, fromClient: true),
  outboundRegisterOhReq(150, 16384, fromClient: true),
  outboundRegisterOhRes(151, 1024, toClient: true),
  outboundFetchReq(152, 16384, fromClient: true),
  outboundFetchRes(153, 262144, toClient: true),
  outboundRevokeOhReq(154, 16384, fromClient: true),
  outboundRevokeOhRes(155, 1024, toClient: true),
  outboundAckFetchReq(156, 16384, fromClient: true),
  outboundAckFetchRes(157, 1024, toClient: true),
  flaschenpostPutRes(158, 1024, toClient: true),
  outboundSubscribeReq(159, 16384, fromClient: true),
  outboundSubscribeRes(160, 1024, toClient: true),
  outboundNotify(161, 1024, toClient: true);

  const Command24(
    this.byte,
    this.limit, {
    this.fromClient = false,
    this.toClient = false,
  });

  final int byte;
  final int limit;

  /// Whether a light client sends it to a node.
  final bool fromClient;

  /// Whether a node sends it to a light client.
  final bool toClient;

  /// The limit of a type the table does not name.
  static const int unknownLimit = 65536;

  static final Map<int, Command24> _byByte = {
    for (final command in values) command.byte: command,
  };

  static Command24? of(int byte) => _byByte[byte];

  /// The limit of a frame of type [byte] that a light client receives: one a
  /// node does not send to it is skipped like an unknown one and gets the
  /// smaller of both limits.
  static int receiveLimit(int byte) {
    final command = of(byte);
    if (command == null) return unknownLimit;
    return command.toClient
        ? command.limit
        : math.min(command.limit, unknownLimit);
  }
}
