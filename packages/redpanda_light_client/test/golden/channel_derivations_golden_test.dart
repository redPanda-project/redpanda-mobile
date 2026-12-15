// Golden tests, format (f): everything derived from the channel secret —
// channel identity, rendezvous keys, the signed and encrypted rendezvous
// record — T189 / MS-CA phase 1. See test/golden/README.md. These tests must
// stay unchanged and green while the light client's cryptography moves
// behind ports.
import 'dart:convert';
import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/channel_rendezvous.dart';
import 'package:redpanda_light_client/src/crypto/rendezvous_manager.dart';
import 'package:redpanda_light_client/src/domain/channel.dart';
import 'package:redpanda_light_client/src/domain/oh_descriptor.dart';
import 'package:redpanda_light_client/src/generated/commands.pb.dart'
    show KademliaStore;
import 'package:test/test.dart';

import 'support/golden_file.dart';
import 'support/randomness.dart';
import 'support/reference_crypto.dart';

/// The fixed-size record plaintext as the reference lays it out:
/// `[1 version = 1][1 count]` then per entry `[32 participant id][8 ts BE]
/// [1 name_len][name][1 oh_count]` and per OH `[1 ep_len][endpoint]
/// [20 handle id][32 auth key]`, zero-padded to 996 bytes.
Uint8List refEncodeEntries(List<RendezvousEntry> entries) {
  final body = cat([
    [1, entries.length],
    for (final e in entries) ...[
      e.participantId,
      u64(e.entryTs),
      [utf8.encode(e.name).length],
      utf8.encode(e.name),
      [e.ohs.length],
      for (final oh in e.ohs) ...[
        [utf8.encode(oh.serverEndpoint).length],
        utf8.encode(oh.serverEndpoint),
        oh.handleId,
        oh.authPublicKey,
      ],
    ],
  ]);
  return cat([body, Uint8List(996 - body.length)]);
}

void main() {
  final golden = GoldenFile('channel_derivations');
  tearDownAll(golden.saveIfRecording);

  final secret = pattern(32, 0x5e, 7);
  final otherSecret = pattern(32, 0x5f, 7);
  const label = 'Golden — ä€';
  // 2026-12-11 14:40:00 UTC and the day before.
  const nowMs = 1797000000000;
  const today = '11.12.26';
  const yesterday = '10.12.26';

  // Every derivation, written out by the reference.
  final authSeed = refHkdf(
    ikm: secret,
    salt: const [],
    info: 'redpanda.channel.auth.v4',
    length: 32,
  );
  final kEnc = refHkdf(
    ikm: secret,
    salt: const [],
    info: 'redpanda.channel.kenc.v4',
    length: 32,
  );
  final recordSeed = refSha256(
    cat([ascii('redpanda.channel.rendezvous.v1'), secret]),
  );
  Uint8List participant(int role) => refSha256(
    cat([
      ascii('redpanda.channel.participant.v4'),
      secret,
      [role],
    ]),
  );
  final creatorId = participant(0);
  final joinerId = participant(1);

  late Uint8List authPublic;
  late Uint8List recordPublicExport; // [32 Ed25519][32 X25519]
  setUpAll(() async {
    authPublic = await refEd25519Public(authSeed);
    recordPublicExport = cat([
      await refEd25519Public(recordSeed),
      await refX25519Public(refSha256(recordSeed)),
    ]);
  });

  Uint8List refKademliaId(String day) =>
      refSha256(cat([ascii(day), recordPublicExport])).sublist(0, 20);

  /// `Ed25519(recordSeed, SHA-256(ts (8 BE) ‖ content))`.
  Future<Uint8List> refRecordSignature(int timestampMs, List<int> content) =>
      refEd25519Sign(recordSeed, refSha256(cat([u64(timestampMs), content])));

  /// Record content `[12 nonce][ct + tag]` under `k_enc`, empty AAD.
  Future<Uint8List> refOpenContent(List<int> content) {
    expect(content.length, 1024, reason: 'record bucket size');
    return refGcmOpen(
      key: kEnc,
      nonce: content.sublist(0, 12),
      ciphertextWithTag: content.sublist(12),
    );
  }

  Future<Uint8List> refSealContent(
    List<int> nonce,
    List<RendezvousEntry> entries,
  ) async => cat([
    nonce,
    await refGcmSeal(
      key: kEnc,
      nonce: nonce,
      plaintext: refEncodeEntries(entries),
    ),
  ]);

  OHDescriptor descriptor(int i) => OHDescriptor(
    serverEndpoint: '10.1.2.${i + 3}:59558',
    handleId: pattern(20, 0x40 + i, 3),
    authPublicKey: pattern(32, 0x80 + i, 5),
  );
  List<RendezvousEntry> entries() => [
    RendezvousEntry(
      participantId: creatorId,
      name: 'Alice — ä',
      entryTs: nowMs - 5000,
      ohs: [descriptor(0), descriptor(1), descriptor(2)],
    ),
    RendezvousEntry(
      participantId: joinerId,
      name: 'Bob',
      entryTs: nowMs - 1000,
      ohs: [descriptor(3)],
    ),
  ];

  void expectEntries(List<RendezvousEntry> actual, List<RendezvousEntry> want) {
    expect(hex(refEncodeEntries(actual)), hex(refEncodeEntries(want)));
  }

  group('derivations from the channel secret', () {
    test('fixed: ChannelRendezvous key derivations', () async {
      expect(hex(await ChannelRendezvous.authSeed(secret)), hex(authSeed));
      expect(hex(await ChannelRendezvous.kEnc(secret)), hex(kEnc));
      expect(hex(ChannelRendezvous.recordSeed(secret)), hex(recordSeed));
      expect(
        hex(ChannelRendezvous.participantId(secret, isCreator: true)),
        hex(creatorId),
      );
      expect(
        hex(ChannelRendezvous.participantId(secret, isCreator: false)),
        hex(joinerId),
      );
      expect(
        hex(await ChannelRendezvous.recordPublicExport(secret)),
        hex(recordPublicExport),
      );
      expect(ChannelRendezvous.utcDayString(nowMs), today);
      expect(ChannelRendezvous.utcDayString(nowMs - 86400000), yesterday);
      expect(
        hex(await ChannelRendezvous.rendezvousKademliaId(secret, nowMs)),
        hex(refKademliaId(today)),
      );
      expect(
        hex(
          await ChannelRendezvous.rendezvousKademliaId(
            secret,
            nowMs - 86400000,
          ),
        ),
        hex(refKademliaId(yesterday)),
      );

      golden.pin('authSeed', hex(authSeed));
      golden.pin('kEnc', hex(kEnc));
      golden.pin('recordSeed', hex(recordSeed));
      golden.pin('participantId.creator', hex(creatorId));
      golden.pin('participantId.joiner', hex(joinerId));
      golden.pin('recordPublicExport', hex(recordPublicExport));
      golden.pin('rendezvousKademliaId.today', hex(refKademliaId(today)));
      golden.pin(
        'rendezvousKademliaId.yesterday',
        hex(refKademliaId(yesterday)),
      );
      golden.pin('constants', {
        'domainTag': ChannelRendezvous.domainTag,
        'kEncInfo': ChannelRendezvous.kEncInfo,
        'authSeedInfo': ChannelRendezvous.authSeedInfo,
        'participantTag': ChannelRendezvous.participantTag,
        'recordSizeBytes': ChannelRendezvous.recordSizeBytes,
        'plaintextLength': ChannelRendezvous.plaintextLength,
        'plaintextVersion': ChannelRendezvous.plaintextVersion,
        'maxRecordAgeMs': ChannelRendezvous.maxRecordAgeMs,
      });
      expect(ChannelRendezvous.recordSizeBytes, 1024);
      expect(ChannelRendezvous.plaintextLength, 996);
    });

    test('fixed: Channel.fromSecret, creator and joiner', () async {
      final creator = await Channel.fromSecret(label, secret, isCreator: true);
      final joiner = await Channel.fromSecret(label, secret, isCreator: false);
      final channelId = hex(refSha256(authPublic));

      for (final channel in [creator, joiner]) {
        expect(channel.label, label);
        expect(hex(channel.channelSecret), hex(secret));
        expect(hex(channel.encryptionKey), hex(kEnc));
        expect(hex(channel.authPublicKey), hex(authPublic));
        expect(hex(channel.channelPublicKey), hex(authPublic));
        expect(channel.id, channelId);
        expect(channel.counterpartOhDescriptor, isNull);
      }
      expect(creator.isCreator, isTrue);
      expect(hex(creator.authPrivateKey!), hex(authSeed));
      expect(hex(creator.ownParticipantId), hex(creatorId));
      expect(hex(creator.counterpartParticipantId), hex(joinerId));
      expect(joiner.isCreator, isFalse);
      expect(joiner.authPrivateKey, isNull);
      expect(hex(joiner.ownParticipantId), hex(joinerId));
      expect(hex(joiner.counterpartParticipantId), hex(creatorId));

      // QR v4: nothing but the secret is shared; reading a code is joining.
      final qr = creator.toJson();
      expect(qr, '{"v":4,"l":"$label","sk":"${hex(secret)}"}');
      expect(joiner.toJson(), qr);
      final scanned = await Channel.fromJson(qr);
      expect(scanned, joiner);
      expect(scanned.id, channelId);

      golden.pin('channel.id', channelId);
      golden.pin('channel.authPublicKey', hex(authPublic));
      golden.pin('channel.qr', qr);

      await expectLater(
        Channel.fromSecret(label, pattern(31, 0), isCreator: true),
        throwsA(isA<ArgumentError>()),
      );
    });
  });

  group('rendezvous record', () {
    test('fixed: record plaintext layout', () {
      final encoded = ChannelRendezvous.encodeEntries(entries());
      expect(encoded.length, 996);
      expect(hex(encoded), hex(refEncodeEntries(entries())));
      golden.pin('record.plaintext.sha256', hex(refSha256(encoded)));
      expectEntries(ChannelRendezvous.decodeEntries(encoded), entries());
    });

    test('fixed: signContent — exact signature, verifyRecord', () async {
      final content = pattern(1024, 0x17, 5);
      final record = await ChannelRendezvous.signContent(
        secret,
        content,
        nowMs,
      );
      expect(record.timestampMs, nowMs);
      expect(hex(record.publicKey), hex(recordPublicExport));
      expect(hex(record.content), hex(content));
      expect(
        hex(record.signature),
        hex(await refRecordSignature(nowMs, content)),
      );
      golden.pin('record.signContent.signature', hex(record.signature));
      expect(await ChannelRendezvous.verifyRecord(record), isTrue);
      expect(
        await refEd25519Verify(
          recordPublicExport.sublist(0, 32),
          refSha256(cat([u64(nowMs), content])),
          record.signature,
        ),
        isTrue,
      );

      // The signature covers the timestamp and the content.
      SignedRendezvousRecord copy({
        int? timestampMs,
        List<int>? content,
        List<int>? publicKey,
      }) => SignedRendezvousRecord(
        timestampMs: timestampMs ?? record.timestampMs,
        publicKey: publicKey ?? record.publicKey,
        content: content ?? record.content,
        signature: record.signature,
      );
      expect(
        await ChannelRendezvous.verifyRecord(copy(timestampMs: nowMs + 1)),
        isFalse,
      );
      expect(
        await ChannelRendezvous.verifyRecord(
          copy(content: Uint8List.fromList(content)..[1023] ^= 1),
        ),
        isFalse,
      );
      expect(
        await ChannelRendezvous.verifyRecord(
          copy(
            publicKey: await ChannelRendezvous.recordPublicExport(otherSecret),
          ),
        ),
        isFalse,
      );
    });

    test(
      'reference: encryptRecordContent is opened by the reference',
      () async {
        final content = await ChannelRendezvous.encryptRecordContent(
          secret,
          entries(),
        );
        expect(content.length, 1024);
        expect(
          hex(await refOpenContent(content)),
          hex(refEncodeEntries(entries())),
        );
      },
    );

    test('reference: buildSignedRecord — content and signature', () async {
      final record = await ChannelRendezvous.buildSignedRecord(
        secret,
        entries(),
        nowMs,
      );
      expect(record.timestampMs, nowMs);
      expect(hex(record.publicKey), hex(recordPublicExport));
      expect(
        hex(await refOpenContent(record.content)),
        hex(refEncodeEntries(entries())),
      );
      expect(
        hex(record.signature),
        hex(await refRecordSignature(nowMs, record.content)),
      );
      expect(await ChannelRendezvous.verifyRecord(record), isTrue);
    });

    test('frozen: contents of main and of the reference decrypt to the '
        'entries', () async {
      final byMain = unhex(
        await golden.frozen<String>(
          'record.contentByMain',
          () async => hex(
            await ChannelRendezvous.encryptRecordContent(secret, entries()),
          ),
        ),
      );
      final byReference = unhex(
        await golden.frozen<String>(
          'record.contentByReference',
          () async =>
              hex(await refSealContent(pattern(12, 0xa1, 3), entries())),
        ),
      );
      expect(
        hex(byReference),
        hex(await refSealContent(pattern(12, 0xa1, 3), entries())),
      );
      for (final content in [byMain, byReference]) {
        expectEntries(
          await ChannelRendezvous.decryptRecordContent(secret, content),
          entries(),
        );
        await expectLater(
          ChannelRendezvous.decryptRecordContent(otherSecret, content),
          throwsA(anything),
        );
        await expectLater(
          ChannelRendezvous.decryptRecordContent(
            secret,
            Uint8List.fromList(content)..[500] ^= 1,
          ),
          throwsA(anything),
        );
      }
      expect(
        hex(await refOpenContent(byMain)),
        hex(refEncodeEntries(entries())),
      );
    });
  });

  group('RendezvousManager', () {
    const channelId = 'golden-channel';

    RendezvousManager manager({required bool isCreator}) {
      return RendezvousManager()..register(
        channelId,
        channelSecret: secret,
        isCreator: isCreator,
        ownName: isCreator ? 'Alice — ä' : 'Bob',
      );
    }

    test('fixed: lookup and publish keys', () async {
      final m = manager(isCreator: true);
      final keys = await m.lookupKeys(channelId, nowMs);
      expect(
        [for (final k in keys) hex(k)],
        [hex(refKademliaId(today)), hex(refKademliaId(yesterday))],
      );
      expect(
        hex((await m.publishKey(channelId, nowMs))!),
        hex(refKademliaId(today)),
      );
    });

    test('reference: buildSignedStore — the published record', () async {
      final m = manager(isCreator: true);
      expect(await m.buildSignedStore(channelId, nowMs), isNull);
      m.setOwnOhs(channelId, [descriptor(0), descriptor(1)]);
      final storeBytes = (await m.buildSignedStore(channelId, nowMs))!;

      final store = KademliaStore.fromBuffer(storeBytes);
      expect(store.timestamp.toInt(), nowMs);
      expect(hex(store.publicKey), hex(recordPublicExport));
      expect(
        hex(store.signature),
        hex(await refRecordSignature(nowMs, store.content)),
      );
      final own = RendezvousEntry(
        participantId: creatorId,
        name: 'Alice — ä',
        entryTs: nowMs,
        ohs: [descriptor(0), descriptor(1)],
      );
      expect(
        hex(await refOpenContent(store.content)),
        hex(refEncodeEntries([own])),
      );
    });

    test(
      'frozen: a stored record of main and one of the reference resolve',
      () async {
        // The creator's published KademliaStore, as main built it.
        final byMain = unhex(
          await golden.frozen<String>('store.byMain', () async {
            final m = manager(isCreator: true)
              ..setOwnOhs(channelId, [descriptor(0), descriptor(1)]);
            return hex((await m.buildSignedStore(channelId, nowMs))!);
          }),
        );
        final joiner = manager(isCreator: false);
        final resolved = await joiner.applyResolvedRecord(
          channelId,
          RendezvousManager.recordFromStoreBytes(byMain),
          nowMs + 60000,
        );
        expect(resolved, [descriptor(0), descriptor(1)]);
        expect(joiner.knowsCounterpartEntry(channelId), isTrue);

        // A record built by the reference alone (newer entry, other OHs).
        final newer = [
          RendezvousEntry(
            participantId: creatorId,
            name: 'Alice — ä',
            entryTs: nowMs + 1000,
            ohs: [descriptor(2)],
          ),
        ];
        final content = await refSealContent(pattern(12, 0xb7, 3), newer);
        final byReference = SignedRendezvousRecord(
          timestampMs: nowMs + 1000,
          publicKey: recordPublicExport,
          content: content,
          signature: await refRecordSignature(nowMs + 1000, content),
        );
        golden.pin('store.byReference.content', hex(content));
        golden.pin('store.byReference.signature', hex(byReference.signature));
        expect(
          await joiner.applyResolvedRecord(
            channelId,
            byReference,
            nowMs + 60000,
          ),
          [descriptor(2)],
        );

        // Not accepted: a stale record, a foreign signing key over the same
        // content (key pin), a broken signature.
        final fresh = manager(isCreator: false);
        expect(
          await fresh.applyResolvedRecord(
            channelId,
            byReference,
            nowMs + 1000 + ChannelRendezvous.maxRecordAgeMs + 1,
          ),
          isNull,
        );
        final foreignSeed = refSha256(
          cat([ascii('redpanda.channel.rendezvous.v1'), otherSecret]),
        );
        final foreign = SignedRendezvousRecord(
          timestampMs: nowMs + 1000,
          publicKey: cat([
            await refEd25519Public(foreignSeed),
            await refX25519Public(refSha256(foreignSeed)),
          ]),
          content: content,
          signature: await refEd25519Sign(
            foreignSeed,
            refSha256(cat([u64(nowMs + 1000), content])),
          ),
        );
        expect(await ChannelRendezvous.verifyRecord(foreign), isTrue);
        expect(
          await fresh.applyResolvedRecord(channelId, foreign, nowMs + 60000),
          isNull,
        );
        final broken = SignedRendezvousRecord(
          timestampMs: nowMs + 1001,
          publicKey: recordPublicExport,
          content: content,
          signature: byReference.signature,
        );
        expect(
          await fresh.applyResolvedRecord(channelId, broken, nowMs + 60000),
          isNull,
        );
        expect(fresh.knowsCounterpartEntry(channelId), isFalse);
      },
    );
  });

  // The reference opens a record under whatever nonce it carries. `k_enc` is
  // the same for every republish of a channel's record, so a repeated nonce
  // is a repeated (key, nonce) pair. These pin fresh draws (false-failure
  // bounds in support/randomness.dart).
  group('randomness of record nonces and channel secrets', () {
    test('random: every record content has its own nonce', () async {
      final nonces = [
        for (var i = 0; i < 3; i++)
          (await ChannelRendezvous.encryptRecordContent(
            secret,
            entries(),
          )).sublist(0, 12),
        for (var i = 0; i < 2; i++)
          (await ChannelRendezvous.buildSignedRecord(
            secret,
            entries(),
            nowMs,
          )).content.sublist(0, 12),
      ];
      expectAllDistinct(nonces, what: 'record nonces');
      for (final nonce in nonces) {
        expectNotFiller(nonce, what: 'record nonce');
      }
    });

    test('random: Channel.generate draws a 32-byte secret per '
        'channel', () async {
      final channels = [
        for (var i = 0; i < 3; i++) await Channel.generate(label),
      ];
      final secrets = [for (final c in channels) c.channelSecret];
      expectAllDistinct(secrets, what: 'channel secrets');
      for (final channel in channels) {
        expect(channel.channelSecret, hasLength(32));
        expectNotFiller(channel.channelSecret, what: 'channel secret');
        // Everything else follows from the secret, as for a fixed one.
        final same = await Channel.fromSecret(
          label,
          channel.channelSecret,
          isCreator: true,
        );
        expect(channel.id, same.id);
        expect(hex(channel.encryptionKey), hex(same.encryptionKey));
        expect(hex(channel.authPublicKey), hex(same.authPublicKey));
      }
      expect({for (final c in channels) c.id}, hasLength(3));
    });
  });
}
