import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/policy/policy_view.dart';
import 'package:redpanda_light_client/src/crypto/suite/suite.dart';
import 'package:redpanda_light_client/src/garlic/garlic_builder.dart';
import 'package:redpanda_light_client/src/garlic/return_path24.dart';

/// Builds the onion packet of protocol 24, which names its suite. Mirrors the
/// node's `OnionPacketV24`.
///
/// ```
/// [1  version = 0x03]
/// [2  suite_id]
/// [4  packet_id]
/// [20 next_hop]
/// [nonce][ephemeral_pub][4 ciphertext_len][ciphertext + tag]
/// [random padding]      // to the suite's cell size
/// ```
///
/// Per layer: `key = HKDF(salt = ephemeral_pub, ikm = shared secret,
/// info = "rp-onion-v24" | suite_id)` with the suite's KDF, associated data
/// `version | suite_id | next_hop`. One suite holds for all layers. The layer
/// plaintexts are those of [GarlicBuilder], with a [ReturnPath24] as block.
///
/// Every method that builds a packet throws [ArgumentError] if [PolicyView]
/// does not accept the suite of the packet or of a return path in it, if the
/// path is empty, a hop key gives an all-zero shared secret or the content
/// does not fit.
abstract final class OnionPacketV24 {
  static const int version = 0x03;
  static const String hkdfLabel = 'rp-onion-v24';

  static const int signerIdLength = 32;

  /// version, suite_id, packet_id and next_hop.
  static const int prefixLength = 1 + 2 + 4 + GarlicHop.nodeIdLength;

  static int bodyHeaderLength(OnionSuite suite) =>
      suite.aead.nonceLength + suite.dh.publicKeyLength + 4;

  static int headerLength(OnionSuite suite) =>
      prefixLength + bodyHeaderLength(suite);

  static int maxCiphertextLength(OnionSuite suite) =>
      suite.cellSize - headerLength(suite);

  static int minCiphertextLength(OnionSuite suite) => suite.aead.tagLength + 1;

  /// What each forwarding hop takes from the innermost plaintext.
  static int forwardLayerOverhead(OnionSuite suite) =>
      1 +
      GarlicHop.nodeIdLength +
      bodyHeaderLength(suite) +
      suite.aead.tagLength;

  /// Largest innermost plaintext over [hopCount] hops.
  static int maxPlaintextLength(OnionSuite suite, int hopCount) =>
      maxCiphertextLength(suite) -
      suite.aead.tagLength -
      (hopCount - 1) * forwardLayerOverhead(suite);

  /// Largest payload of [deliver] without a return path.
  static int maxPayloadLength(
    OnionSuite suite,
    int hopCount, {
    bool tagged = false,
  }) =>
      maxPlaintextLength(suite, hopCount) -
      (tagged
          ? GarlicBuilder.taggedDeliverHeaderLength
          : GarlicBuilder.deliverHeaderLength);

  /// Largest payload of [deliver] with a return path of [returnHopCount] hops
  /// under [returnSuite].
  static int maxAckedPayloadLength(
    OnionSuite suite,
    int hopCount, {
    required bool tagged,
    required OnionSuite returnSuite,
    required int returnHopCount,
  }) =>
      maxPlaintextLength(suite, hopCount) -
      GarlicBuilder.ackedDeliverHeaderLength(tagged: tagged) -
      ReturnPath24.serializedLength(returnSuite, returnHopCount);

  /// A packet that deposits [payload] into the mailbox [ohId]: untagged, with
  /// a [sessionTag], or asking for an acknowledgement over [returnPath] (with
  /// or without tag).
  static Future<Uint8List> deliver({
    required PolicyView policy,
    required OnionSuite suite,
    required List<GarlicHop> hops,
    required List<int> ohId,
    required List<int> payload,
    List<int>? sessionTag,
    ReturnPath24? returnPath,
  }) async {
    _checkPolicy(policy, suite, returnPath);
    if (ohId.length != GarlicHop.nodeIdLength) {
      throw ArgumentError.value(ohId.length, 'ohId');
    }
    if (sessionTag != null &&
        sessionTag.length != GarlicBuilder.sessionTagLength) {
      throw ArgumentError.value(sessionTag.length, 'sessionTag');
    }
    final inner = BytesBuilder();
    if (returnPath != null) {
      inner
        ..addByte(GarlicBuilder.cmdDeliverAcked)
        ..add(ohId)
        ..addByte(sessionTag?.length ?? 0)
        ..add(sessionTag ?? const [])
        ..add(returnPath.serialize());
    } else {
      inner
        ..addByte(
          sessionTag != null
              ? GarlicBuilder.cmdDeliverTagged
              : GarlicBuilder.cmdDeliver,
        )
        ..add(ohId)
        ..add(sessionTag ?? const []);
    }
    inner
      ..add(_uint32(payload.length))
      ..add(payload);
    return _wrap(suite, hops, inner.toBytes());
  }

  /// A packet whose last hop stores a channel rendezvous record.
  static Future<Uint8List> recordStore({
    required PolicyView policy,
    required OnionSuite suite,
    required List<GarlicHop> hops,
    required List<int> kademliaStore,
  }) async {
    _checkPolicy(policy, suite, null);
    final inner = BytesBuilder()
      ..addByte(GarlicBuilder.cmdRecordStore)
      ..add(_uint32(kademliaStore.length))
      ..add(kademliaStore);
    return _wrap(suite, hops, inner.toBytes());
  }

  /// A packet whose last hop looks [recordKey] up and answers over
  /// [returnPath]. [signerId] follows the key where a record is named by both.
  static Future<Uint8List> recordLookup({
    required PolicyView policy,
    required OnionSuite suite,
    required List<GarlicHop> hops,
    required List<int> recordKey,
    List<int> signerId = const [],
    required ReturnPath24 returnPath,
  }) async {
    _checkPolicy(policy, suite, returnPath);
    if (recordKey.length != GarlicHop.nodeIdLength) {
      throw ArgumentError.value(recordKey.length, 'recordKey');
    }
    if (signerId.isNotEmpty && signerId.length != signerIdLength) {
      throw ArgumentError.value(signerId.length, 'signerId');
    }
    final inner = BytesBuilder()
      ..addByte(GarlicBuilder.cmdRecordLookup)
      ..add(recordKey)
      ..add(signerId)
      ..add(returnPath.serialize());
    return _wrap(suite, hops, inner.toBytes());
  }

  /// The key of one layer.
  static Future<Uint8List> layerKey(
    OnionSuite suite,
    List<int> sharedSecret,
    List<int> ephemeralPublicKey,
  ) => suite.kdf.derive(
    ikm: sharedSecret,
    salt: ephemeralPublicKey,
    info: [...latin1Bytes(hkdfLabel), ...suite.id.toBytes()],
    length: suite.aead.keyLength,
  );

  static Uint8List associatedData(OnionSuite suite, List<int> nextHop) =>
      Uint8List.fromList([version, ...suite.id.toBytes(), ...nextHop]);

  /// An all-zero X25519 result: the hop key or ephemeral key has low order.
  static bool isDegenerate(List<int> sharedSecret) =>
      sharedSecret.every((byte) => byte == 0);

  /// Frames a layer body as a packet with a random packet_id and padding.
  static Uint8List buildPacket(
    OnionSuite suite,
    List<int> nextHop,
    List<int> body,
  ) {
    final packet = BytesBuilder()
      ..addByte(version)
      ..add(suite.id.toBytes())
      ..add(crypto.random.bytes(4)) // packet_id
      ..add(nextHop)
      ..add(body);
    final padding = suite.cellSize - packet.length;
    if (padding < 0) {
      throw ArgumentError.value(body.length, 'body', 'does not fit the cell');
    }
    packet.add(crypto.random.bytes(padding));
    return packet.toBytes();
  }

  static void _checkPolicy(
    PolicyView policy,
    OnionSuite suite,
    ReturnPath24? returnPath,
  ) {
    for (final used in [suite, if (returnPath != null) returnPath.suite]) {
      if (!policy.accepts(used.id)) {
        throw ArgumentError('the policy does not accept suite ${used.id}');
      }
    }
  }

  static Future<Uint8List> _wrap(
    OnionSuite suite,
    List<GarlicHop> hops,
    List<int> innermost,
  ) async {
    if (hops.isEmpty) {
      throw ArgumentError.value(hops.length, 'hops', 'need at least one hop');
    }
    final max = maxPlaintextLength(suite, hops.length);
    if (innermost.length > max) {
      throw ArgumentError.value(
        innermost.length,
        'payload',
        'the innermost layer exceeds $max bytes for ${hops.length} hops',
      );
    }
    var body = await _seal(suite, hops.last, innermost);
    for (var i = hops.length - 2; i >= 0; i--) {
      final forward = BytesBuilder()
        ..addByte(GarlicBuilder.cmdForward)
        ..add(hops[i + 1].nodeId)
        ..add(body);
      body = await _seal(suite, hops[i], forward.toBytes());
    }
    return buildPacket(suite, hops.first.nodeId, body);
  }

  /// `[nonce][ephemeral_pub][4 ct_len][ct+tag]` for one hop.
  static Future<Uint8List> _seal(
    OnionSuite suite,
    GarlicHop hop,
    List<int> plaintext,
  ) async {
    final ephemeral = await suite.dh.generateKeyPair();
    final shared = await suite.dh.agree(
      ephemeral.privateKey,
      suite.dh.publicKeyFromBytes(hop.encryptionPublicKey),
    );
    if (isDegenerate(shared)) {
      throw ArgumentError('unusable hop key');
    }
    final key = await layerKey(suite, shared, ephemeral.publicKey.bytes);
    final nonce = crypto.random.bytes(suite.aead.nonceLength);
    final ciphertext = await suite.aead.seal(
      key,
      nonce,
      plaintext,
      associatedData(suite, hop.nodeId),
    );
    return (BytesBuilder()
          ..add(nonce)
          ..add(ephemeral.publicKey.bytes)
          ..add(_uint32(ciphertext.length))
          ..add(ciphertext))
        .toBytes();
  }

  static Uint8List _uint32(int value) =>
      (ByteData(4)..setUint32(0, value)).buffer.asUint8List();
}
