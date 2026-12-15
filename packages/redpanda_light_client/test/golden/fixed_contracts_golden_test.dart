// Golden tests of small fixed contracts that the per-format files do not
// state on their own — T189 / MS-CA phase 1. See test/golden/README.md.
// These tests must stay unchanged and green while the light client's
// cryptography moves behind ports.
//
// - the sizes of channel format v4, as LITERALS: nothing here is computed
//   from a length the code under test reports;
// - `RpDiag.hash16`, the hash a node must be able to recompute;
// - "a verifier answers `false` for input of the wrong form and does not
//   throw": `OHKeypair.verify` and `ChannelRendezvous.verifyRecord`;
// - `GarlicBuilder.encryptLayer` refuses a hop key that is not 32 bytes.
//
// (The rotation path of the same verifier contract is pinned through the
// client in `decrypt_failure_golden_test.dart`.)
import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/channel_rendezvous.dart';
import 'package:redpanda_light_client/src/crypto/oh_keypair.dart';
import 'package:redpanda_light_client/src/diagnostics/rp_diag.dart';
import 'package:redpanda_light_client/src/domain/channel.dart';
import 'package:redpanda_light_client/src/garlic/garlic_builder.dart';
import 'package:test/test.dart';

import 'support/reference_crypto.dart';

/// Runs [call] and requires that it completes — through the future — with
/// `false`.
Future<void> expectFalseWithoutThrowing(
  Future<bool> Function() call, {
  required String what,
}) async {
  final Future<bool> pending;
  try {
    pending = call();
  } catch (e) {
    fail('$what: thrown synchronously: $e');
  }
  final bool result;
  try {
    result = await pending;
  } catch (e) {
    fail('$what: a verifier must answer false, it threw ${e.runtimeType}: $e');
  }
  expect(result, isFalse, reason: what);
}

void main() {
  final secret = pattern(32, 0x5e, 7);
  const nowMs = 1797000000000;

  group('channel format v4: sizes as literals', () {
    // Where the VALUES are pinned: `channel_derivations_golden_test.dart`
    // (fixture keys authSeed, kEnc, recordSeed, participantId.*,
    // recordPublicExport, rendezvousKademliaId.*, channel.id,
    // constants.recordSizeBytes / plaintextLength). This test pins the
    // sizes on their own, so a size that came to be computed from a suite's
    // lengths cannot drift together with its expectation.
    test('fixed: derived keys and ids', () async {
      expect(await ChannelRendezvous.authSeed(secret), hasLength(32));
      expect(await ChannelRendezvous.kEnc(secret), hasLength(32));
      expect(ChannelRendezvous.recordSeed(secret), hasLength(32));
      expect(
        ChannelRendezvous.participantId(secret, isCreator: true),
        hasLength(32),
      );
      expect(
        ChannelRendezvous.participantId(secret, isCreator: false),
        hasLength(32),
      );
      expect(await ChannelRendezvous.recordPublicExport(secret), hasLength(64));
      expect(
        await ChannelRendezvous.rendezvousKademliaId(secret, nowMs),
        hasLength(20),
      );

      final channel = await Channel.fromSecret('L', secret, isCreator: true);
      expect(channel.id, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(channel.channelSecret, hasLength(32));
      expect(channel.encryptionKey, hasLength(32));
      expect(channel.authPublicKey, hasLength(32));
      expect(channel.authPrivateKey, hasLength(32));
      expect(channel.ownParticipantId, hasLength(32));
    });

    test('fixed: record — plaintext 996, content 1024 = 12 + 996 + 16, '
        'signature 64 over a 32-byte digest', () async {
      expect(ChannelRendezvous.plaintextLength, 996);
      expect(ChannelRendezvous.recordSizeBytes, 1024);

      final entries = [
        RendezvousEntry(
          participantId: ChannelRendezvous.participantId(
            secret,
            isCreator: true,
          ),
          name: 'Alice — ä',
          entryTs: nowMs - 5000,
          ohs: const [],
        ),
      ];
      final plaintext = ChannelRendezvous.encodeEntries(entries);
      expect(plaintext, hasLength(996));
      expect(ChannelRendezvous.encodeEntries(const []), hasLength(996));

      final content = await ChannelRendezvous.encryptRecordContent(
        secret,
        entries,
      );
      expect(content, hasLength(1024));
      // [12 nonce][996 ciphertext][16 tag], opened by the reference under
      // the 32-byte K_enc it derives itself.
      final kEnc = refHkdf(
        ikm: secret,
        salt: const [],
        info: 'redpanda.channel.kenc.v4',
        length: 32,
      );
      final opened = await refGcmOpen(
        key: kEnc,
        nonce: content.sublist(0, 12),
        ciphertextWithTag: content.sublist(12),
      );
      expect(opened, hasLength(996));
      expect(hex(opened), hex(plaintext));
      expect(content.length - 12 - opened.length, 16, reason: 'tag');

      final record = await ChannelRendezvous.buildSignedRecord(
        secret,
        entries,
        nowMs,
      );
      expect(record.content, hasLength(1024));
      expect(record.publicKey, hasLength(64));
      expect(record.signature, hasLength(64));
      // The signature is over SHA-256(int64 BE timestamp ‖ content), 32
      // bytes, under the first 32 bytes of the public export.
      final digest = refSha256(cat([u64(nowMs), record.content]));
      expect(digest, hasLength(32));
      expect(
        await refEd25519Verify(
          record.publicKey.sublist(0, 32),
          digest,
          record.signature,
        ),
        isTrue,
      );

      // Content of any other length is not a record.
      for (final length in [1023, 1025]) {
        await expectLater(
          ChannelRendezvous.decryptRecordContent(secret, Uint8List(length)),
          throwsA(isA<FormatException>()),
          reason: 'content of $length bytes',
        );
      }
    });
  });

  group('RpDiag.hash16', () {
    test('fixed: the first 16 hex characters of SHA-256', () {
      // Known SHA-256 values, as literals.
      expect(RpDiag.hash16(const []), 'e3b0c44298fc1c14');
      expect(RpDiag.hash16('abc'.codeUnits), 'ba7816bf8f01cfea');
      // 1000 bytes 00 01 … ff 00 01 …
      expect(RpDiag.hash16(pattern(1000, 0)), 'a8af099bf2e87860');
      expect(
        RpDiag.hash16(Uint8List.fromList(pattern(1000, 0))),
        'a8af099bf2e87860',
      );
      // The same through the reference, for inputs of other sizes.
      for (final input in [pattern(1, 0x80), pattern(2048, 7, 3)]) {
        final hash = RpDiag.hash16(input);
        expect(hash, hex(refSha256(input)).substring(0, 16));
        expect(hash, matches(RegExp(r'^[0-9a-f]{16}$')));
      }
    });
  });

  group('a verifier answers false for input of the wrong form', () {
    test('fixed: OHKeypair.verify — signature of 0, 63 and 65 bytes, another '
        'message', () async {
      final keypair = await OHKeypair.fromPrivateKeyBytes(pattern(32, 7));
      final message = pattern(40, 3);
      final signature = await keypair.sign(message);
      expect(signature, hasLength(64));
      expect(await keypair.verify(message, signature), isTrue);

      for (final (what, candidate) in [
        ('empty signature', Uint8List(0)),
        ('63-byte signature', signature.sublist(0, 63)),
        ('65-byte signature', Uint8List.fromList([...signature, 0])),
        (
          '65-byte signature, leading byte',
          Uint8List.fromList([0, ...signature]),
        ),
        (
          '128-byte signature',
          Uint8List.fromList([...signature, ...signature]),
        ),
        ('all-zero signature', Uint8List(64)),
        ('all-0xff signature', Uint8List(64)..fillRange(0, 64, 0xff)),
      ]) {
        await expectFalseWithoutThrowing(
          () => keypair.verify(message, candidate),
          what: 'OHKeypair.verify, $what',
        );
      }
      for (final (what, other) in [
        ('empty message', Uint8List(0)),
        ('message cut by one byte', message.sublist(0, 39)),
        ('message with one more byte', Uint8List.fromList([...message, 0])),
      ]) {
        await expectFalseWithoutThrowing(
          () => keypair.verify(other, signature),
          what: 'OHKeypair.verify, $what',
        );
      }
    });

    test(
      'fixed: ChannelRendezvous.verifyRecord — public key of 0 / 31 / 32 '
      '/ 63 / 65 bytes, signature of 63 / 65, content of 1023 / 1025',
      () async {
        final record = await ChannelRendezvous.buildSignedRecord(
          secret,
          const [],
          nowMs,
        );
        expect(await ChannelRendezvous.verifyRecord(record), isTrue);

        List<int> resized(List<int> bytes, int length) => [
          for (var i = 0; i < length; i++) i < bytes.length ? bytes[i] : 0,
        ];
        Future<void> expectRefused(
          String what, {
          List<int>? publicKey,
          List<int>? content,
          List<int>? signature,
        }) => expectFalseWithoutThrowing(
          () => ChannelRendezvous.verifyRecord(
            SignedRendezvousRecord(
              timestampMs: record.timestampMs,
              publicKey: publicKey ?? record.publicKey,
              content: content ?? record.content,
              signature: signature ?? record.signature,
            ),
          ),
          what: 'verifyRecord, $what',
        );

        // Today: only the full 64-byte export is a public key. In particular
        // the bare 32-byte verify key — which would verify — is refused.
        for (final length in [0, 31, 32, 63, 65]) {
          await expectRefused(
            'public key of $length bytes',
            publicKey: resized(record.publicKey, length),
          );
        }
        for (final length in [0, 63, 65]) {
          await expectRefused(
            'signature of $length bytes',
            signature: resized(record.signature, length),
          );
        }
        // The signature is made over the resized content, so only the
        // length check can refuse it.
        final recordSeed = ChannelRendezvous.recordSeed(secret);
        for (final length in [0, 1023, 1025]) {
          final content = resized(record.content, length);
          await expectRefused(
            'content of $length bytes',
            content: content,
            signature: await refEd25519Sign(
              recordSeed,
              refSha256(cat([u64(record.timestampMs), content])),
            ),
          );
        }
        // Right sizes, wrong values.
        await expectRefused('all-zero public key', publicKey: Uint8List(64));
        await expectRefused('all-zero signature', signature: Uint8List(64));
        // The X25519 half of the export is not covered by the signature.
        expect(
          await ChannelRendezvous.verifyRecord(
            SignedRendezvousRecord(
              timestampMs: record.timestampMs,
              publicKey: [...record.publicKey.sublist(0, 32), ...Uint8List(32)],
              content: record.content,
              signature: record.signature,
            ),
          ),
          isTrue,
        );
      },
    );
  });

  group('GarlicBuilder.encryptLayer', () {
    test('fixed: a hop key that is not 32 bytes is refused with an '
        'ArgumentError, through the future', () async {
      final nodeId = pattern(20, 0xc0, 7);
      final plaintext = pattern(77, 0x5a, 3);
      for (final length in [0, 31, 33, 64]) {
        final Future<Uint8List> pending;
        try {
          pending = GarlicBuilder.encryptLayer(
            pattern(length, 9),
            nodeId,
            plaintext,
          );
        } catch (e) {
          fail('hop key of $length bytes: thrown synchronously: $e');
        }
        await expectLater(
          pending,
          throwsA(isA<ArgumentError>()),
          reason: 'hop key of $length bytes',
        );
      }
      // 32 bytes: [12 nonce][32 ephemeral key][4 length][ct + 16 tag].
      final body = await GarlicBuilder.encryptLayer(
        pattern(32, 9),
        nodeId,
        plaintext,
      );
      expect(body, hasLength(12 + 32 + 4 + 77 + 16));
    });
  });
}
