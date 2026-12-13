// Golden tests, format (b): garlic (ONION), Flaschenpost v2 — T189 / MS-CA
// phase 1. See test/golden/README.md. These tests must stay unchanged and
// green while the light client's cryptography moves behind ports.
import 'dart:typed_data';

import 'package:redpanda_light_client/src/domain/reverse_garlic_block.dart';
import 'package:redpanda_light_client/src/garlic/garlic_builder.dart';
import 'package:redpanda_light_client/src/garlic/hop_selector.dart';
import 'package:redpanda_light_client/src/garlic/return_path.dart';
import 'package:redpanda_light_client/src/garlic/rgb_builder.dart';
import 'package:redpanda_light_client/src/peer_repository.dart';
import 'package:test/test.dart';

import 'support/golden_file.dart';
import 'support/randomness.dart';
import 'support/reference_crypto.dart';

/// A relay with a FIXED X25519 key, as the reference sees it.
class RefHop {
  RefHop(this.nodeId, this.privateKey, this.publicKey);
  final Uint8List nodeId;
  final Uint8List privateKey;
  final Uint8List publicKey;

  GarlicHop get hop =>
      GarlicHop(nodeId: nodeId, encryptionPublicKey: publicKey);
}

Future<RefHop> refHop(int index) async {
  final privateKey = pattern(32, 0x20 + 17 * index, 3 + 2 * index);
  return RefHop(
    pattern(20, 0xc0 + 5 * index, 7),
    privateKey,
    await refX25519Public(privateKey),
  );
}

/// One peeled layer body `[12 nonce][32 ephemeral_pub][4 ct_len][ct + tag]`.
class PeeledLayer {
  PeeledLayer(this.plaintext, this.bodyLength);
  final Uint8List plaintext;

  /// 48 + ct_len: how many bytes of the input this layer body occupied.
  final int bodyLength;
}

/// The reference opens a layer body with the hop's private key:
/// `key = HKDF(X25519(hopPriv, ephemeral_pub), salt = ephemeral_pub,
/// info = "flaschenpost-v2")`, AES-256-GCM, AAD = the hop's 20-byte node id.
Future<PeeledLayer> refPeel(RefHop hop, List<int> body) async {
  final nonce = body.sublist(0, 12);
  final ephemeral = body.sublist(12, 44);
  final ctLength = ByteData.sublistView(
    Uint8List.fromList(body.sublist(44, 48)),
  ).getUint32(0);
  final key = refHkdf(
    ikm: await refX25519(hop.privateKey, ephemeral),
    salt: ephemeral,
    info: 'flaschenpost-v2',
    length: 32,
  );
  final plaintext = await refGcmOpen(
    key: key,
    nonce: nonce,
    ciphertextWithTag: body.sublist(48, 48 + ctLength),
    aad: hop.nodeId,
  );
  return PeeledLayer(plaintext, 48 + ctLength);
}

/// Peels a whole 2048-byte packet along [hops], checking every header field
/// and every FORWARD layer byte for byte; returns the innermost plaintext.
Future<Uint8List> refPeelPacket(Uint8List packet, List<RefHop> hops) async {
  expect(packet.length, 2048, reason: 'cell size');
  expect(packet[0], 0x02, reason: 'version byte');
  // [1..5) packet_id is random.
  expect(
    hex(packet.sublist(5, 25)),
    hex(hops.first.nodeId),
    reason: 'next_hop = first relay',
  );

  var body = packet.sublist(25);
  var paddingAfterOuterBody = -1;
  Uint8List? innermost;
  for (var i = 0; i < hops.length; i++) {
    final layer = await refPeel(hops[i], body);
    if (i == 0) {
      // Outer layer: everything after the body is random padding up to 2048.
      paddingAfterOuterBody = body.length - layer.bodyLength;
      expect(25 + layer.bodyLength + paddingAfterOuterBody, 2048);
    } else {
      expect(
        layer.bodyLength,
        body.length,
        reason: 'inner layers carry no padding of their own',
      );
    }
    if (i == hops.length - 1) {
      innermost = layer.plaintext;
      break;
    }
    // CMD_FORWARD: [0x01][20 next hop][next layer body].
    expect(layer.plaintext[0], 0x01, reason: 'layer $i is CMD_FORWARD');
    expect(
      hex(layer.plaintext.sublist(1, 21)),
      hex(hops[i + 1].nodeId),
      reason: 'layer $i forwards to hop ${i + 1}',
    );
    body = layer.plaintext.sublist(21);
  }
  final inner = innermost!;
  // Sizes: 73-byte header, 16-byte tag per layer, 85 bytes per FORWARD.
  final outerCtLength = ByteData.sublistView(packet, 69, 73).getUint32(0);
  expect(outerCtLength, inner.length + 16 + (hops.length - 1) * 85);
  expect(paddingAfterOuterBody, 2048 - 73 - outerCtLength);
  return inner;
}

void main() {
  final golden = GoldenFile('garlic_onion');
  tearDownAll(golden.saveIfRecording);

  final ohId = pattern(20, 0x70, 3);
  final sessionTag = pattern(16, 0xe0, 1);
  final ackOhId = pattern(20, 0x15, 9);
  final ackTag = pattern(16, 0x0f, 13);
  final payload = pattern(300, 0x41, 5);

  late List<RefHop> relays; // 6 relays with fixed keys
  setUpAll(() async {
    relays = [for (var i = 0; i < 6; i++) await refHop(i)];
  });
  List<GarlicHop> hopsOf(List<RefHop> list) => [for (final h in list) h.hop];

  group('layout constants', () {
    test('fixed: sizes and command bytes', () {
      golden.pin('constants', {
        'version': GarlicBuilder.version,
        'packetSize': GarlicBuilder.packetSize,
        'hkdfInfo': GarlicBuilder.hkdfInfo,
        'cmdForward': GarlicBuilder.cmdForward,
        'cmdDeliver': GarlicBuilder.cmdDeliver,
        'cmdDeliverTagged': GarlicBuilder.cmdDeliverTagged,
        'cmdDeliverAcked': GarlicBuilder.cmdDeliverAcked,
        'cmdRecordStore': GarlicBuilder.cmdRecordStore,
        'cmdRecordLookup': GarlicBuilder.cmdRecordLookup,
        'sessionTagLength': GarlicBuilder.sessionTagLength,
        'bodyHeaderLength': GarlicBuilder.bodyHeaderLength,
        'headerLength': GarlicBuilder.headerLength,
        'maxCiphertextLength': GarlicBuilder.maxCiphertextLength,
        'minCiphertextLength': GarlicBuilder.minCiphertextLength,
        'forwardLayerOverhead': GarlicBuilder.forwardLayerOverhead,
        'deliverHeaderLength': GarlicBuilder.deliverHeaderLength,
        'taggedDeliverHeaderLength': GarlicBuilder.taggedDeliverHeaderLength,
        'maxPayload.1': GarlicBuilder.maxPayloadLength(1),
        'maxPayload.3': GarlicBuilder.maxPayloadLength(3),
        'maxPayload.3.tagged': GarlicBuilder.maxPayloadLength(3, tagged: true),
        'maxAckedPayload.3.tagged.3': GarlicBuilder.maxAckedPayloadLength(
          3,
          tagged: true,
          returnHopCount: 3,
        ),
        'returnPath.maxHops': ReturnPathBlock.maxHops,
        'returnPath.maxSerializedLength': ReturnPathBlock.maxSerializedLength,
        'returnPath.hopLength': ReturnPathBlock.hopLength,
      });
      expect(GarlicBuilder.packetSize, 2048);
      expect(GarlicBuilder.headerLength, 73);
      expect(GarlicBuilder.forwardLayerOverhead, 85);
      expect(GarlicBuilder.maxPayloadLength(3), 1764);
      expect(GarlicBuilder.maxPayloadLength(3, tagged: true), 1748);
      expect(
        GarlicBuilder.maxAckedPayloadLength(3, tagged: true, returnHopCount: 3),
        1554,
      );
    });
  });

  group('deliver variants, peeled by the reference', () {
    test('reference: plain deliver over 4 hops', () async {
      final hops = relays.sublist(0, 4);
      final packet = await GarlicBuilder.build(
        hops: hopsOf(hops),
        ohId: ohId,
        payload: payload,
      );
      final inner = await refPeelPacket(packet, hops);
      // CMD_DELIVER: [0x02][20 oh_id][4 payload_len][payload]
      final expected = cat([
        [0x02],
        ohId,
        u32(payload.length),
        payload,
      ]);
      expect(hex(inner), hex(expected));
      golden.pin('deliver.plain.innerPlaintext', hex(inner));
    });

    test(
      'reference: tagged deliver over 3 hops (reply over a return path)',
      () async {
        final hops = relays.sublist(0, 3);
        final packet = await GarlicBuilder.build(
          hops: hopsOf(hops),
          ohId: ohId,
          payload: payload,
          sessionTag: sessionTag,
        );
        final inner = await refPeelPacket(packet, hops);
        // CMD_DELIVER_TAGGED: [0x03][20 oh_id][16 tag][4 payload_len][payload]
        final expected = cat([
          [0x03],
          ohId,
          sessionTag,
          u32(payload.length),
          payload,
        ]);
        expect(hex(inner), hex(expected));
        golden.pin('deliver.tagged.innerPlaintext', hex(inner));
      },
    );

    test('reference: acked deliver, tagged, 3 hops, 3-hop return path', () async {
      final hops = relays.sublist(0, 3);
      final returnHops = relays.sublist(3, 6);
      final returnPath = ReturnPathBlock(
        ackOhId: ackOhId,
        ackSessionTag: ackTag,
        hops: hopsOf(returnHops),
      );
      final packet = await GarlicBuilder.build(
        hops: hopsOf(hops),
        ohId: ohId,
        payload: payload,
        sessionTag: sessionTag,
        returnPath: returnPath,
      );
      final inner = await refPeelPacket(packet, hops);
      // CMD_DELIVER_ACKED:
      // [0x04][20 oh_id][1 tag_len][tag][return path][4 payload_len][payload]
      // return path: [20 ack_oh_id][16 ack_tag][1 hop_count][n × (20 id + 32 key)]
      final expected = cat([
        [0x04],
        ohId,
        [16],
        sessionTag,
        ackOhId,
        ackTag,
        [3],
        for (final h in returnHops) ...[h.nodeId, h.publicKey],
        u32(payload.length),
        payload,
      ]);
      expect(hex(inner), hex(expected));
      golden.pin('deliver.acked.tagged.innerPlaintext', hex(inner));
    });

    test(
      'reference: acked deliver, untagged, 1 hop, empty return path',
      () async {
        final hops = relays.sublist(0, 1);
        final returnPath = ReturnPathBlock(
          ackOhId: ackOhId,
          ackSessionTag: ackTag,
          hops: const [],
        );
        final packet = await GarlicBuilder.build(
          hops: hopsOf(hops),
          ohId: ohId,
          payload: payload,
          returnPath: returnPath,
        );
        final inner = await refPeelPacket(packet, hops);
        final expected = cat([
          [0x04],
          ohId,
          [0],
          ackOhId,
          ackTag,
          [0],
          u32(payload.length),
          payload,
        ]);
        expect(hex(inner), hex(expected));
        golden.pin('deliver.acked.untagged.innerPlaintext', hex(inner));
      },
    );

    test(
      'reference: a full cell — 3 hops, maximum payload, no padding',
      () async {
        final hops = relays.sublist(0, 3);
        final full = pattern(GarlicBuilder.maxPayloadLength(3), 9, 11);
        expect(full.length, 1764);
        final packet = await GarlicBuilder.build(
          hops: hopsOf(hops),
          ohId: ohId,
          payload: full,
        );
        final inner = await refPeelPacket(packet, hops);
        expect(ByteData.sublistView(packet, 69, 73).getUint32(0), 1975);
        expect(
          hex(inner),
          hex(
            cat([
              [0x02],
              ohId,
              u32(full.length),
              full,
            ]),
          ),
        );
        await expectLater(
          GarlicBuilder.build(
            hops: hopsOf(hops),
            ohId: ohId,
            payload: pattern(1765, 0),
          ),
          throwsA(isA<ArgumentError>()),
        );
      },
    );

    test(
      'reference: the deepest path a cell can hold (23 hops, empty payload)',
      () async {
        // maxPayloadLength(h) = 1934 - 85·(h - 1) >= 0  ⇔  h <= 23.
        expect(GarlicBuilder.maxPayloadLength(23), 64);
        expect(GarlicBuilder.maxPayloadLength(24), lessThan(0));
        final hops = [for (var i = 0; i < 23; i++) relays[i % relays.length]];
        final packet = await GarlicBuilder.build(
          hops: hopsOf(hops),
          ohId: ohId,
          payload: const [],
        );
        final inner = await refPeelPacket(packet, hops);
        expect(
          hex(inner),
          hex(
            cat([
              [0x02],
              ohId,
              u32(0),
            ]),
          ),
        );
      },
    );
  });

  group('record store / record lookup', () {
    test('reference: CMD_RECORD_STORE over 3 hops', () async {
      final hops = relays.sublist(0, 3);
      final store = pattern(1171, 0x33, 7);
      final packet = await GarlicBuilder.buildRecordStore(
        hops: hopsOf(hops),
        kademliaStore: store,
      );
      final inner = await refPeelPacket(packet, hops);
      // [0x05][4 len][KademliaStore proto]
      final expected = cat([
        [0x05],
        u32(store.length),
        store,
      ]);
      expect(hex(inner), hex(expected));
      golden.pin('recordStore.innerPlaintext.sha256', hex(refSha256(inner)));
    });

    test(
      'reference: CMD_RECORD_LOOKUP over 3 hops with a return path',
      () async {
        final hops = relays.sublist(0, 3);
        final returnHops = relays.sublist(3, 5);
        final recordKey = pattern(20, 0x99, 5);
        final packet = await GarlicBuilder.buildRecordLookup(
          hops: hopsOf(hops),
          recordKey: recordKey,
          returnPath: ReturnPathBlock(
            ackOhId: ackOhId,
            ackSessionTag: ackTag,
            hops: hopsOf(returnHops),
          ),
        );
        final inner = await refPeelPacket(packet, hops);
        // [0x06][20 record key][return path]
        final expected = cat([
          [0x06],
          recordKey,
          ackOhId,
          ackTag,
          [2],
          for (final h in returnHops) ...[h.nodeId, h.publicKey],
        ]);
        expect(hex(inner), hex(expected));
        golden.pin('recordLookup.innerPlaintext', hex(inner));
      },
    );
  });

  group('single layer and packet assembly', () {
    test('reference: encryptLayer body opens with the hop key', () async {
      final hop = relays[2];
      final plaintext = pattern(77, 0x5a, 3);
      final body = await GarlicBuilder.encryptLayer(
        hop.publicKey,
        hop.nodeId,
        plaintext,
      );
      expect(body.length, 48 + plaintext.length + 16);
      final layer = await refPeel(hop, body);
      expect(layer.bodyLength, body.length);
      expect(hex(layer.plaintext), hex(plaintext));
      // The AAD is the hop's node id: another relay cannot open the layer.
      await expectLater(
        refPeel(RefHop(relays[3].nodeId, hop.privateKey, hop.publicKey), body),
        throwsA(anything),
      );
    });

    test('reference: buildPacket header, body position and cell size', () {
      final body = pattern(500, 0x21, 3);
      final packet = GarlicBuilder.buildPacket(relays[1].nodeId, body);
      expect(packet.length, 2048);
      expect(packet[0], 0x02);
      expect(hex(packet.sublist(5, 25)), hex(relays[1].nodeId));
      expect(hex(packet.sublist(25, 525)), hex(body));
      // [1..5) packet id and [525..2048) padding are random.
      expect(
        () => GarlicBuilder.buildPacket(relays[1].nodeId, pattern(2024, 0)),
        throwsA(isA<ArgumentError>()),
      );
      expect(
        GarlicBuilder.buildPacket(relays[1].nodeId, pattern(2023, 0)).length,
        2048,
      );
    });
  });

  group('return path', () {
    test('fixed: return-path block bytes and parse', () {
      final block = ReturnPathBlock(
        ackOhId: ackOhId,
        ackSessionTag: ackTag,
        hops: hopsOf(relays.sublist(0, 4)),
      );
      final bytes = block.serialize();
      final expected = cat([
        ackOhId,
        ackTag,
        [4],
        for (final h in relays.sublist(0, 4)) ...[h.nodeId, h.publicKey],
      ]);
      expect(hex(bytes), hex(expected));
      expect(bytes.length, ReturnPathBlock.serializedLength(4));
      expect(bytes.length, 37 + 4 * 52);
      golden.pin('returnPath.block4', hex(bytes));

      final parsed = ReturnPathBlock.deserialize(bytes);
      expect(hex(parsed.ackOhId), hex(ackOhId));
      expect(hex(parsed.ackSessionTag), hex(ackTag));
      expect(parsed.hops, hasLength(4));
      for (var i = 0; i < 4; i++) {
        expect(hex(parsed.hops[i].nodeId), hex(relays[i].nodeId));
        expect(
          hex(parsed.hops[i].encryptionPublicKey),
          hex(relays[i].publicKey),
        );
      }
      expect(hex(parsed.serialize()), hex(bytes));
    });

    test(
      'fixed + frozen: reverse garlic block bytes; the reply onion built from '
      'the stored block',
      () async {
        final block = ReverseGarlicBlock(
          expiryTs: 1797984000000,
          sessionTag: sessionTag,
          ohId: ohId,
          hops: hopsOf(relays.sublist(1, 4)),
        );
        final bytes = block.serialize();
        golden.pin('reverseGarlicBlock.bytes', hex(bytes));

        // The responder side: parse the stored block and build the reply onion
        // over the hops it names, tagged with its session tag.
        final stored = unhex(
          await golden.frozen<String>(
            'reverseGarlicBlock.frozen',
            () async => hex(bytes),
          ),
        );
        final parsed = ReverseGarlicBlock.deserialize(stored);
        expect(parsed.version, 1);
        expect(parsed.expiryTs, 1797984000000);
        expect(hex(parsed.sessionTag), hex(sessionTag));
        expect(hex(parsed.ohId), hex(ohId));
        expect(parsed.sessionTagHex, hex(sessionTag));
        expect(parsed.isExpired(1797983999999), isFalse);
        expect(parsed.isExpired(1797984000000), isTrue);
        expect(hex(parsed.serialize()), hex(stored));

        final reply = await GarlicBuilder.build(
          hops: parsed.hops,
          ohId: parsed.ohId,
          payload: payload,
          sessionTag: parsed.sessionTag,
        );
        final inner = await refPeelPacket(reply, relays.sublist(1, 4));
        expect(
          hex(inner),
          hex(
            cat([
              [0x03],
              ohId,
              sessionTag,
              u32(payload.length),
              payload,
            ]),
          ),
        );
      },
    );

    test(
      'reference: RgbBuilder issues a 16-byte tag over the known relays',
      () async {
        final repository = InMemoryPeerRepository();
        await repository.load();
        for (var i = 0; i < 3; i++) {
          final address = '10.0.0.${i + 1}:59558';
          repository.addAll([address]);
          repository.updatePeer(
            address,
            nodeId: hex(relays[i].nodeId),
            encryptionPublicKey: hex(relays[i].publicKey),
          );
        }
        final before = DateTime.now().millisecondsSinceEpoch;
        final rgb = RgbBuilder(HopSelector(repository)).build(ohId: ohId);
        final after = DateTime.now().millisecondsSinceEpoch;
        expect(rgb, isNotNull);
        expect(rgb!.sessionTag, hasLength(16));
        expect(hex(rgb.ohId), hex(ohId));
        expect(rgb.version, 1);
        const day = 24 * 60 * 60 * 1000;
        expect(rgb.expiryTs, inInclusiveRange(before + day, after + day));
        expect(rgb.hops, hasLength(3));
        expect(
          {for (final h in rgb.hops) hex(h.nodeId)},
          {for (final r in relays.sublist(0, 3)) hex(r.nodeId)},
        );
        for (final h in rgb.hops) {
          final relay = relays.firstWhere(
            (r) => hex(r.nodeId) == hex(h.nodeId),
          );
          expect(hex(h.encryptionPublicKey), hex(relay.publicKey));
        }
      },
    );
  });

  // The reference above opens whatever ephemeral key and nonce a layer
  // carries, so a constant or reused one would pass it. These checks pin
  // that every draw is a fresh one (see support/randomness.dart for the
  // false-failure bounds).
  group('randomness of layers, packet id and padding', () {
    /// `(nonce, ephemeral public key)` of every layer of [packet], outermost
    /// first.
    Future<List<(Uint8List, Uint8List)>> layersOf(
      Uint8List packet,
      List<RefHop> hops,
    ) async {
      final layers = <(Uint8List, Uint8List)>[];
      var body = packet.sublist(25);
      for (var i = 0; i < hops.length; i++) {
        layers.add((body.sublist(0, 12), body.sublist(12, 44)));
        if (i == hops.length - 1) break;
        body = (await refPeel(hops[i], body)).plaintext.sublist(21);
      }
      return layers;
    }

    /// The random padding after the outer layer body.
    Uint8List paddingOf(Uint8List packet) {
      final outerCtLength = ByteData.sublistView(packet, 69, 73).getUint32(0);
      return packet.sublist(73 + outerCtLength);
    }

    test('random: every layer of a packet has its own ephemeral key and '
        'nonce, and no two packets share one', () async {
      final four = relays.sublist(0, 4);
      final three = relays.sublist(0, 3);
      final packets = <(Uint8List, List<RefHop>)>[
        // The same call twice.
        for (var i = 0; i < 2; i++)
          (
            await GarlicBuilder.build(
              hops: hopsOf(four),
              ohId: ohId,
              payload: payload,
            ),
            four,
          ),
        (
          await GarlicBuilder.build(
            hops: hopsOf(three),
            ohId: ohId,
            payload: payload,
            sessionTag: sessionTag,
            returnPath: ReturnPathBlock(
              ackOhId: ackOhId,
              ackSessionTag: ackTag,
              hops: hopsOf(relays.sublist(3, 6)),
            ),
          ),
          three,
        ),
        (
          await GarlicBuilder.buildRecordStore(
            hops: hopsOf(three),
            kademliaStore: pattern(1171, 0x33, 7),
          ),
          three,
        ),
        (
          await GarlicBuilder.buildRecordLookup(
            hops: hopsOf(three),
            recordKey: pattern(20, 0x99, 5),
            returnPath: ReturnPathBlock(
              ackOhId: ackOhId,
              ackSessionTag: ackTag,
              hops: hopsOf(relays.sublist(3, 5)),
            ),
          ),
          three,
        ),
      ];
      final nonces = <Uint8List>[];
      final ephemerals = <Uint8List>[];
      for (final (packet, hops) in packets) {
        final layers = await layersOf(packet, hops);
        expect(layers, hasLength(hops.length));
        for (final (nonce, ephemeral) in layers) {
          nonces.add(nonce);
          ephemerals.add(ephemeral);
        }
      }
      expect(nonces, hasLength(4 + 4 + 3 + 3 + 3));
      expectAllDistinct(nonces, what: 'layer nonces');
      expectAllDistinct(ephemerals, what: 'layer ephemeral keys');
      for (final nonce in nonces) {
        expectNotFiller(nonce, what: 'layer nonce');
      }
      // No layer key is one of the fixed keys of this test either.
      expectAllDistinct([
        ...ephemerals,
        for (final relay in relays) relay.publicKey,
      ], what: 'layer ephemeral keys and relay keys');

      final paddings = [for (final (packet, _) in packets) paddingOf(packet)];
      for (final padding in paddings) {
        expect(padding.length, greaterThanOrEqualTo(64));
        expectNotFiller(padding, what: 'padding');
      }
      expectAllDistinct([
        for (final padding in paddings) padding.sublist(0, 64),
      ], what: 'padding of different packets');
    });

    test('random: encryptLayer draws a fresh ephemeral key and nonce per '
        'call', () async {
      final hop = relays[2];
      final plaintext = pattern(77, 0x5a, 3);
      final bodies = [
        for (var i = 0; i < 3; i++)
          await GarlicBuilder.encryptLayer(
            hop.publicKey,
            hop.nodeId,
            plaintext,
          ),
      ];
      expectAllDistinct([
        for (final body in bodies) body.sublist(0, 12),
      ], what: 'nonces of encryptLayer');
      expectAllDistinct([
        for (final body in bodies) body.sublist(12, 44),
      ], what: 'ephemeral keys of encryptLayer');
      for (final body in bodies) {
        expectNotFiller(body.sublist(0, 12), what: 'nonce of encryptLayer');
      }
    });

    test('random: buildPacket draws packet id and padding per packet', () {
      final body = pattern(500, 0x21, 3);
      final packets = [
        for (var i = 0; i < 4; i++)
          GarlicBuilder.buildPacket(relays[1].nodeId, body),
      ];
      // A 4-byte id: four packets share one id with probability 2^-96. (Any
      // single id, zero included, is a legitimate draw.)
      expect(
        {for (final packet in packets) hex(packet.sublist(1, 5))},
        hasLength(greaterThan(1)),
        reason: 'the packet id is constant',
      );
      final paddings = [for (final packet in packets) packet.sublist(525)];
      for (final padding in paddings) {
        expect(padding, hasLength(2048 - 525));
        // 1523 random bytes hold nearly all 256 byte values.
        expect(
          padding.toSet().length,
          greaterThan(128),
          reason: 'padding is not random bytes',
        );
      }
      expectAllDistinct([
        for (final padding in paddings) padding.sublist(0, 64),
      ], what: 'padding of different packets');
      expectAllDistinct([
        for (final padding in paddings) padding.sublist(padding.length - 64),
      ], what: 'padding tails of different packets');
    });

    test('random: RgbBuilder draws a session tag per block', () async {
      final repository = InMemoryPeerRepository();
      await repository.load();
      repository.addAll(['10.0.0.1:59558']);
      repository.updatePeer(
        '10.0.0.1:59558',
        nodeId: hex(relays[0].nodeId),
        encryptionPublicKey: hex(relays[0].publicKey),
      );
      final builder = RgbBuilder(HopSelector(repository));
      final tags = [
        for (var i = 0; i < 3; i++) builder.build(ohId: ohId)!.sessionTag,
      ];
      expectAllDistinct(tags, what: 'session tags');
      for (final tag in tags) {
        expect(tag, hasLength(16));
        expectNotFiller(tag, what: 'session tag');
      }
    });
  });
}
