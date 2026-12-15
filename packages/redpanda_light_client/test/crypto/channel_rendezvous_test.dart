import 'dart:typed_data';

import 'package:hex/hex.dart';
import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/channel_rendezvous.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/crypto_utils.dart';
import 'package:redpanda_light_client/src/domain/oh_descriptor.dart';
import 'package:test/test.dart';

/// Cross-check vectors generated from the reference `redpanda.jar`
/// (`im.redpanda.dht.ChannelDht`, T43 release cdc726ab…) for
/// channelSecret = bytes 0x00..0x1f. See the task's vector generator.
const _skHex =
    '000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f';
const _recordPubkeyHex =
    '472bf471805191c1d91160177c130f768eff71accd9430df7ac8c78338eafe83'
    'dd972f08beef48a682d05acf3b080bc357a0e5a19672bdee2d8f037b2e7be246';
const _ts = 1000000000000;
const _kademliaIdHex = 'dd83fa6b288e25f3aa52545015316b6fe379ab01';
// buildRecordContent(sk, [0xAB * 1024], ts) → deterministic Ed25519 signature.
// Regenerated for the 1024-byte bucket; the backend pins the same vector in
// ChannelDhtTest.buildRecordContent_matchesTheClientCrossCheckVector.
const _contentSignatureHex =
    'e649ea68beaedc8e66a11765ec5d4b3fbac2bf58e54815105741fd6007276893'
    '4838668388001641eac6c21223ec4e195fc590b1c91571ae9c0699932b411600';
const _ts2 = 1752960000000;
const _kademliaIdTs2Hex = '3b581f272eb90fc51fce892b881512ae104cce4a';

Uint8List _sk() => Uint8List.fromList(HEX.decode(_skHex));

OHDescriptor _oh(String ep) => OHDescriptor(
  serverEndpoint: ep,
  handleId: CryptoUtils.randomBytes(20),
  authPublicKey: CryptoUtils.randomBytes(32),
);

RendezvousEntry _entry({
  required List<int> id,
  required String name,
  required int ts,
  required List<OHDescriptor> ohs,
}) => RendezvousEntry(participantId: id, name: name, entryTs: ts, ohs: ohs);

void main() {
  group('derivations match the backend (byte-for-byte)', () {
    test(
      'recordPublicExport equals NodeId.fromSeed(...).exportPublic()',
      () async {
        final pub = await ChannelRendezvous.recordPublicExport(_sk());
        expect(HEX.encode(pub), _recordPubkeyHex);
      },
    );

    test('rendezvousKademliaId matches for two timestamps/days', () async {
      final id = await ChannelRendezvous.rendezvousKademliaId(_sk(), _ts);
      expect(HEX.encode(id), _kademliaIdHex);
      final id2 = await ChannelRendezvous.rendezvousKademliaId(_sk(), _ts2);
      expect(HEX.encode(id2), _kademliaIdTs2Hex);
    });

    test(
      'signContent reproduces the backend Ed25519 record signature',
      () async {
        final content = Uint8List(ChannelRendezvous.recordSizeBytes)
          ..fillRange(0, ChannelRendezvous.recordSizeBytes, 0xAB);
        final signed = await ChannelRendezvous.signContent(_sk(), content, _ts);
        expect(HEX.encode(signed.signature), _contentSignatureHex);
        expect(HEX.encode(signed.publicKey), _recordPubkeyHex);
        expect(await ChannelRendezvous.verifyRecord(signed), isTrue);
      },
    );

    test('derivations are deterministic and channel-specific', () async {
      final a = await ChannelRendezvous.recordPublicExport(_sk());
      final b = await ChannelRendezvous.recordPublicExport(_sk());
      expect(a, b);
      final other = await ChannelRendezvous.recordPublicExport(
        CryptoUtils.randomBytes(32),
      );
      expect(a, isNot(equals(other)));
    });
  });

  group('utcDayString matches SimpleDateFormat("dd.MM.yy") UTC', () {
    test('known timestamps', () {
      expect(ChannelRendezvous.utcDayString(_ts), '09.09.01');
      expect(ChannelRendezvous.utcDayString(0), '01.01.70');
    });
  });

  group('plaintext codec', () {
    test('round-trips entries and ignores padding', () {
      final entries = [
        _entry(
          id: CryptoUtils.randomBytes(32),
          name: 'Alice',
          ts: 1234,
          ohs: [_oh('1.2.3.4:59558'), _oh('5.6.7.8:59558')],
        ),
        _entry(
          id: CryptoUtils.randomBytes(32),
          name: 'Bob 🐼',
          ts: 5678,
          ohs: [_oh('9.9.9.9:59558')],
        ),
      ];
      final encoded = ChannelRendezvous.encodeEntries(entries);
      expect(encoded.length, ChannelRendezvous.plaintextLength);
      final decoded = ChannelRendezvous.decodeEntries(encoded);
      expect(decoded.length, 2);
      expect(decoded[0].name, 'Alice');
      expect(decoded[0].entryTs, 1234);
      expect(decoded[0].ohs.length, 2);
      expect(decoded[0].ohs[0].serverEndpoint, '1.2.3.4:59558');
      expect(decoded[1].name, 'Bob 🐼');
      expect(decoded[1].ohs.single.serverEndpoint, '9.9.9.9:59558');
    });

    test('two participants with k=3 OHs fit the 1024-byte bucket', () {
      final entries = [
        for (var p = 0; p < 2; p++)
          _entry(
            id: CryptoUtils.randomBytes(32),
            name: 'Participant $p',
            ts: 1000 + p,
            ohs: [
              _oh('123.123.123.123:59558'),
              _oh('200.200.200.200:59558'),
              _oh('42.42.42.42:59558'),
            ],
          ),
      ];
      final encoded = ChannelRendezvous.encodeEntries(entries);
      expect(encoded.length, ChannelRendezvous.plaintextLength);
    });

    test('k=3 with IPv6 endpoints still fits for two participants', () {
      // The bucket must hold the worst realistic 1:1 case, not just IPv4:
      // an IPv6 endpoint costs ~96 bytes per descriptor instead of ~74.
      final entries = [
        for (var p = 0; p < 2; p++)
          _entry(
            id: CryptoUtils.randomBytes(32),
            name: 'Participant $p',
            ts: 1000 + p,
            ohs: [
              for (var i = 0; i < 3; i++)
                _oh('[2001:db8:85a3:8d3:1319:8a2e:370:$i]:59558'),
            ],
          ),
      ];
      final encoded = ChannelRendezvous.encodeEntries(entries);
      expect(encoded.length, ChannelRendezvous.plaintextLength);
    });

    test('three participants with k=3 OHs still fit on IPv4', () {
      // k=3 is the last redundancy that leaves room for a third participant —
      // the guard behind RedPandaLightClient.ohRedundancy. A k=4 set of three
      // participants overflows (1055 > 996 bytes), and the overflow would only
      // ever surface as a swallowed publish error.
      final entries = [
        for (var p = 0; p < 3; p++)
          _entry(
            id: CryptoUtils.randomBytes(32),
            name: 'Participant $p',
            ts: 1000 + p,
            ohs: [for (var i = 0; i < 3; i++) _oh('123.123.123.12$i:59558')],
          ),
      ];
      final encoded = ChannelRendezvous.encodeEntries(entries);
      expect(encoded.length, ChannelRendezvous.plaintextLength);

      final withFourth = [
        for (final e in entries)
          _entry(
            id: e.participantId,
            name: e.name,
            ts: e.entryTs,
            ohs: [...e.ohs, _oh('123.123.123.99:59558')],
          ),
      ];
      expect(
        () => ChannelRendezvous.encodeEntries(withFourth),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('oversized payload throws', () {
      final entries = [
        for (var p = 0; p < 6; p++)
          _entry(
            id: CryptoUtils.randomBytes(32),
            name: 'Participant number $p with a long name',
            ts: 1000,
            ohs: [for (var i = 0; i < 3; i++) _oh('some.host.example:59558')],
          ),
      ];
      expect(
        () => ChannelRendezvous.encodeEntries(entries),
        throwsA(isA<ArgumentError>()),
      );
    });
  });

  group('record encrypt/decrypt', () {
    test('round-trips through the fixed 1024-byte bucket', () async {
      final sk = CryptoUtils.randomBytes(32);
      final entries = [
        _entry(
          id: CryptoUtils.randomBytes(32),
          name: 'Alice',
          ts: 42,
          ohs: [_oh('1.1.1.1:59558')],
        ),
      ];
      final content = await ChannelRendezvous.encryptRecordContent(sk, entries);
      expect(content.length, ChannelRendezvous.recordSizeBytes);
      final decoded = await ChannelRendezvous.decryptRecordContent(sk, content);
      expect(decoded.single.name, 'Alice');
      expect(decoded.single.ohs.single.serverEndpoint, '1.1.1.1:59558');
    });

    test(
      'every encryption is a fresh nonce (constant size, no leak)',
      () async {
        final sk = CryptoUtils.randomBytes(32);
        final entries = [
          _entry(
            id: CryptoUtils.randomBytes(32),
            name: 'A',
            ts: 1,
            ohs: [_oh('1.1.1.1:59558')],
          ),
        ];
        final c1 = await ChannelRendezvous.encryptRecordContent(sk, entries);
        final c2 = await ChannelRendezvous.encryptRecordContent(sk, entries);
        expect(c1.length, c2.length);
        expect(c1, isNot(equals(c2))); // random nonce
      },
    );

    test('wrong channel secret cannot decrypt', () async {
      final sk = CryptoUtils.randomBytes(32);
      final content = await ChannelRendezvous.encryptRecordContent(sk, [
        _entry(
          id: CryptoUtils.randomBytes(32),
          name: 'A',
          ts: 1,
          ohs: [_oh('1.1.1.1:59558')],
        ),
      ]);
      expect(
        () => ChannelRendezvous.decryptRecordContent(
          CryptoUtils.randomBytes(32),
          content,
        ),
        throwsA(isA<AeadAuthenticationException>()),
      );
    });
  });

  group('newest-wins per-participant merge', () {
    test('keeps the newest entryTs per participant', () {
      final idA = CryptoUtils.randomBytes(32);
      final idB = CryptoUtils.randomBytes(32);
      final existing = [
        _entry(id: idA, name: 'A-old', ts: 100, ohs: [_oh('1.1.1.1:1')]),
        _entry(id: idB, name: 'B-old', ts: 100, ohs: [_oh('2.2.2.2:2')]),
      ];
      final incoming = [
        _entry(id: idA, name: 'A-new', ts: 200, ohs: [_oh('3.3.3.3:3')]),
        _entry(id: idB, name: 'B-stale', ts: 50, ohs: [_oh('4.4.4.4:4')]),
      ];
      final merged = ChannelRendezvous.mergeEntries(existing, incoming);
      expect(merged.length, 2);
      final byId = {for (final e in merged) HEX.encode(e.participantId): e};
      expect(byId[HEX.encode(idA)]!.name, 'A-new');
      expect(byId[HEX.encode(idA)]!.ohs.single.serverEndpoint, '3.3.3.3:3');
      expect(byId[HEX.encode(idB)]!.name, 'B-old'); // stale incoming ignored
    });
  });

  // `verifyRecord` accepts exactly one shape: a 64-byte public export, 1024
  // bytes of content and a 64-byte signature. Every record below carries a
  // signature that IS valid for its timestamp and content under the key in
  // the first 32 bytes of its public key, so only the length check can
  // reject it.
  group('verifyRecord rejects every other length', () {
    const ts = _ts;
    Uint8List content(int length) => Uint8List(length)..fillRange(0, length, 7);

    /// [content] signed with the record key of [_sk], whatever its length
    /// (`signContent` refuses anything but 1024 bytes).
    Future<Uint8List> sign(Uint8List content) async {
      final signer = crypto.signatures.signer;
      final hash = crypto.digest.hash([
        ...(ByteData(8)..setInt64(0, ts)).buffer.asUint8List(),
        ...content,
      ]);
      return signer.sign(
        signer.privateKeyFromBytes(ChannelRendezvous.recordSeed(_sk())),
        hash,
      );
    }

    late SignedRendezvousRecord valid;

    setUp(() async {
      valid = await ChannelRendezvous.signContent(_sk(), content(1024), ts);
    });

    test('the unchanged record and the local signing helper verify', () async {
      expect(await ChannelRendezvous.verifyRecord(valid), isTrue);
      expect(valid.publicKey, hasLength(64));
      expect(valid.signature, hasLength(64));
      expect(await sign(valid.content), valid.signature);
    });

    for (final length in [0, 63, 65, 96]) {
      test('public key of $length bytes', () async {
        // Shorter: the export cut off; longer: the export plus zero bytes.
        // From 32 bytes on the Ed25519 key in front is the right one.
        final publicKey = Uint8List(length)
          ..setRange(0, length < 64 ? length : 64, valid.publicKey);
        final record = SignedRendezvousRecord(
          timestampMs: ts,
          publicKey: publicKey,
          content: valid.content,
          signature: valid.signature,
        );
        expect(await ChannelRendezvous.verifyRecord(record), isFalse);
      });
    }

    for (final length in [63, 65]) {
      test('signature of $length bytes', () async {
        final signature = Uint8List(length)
          ..setRange(0, length < 64 ? length : 64, valid.signature);
        final record = SignedRendezvousRecord(
          timestampMs: ts,
          publicKey: valid.publicKey,
          content: valid.content,
          signature: signature,
        );
        expect(await ChannelRendezvous.verifyRecord(record), isFalse);
      });
    }

    for (final length in [1023, 1025]) {
      test('content of $length bytes, validly signed', () async {
        final record = SignedRendezvousRecord(
          timestampMs: ts,
          publicKey: valid.publicKey,
          content: content(length),
          signature: await sign(content(length)),
        );
        expect(await ChannelRendezvous.verifyRecord(record), isFalse);
      });
    }
  });
}
