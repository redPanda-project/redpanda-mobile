// Ratchet persistence around a v4 item whose plaintext does not decode
// (T212): `RatchetSession.decrypt` commits the advanced receiving chain (or
// drops the used skipped key) as soon as the AEAD tag verifies, before the
// plaintext is decoded as a `ChannelMessage`. The fetch path must therefore
// publish the ratchet state whenever it handed a v4 item to the session,
// also when decoding then fails.
//
// Drives the real fetch path (`fetchMessages`) against the scripted node of
// `v3_receive_test.dart`.

import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';

import 'package:redpanda_light_client/src/crypto/channel_message.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/ratchet.dart';
import 'package:redpanda_light_client/src/domain/decrypted_message.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';

import '../helpers/wait_for.dart';
import 'v3_receive_test.dart' show Rig, channelId, chat, id, settle;

/// A channel message whose encoding is not a valid protobuf: a
/// length-delimited field 1 announcing five bytes that never follow.
/// Sealed by the partner's ratchet, it authenticates but fails
/// `ChannelMessage.decode` on the receiving side.
class _UndecodableMessage extends ChannelMessage {
  _UndecodableMessage()
    : super(messageId: id(0xEE), timestampMs: 0, content: '');

  @override
  Uint8List encode() => Uint8List.fromList([0x0A, 0x05]);
}

/// Fetches the next scripted batch and lets the state updates it emitted
/// reach the listener (they are delivered asynchronously).
Future<List<DecryptedMessage>> fetch(Rig rig) async {
  final returned = await rig.client.fetchMessages(rig.ownOh);
  await settle();
  return returned;
}

/// The ratchet states the client published so far.
List<String> ratchetStates(Rig rig) => [
  for (final s in rig.states.whereType<RatchetStateUpdate>()) s.stateJson,
];

Map<String, dynamic> decodeState(String json) =>
    jsonDecode(json) as Map<String, dynamic>;

void main() {
  setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
  tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

  test('the plaintext of the test message fails to decode', () {
    expect(
      () => ChannelMessage.decode(_UndecodableMessage().encode()),
      throwsFormatException,
    );
  });

  test('an authenticated v4 item that fails to decode publishes the advanced '
      'receiving chain', () async {
    final rig = await Rig.create();
    rig.batches.add([rig.item(await rig.v4(_UndecodableMessage()))]);

    final returned = await fetch(rig);

    expect(returned, isEmpty);
    final states = ratchetStates(rig);
    expect(
      states,
      hasLength(1),
      reason: 'the session committed counter 0 and must be persisted',
    );
    expect(decodeState(states.single)['nr'], 1);

    // The next message decrypts on the live session and on a session
    // restored from the published state.
    final next = await rig.v4(chat(2, 'after the undecodable item'));
    final restored = RatchetSession.fromJson(states.single);
    expect(
      (await restored.decrypt(next, channelId)).content,
      'after the undecodable item',
    );
    rig.batches.add([rig.item(next)]);
    final second = await fetch(rig);
    expect(second.map((m) => m.body.text), ['after the undecodable item']);
  });

  test('an authenticated v4 item that fails to decode publishes the removal '
      'of its skipped message key', () async {
    final rig = await Rig.create();
    final skipped = await rig.v4(_UndecodableMessage());
    final later = await rig.v4(chat(1, 'later'));

    // The later message first: the key of counter 0 is stored as skipped.
    rig.batches.add([rig.item(later)]);
    final first = await fetch(rig);
    expect(first.map((m) => m.body.text), ['later']);
    // The fetch and the channel-ACK sent for 'later' each publish a state;
    // wait for both, so a late one cannot count as published below.
    await waitFor(
      () => ratchetStates(rig).length >= 2,
      description: 'the states of the fetch and of the channel-ACK',
    );
    expect(decodeState(ratchetStates(rig).last)['skipped'], hasLength(1));
    final publishedBefore = ratchetStates(rig).length;

    // The out-of-order item uses the skipped key, then fails to decode.
    rig.batches.add([rig.item(skipped)]);
    final second = await fetch(rig);

    expect(second, isEmpty);
    expect(
      ratchetStates(rig).length,
      greaterThan(publishedBefore),
      reason: 'the used skipped key was dropped and must be persisted',
    );
    expect(decodeState(ratchetStates(rig).last)['skipped'], isEmpty);
  });

  /// Publishes a known state first (a channel-ACK from the partner, which
  /// sends nothing back), then fetches [tampered] and expects the state
  /// published for it to equal the known one.
  Future<void> expectStateUnchanged(
    Rig rig,
    Future<Uint8List> Function() tampered,
  ) async {
    final ack = ChannelMessage(
      messageId: id(0xA0),
      timestampMs: 0,
      content: '',
      ackMessageId: id(0xA1),
    );
    rig.batches.add([rig.item(await rig.v4(ack))]);
    await fetch(rig);
    await waitFor(
      () => ratchetStates(rig).length == 1,
      description: 'the state after the channel-ACK',
    );
    final before = decodeState(ratchetStates(rig).single);
    expect(before['nr'], 1);

    rig.batches.add([rig.item(await tampered())]);
    final returned = await fetch(rig);

    expect(returned, isEmpty);
    await waitFor(
      () => ratchetStates(rig).length == 2,
      description: 'the state published for the tampered item',
    );
    // Publishing the unchanged session is harmless; it must not have moved.
    expect(decodeState(ratchetStates(rig).last), before);
  }

  test('a v4 item that fails authentication leaves the stored ratchet state '
      'as it is', () async {
    final rig = await Rig.create();
    await expectStateUnchanged(rig, () async {
      final payload = await rig.v4(chat(1, 'tampered'));
      payload[payload.length - 1] ^= 0x01;
      return payload;
    });
  });

  test('a v4 item with a replaced ratchet key in its header that fails '
      'authentication leaves the stored ratchet state as it is', () async {
    final rig = await Rig.create();
    await expectStateUnchanged(rig, () async {
      final payload = await rig.v4(chat(1, 'tampered header'));
      final fresh = await crypto.e2e.dh.generateKeyPair();
      payload.setRange(
        1,
        1 + fresh.publicKey.bytes.length,
        fresh.publicKey.bytes,
      );
      return payload;
    });
  });
}
