import 'dart:typed_data';

import 'package:test/test.dart';

import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/garlic/garlic_builder.dart';
import 'package:redpanda_light_client/src/garlic/return_path.dart';

import '../golden/support/reference_crypto.dart'
    show refGcmOpen, refHkdf, refX25519;

/// The innermost deposit of a peeled garlic packet: the target OH mailbox id
/// and the delivered payload.
class GarlicDeposit {
  final Uint8List ohId;
  final Uint8List payload;
  final int hopCount;
  const GarlicDeposit(this.ohId, this.payload, this.hopCount);
}

/// Peels every forward layer of a submitted 2048-byte garlic [packet] with the
/// known [hops] (relay-side view) and returns the innermost deposit — handling
/// CMD_DELIVER, CMD_DELIVER_TAGGED and CMD_DELIVER_ACKED. Returns null when the
/// innermost layer is a CMD_RECORD_STORE / CMD_RECORD_LOOKUP (a T44 rendezvous
/// packet, not a mailbox deposit) so a mock can simply ignore those. Fails if a
/// layer is addressed to an unknown hop. Mirrors what the backend relays do end
/// to end, so a scripted single-node mock can extract the deposit a client sent
/// over garlic (T45: sends are garlic-only now).
Future<GarlicDeposit?> peelGarlicDeposit(
  Uint8List packet,
  List<TestHop> hops,
) async {
  var hopCount = 0;
  while (true) {
    final parsed = ParsedPacket.parse(packet);
    final hop = hops.firstWhere(
      (h) => _hex(h.nodeId) == _hex(parsed.nextHop),
      orElse: () => fail('garlic next_hop is not one of the known relays'),
    );
    hopCount++;
    final plaintext = await parsed.decryptLayer(hop.keys.privateKey);
    final cmd = plaintext[0];
    if (cmd == GarlicBuilder.cmdForward) {
      packet = GarlicBuilder.buildPacket(
        plaintext.sublist(1, 21),
        plaintext.sublist(21),
      );
      continue;
    }
    var offset = 1;
    final ohId = Uint8List.fromList(plaintext.sublist(offset, offset += 20));
    if (cmd == GarlicBuilder.cmdDeliverTagged) {
      offset += GarlicBuilder.sessionTagLength; // skip session tag
    } else if (cmd == GarlicBuilder.cmdDeliverAcked) {
      final tagLen = plaintext[offset++];
      offset += tagLen; // skip optional session tag
      final hopN = plaintext[offset + 36]; // return-path hop_count byte
      offset += ReturnPathBlock.serializedLength(hopN);
    } else if (cmd == GarlicBuilder.cmdRecordStore ||
        cmd == GarlicBuilder.cmdRecordLookup) {
      return null; // T44 rendezvous packet, not a mailbox deposit
    } else if (cmd != GarlicBuilder.cmdDeliver) {
      fail('unexpected garlic deliver command $cmd');
    }
    final payloadLen = ByteData.sublistView(
      Uint8List.fromList(plaintext),
    ).getUint32(offset);
    offset += 4;
    final payload = Uint8List.fromList(
      plaintext.sublist(offset, offset + payloadLen),
    );
    return GarlicDeposit(ohId, payload, hopCount);
  }
}

/// Peels every forward layer of a submitted garlic [packet] with the known
/// [hops] and returns the innermost layer's plaintext, whatever it is (its
/// first byte is the command: a deposit, or a T44 `CMD_RECORD_STORE` /
/// `CMD_RECORD_LOOKUP`). Fails if a layer is addressed to an unknown hop.
Future<Uint8List> peelGarlicInnermost(
  Uint8List packet,
  List<TestHop> hops,
) async => (await peelGarlicToExit(packet, hops)).inner;

/// [peelGarlicInnermost] plus the node id (hex) of the hop that peeled the
/// innermost layer — the node that executes the packet — the number of hops
/// of the route and the node ids along it.
Future<
  ({
    String exitNodeIdHex,
    Uint8List inner,
    int hopCount,
    List<String> routeNodeIdsHex,
  })
>
peelGarlicToExit(Uint8List packet, List<TestHop> hops) async {
  final route = <String>[];
  for (var hopCount = 1; ; hopCount++) {
    final parsed = ParsedPacket.parse(packet);
    final hop = hops.firstWhere(
      (h) => _hex(h.nodeId) == _hex(parsed.nextHop),
      orElse: () => fail('garlic next_hop is not one of the known relays'),
    );
    final plaintext = await parsed.decryptLayer(hop.keys.privateKey);
    route.add(_hex(hop.nodeId));
    if (plaintext[0] != GarlicBuilder.cmdForward) {
      return (
        exitNodeIdHex: _hex(hop.nodeId),
        inner: Uint8List.fromList(plaintext),
        hopCount: hopCount,
        routeNodeIdsHex: route,
      );
    }
    packet = GarlicBuilder.buildPacket(
      plaintext.sublist(1, 21),
      plaintext.sublist(21),
    );
  }
}

String _hex(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

/// The raw bytes of a test hop's X25519 key pair.
class TestHopKeys {
  final Uint8List privateKey;
  final Uint8List publicKey;
  TestHopKeys(CryptoKeyPair pair)
    : privateKey = pair.privateKey.bytes,
      publicKey = pair.publicKey.bytes;

  /// A fresh key pair of the onion layer (a hop key).
  static Future<TestHopKeys> generate() async =>
      TestHopKeys(await crypto.onion.dh.generateKeyPair());
}

/// A test hop: X25519 keypair + KademliaId, the relay-side view.
class TestHop {
  final Uint8List nodeId;
  final TestHopKeys keys;
  TestHop(this.nodeId, this.keys);

  static Future<TestHop> generate(int seedByte) async => TestHop(
    Uint8List.fromList(List<int>.filled(20, seedByte)),
    await TestHopKeys.generate(),
  );

  GarlicHop get asGarlicHop =>
      GarlicHop(nodeId: nodeId, encryptionPublicKey: keys.publicKey);
}

/// Parsed Flaschenpost v2 packet (relay view, format lock for the wire
/// layout of the backend `FlaschenpostV2.parse`).
class ParsedPacket {
  final int version;
  final Uint8List packetId;
  final Uint8List nextHop;
  final Uint8List nonce;
  final Uint8List ephemeralPub;
  final int ciphertextLength;
  final Uint8List ciphertext;

  ParsedPacket._({
    required this.version,
    required this.packetId,
    required this.nextHop,
    required this.nonce,
    required this.ephemeralPub,
    required this.ciphertextLength,
    required this.ciphertext,
  });

  /// Strict parse along the byte offsets of the master-spec Decision 1:
  /// [1 version][4 packet_id][20 next_hop][12 nonce][32 eph_pub][4 ct_len]
  /// [ct+tag][padding] — total exactly 2048 bytes.
  factory ParsedPacket.parse(Uint8List packet) {
    expect(packet.length, GarlicBuilder.packetSize);
    final view = ByteData.sublistView(packet);
    final ctLen = view.getUint32(69);
    expect(
      ctLen,
      inInclusiveRange(
        GarlicBuilder.minCiphertextLength,
        GarlicBuilder.maxCiphertextLength,
      ),
    );
    return ParsedPacket._(
      version: packet[0],
      packetId: Uint8List.sublistView(packet, 1, 5),
      nextHop: Uint8List.sublistView(packet, 5, 25),
      nonce: Uint8List.sublistView(packet, 25, 37),
      ephemeralPub: Uint8List.sublistView(packet, 37, 69),
      ciphertextLength: ctLen,
      ciphertext: Uint8List.sublistView(packet, 73, 73 + ctLen),
    );
  }

  /// Relay-side layer decryption (mirror of `FlaschenpostV2.decryptLayer`):
  /// key = HKDF-SHA256(X25519(hopPriv, eph_pub), salt=eph_pub,
  /// info="flaschenpost-v2"), AAD = next_hop.
  ///
  /// Runs on the golden tests' reference crypto (`package:cryptography`
  /// directly, hand-written HKDF), not on the ports the builder uses, so the
  /// relay view stays independent of the code under test. A tag that does
  /// not verify is the reference's `SecretBoxAuthenticationError`.
  Future<Uint8List> decryptLayer(List<int> hopPrivateKey) async {
    final shared = await refX25519(hopPrivateKey, ephemeralPub);
    final key = refHkdf(
      ikm: shared,
      salt: ephemeralPub,
      info: GarlicBuilder.hkdfInfo,
      length: 32,
    );
    return refGcmOpen(
      key: key,
      nonce: nonce,
      ciphertextWithTag: ciphertext,
      aad: nextHop,
    );
  }
}
