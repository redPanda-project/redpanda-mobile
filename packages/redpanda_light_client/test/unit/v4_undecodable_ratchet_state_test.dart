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
import 'package:redpanda_light_client/src/crypto/ratchet.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';

import 'v3_receive_test.dart' show Rig, channelId, chat, id;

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

    final returned = await rig.client.fetchMessages(rig.ownOh);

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
    final second = await rig.client.fetchMessages(rig.ownOh);
    expect(second.map((m) => m.content), ['after the undecodable item']);
  });

  test('an authenticated v4 item that fails to decode publishes the removal '
      'of its skipped message key', () async {
    final rig = await Rig.create();
    final skipped = await rig.v4(_UndecodableMessage());
    final later = await rig.v4(chat(1, 'later'));

    // The later message first: the key of counter 0 is stored as skipped.
    rig.batches.add([rig.item(later)]);
    final first = await rig.client.fetchMessages(rig.ownOh);
    expect(first.map((m) => m.content), ['later']);
    expect(ratchetStates(rig), hasLength(1));
    expect(decodeState(ratchetStates(rig).last)['skipped'], hasLength(1));

    // The out-of-order item uses the skipped key, then fails to decode.
    rig.batches.add([rig.item(skipped)]);
    final second = await rig.client.fetchMessages(rig.ownOh);

    expect(second, isEmpty);
    expect(
      ratchetStates(rig),
      hasLength(2),
      reason: 'the used skipped key was dropped and must be persisted',
    );
    expect(decodeState(ratchetStates(rig).last)['skipped'], isEmpty);
  });

  test('a v4 item that fails authentication leaves the stored ratchet state '
      'as it is', () async {
    final rig = await Rig.create();
    final payload = await rig.v4(chat(1, 'tampered'));
    payload[payload.length - 1] ^= 0x01;
    rig.batches.add([rig.item(payload)]);

    final returned = await rig.client.fetchMessages(rig.ownOh);

    expect(returned, isEmpty);
    for (final json in ratchetStates(rig)) {
      // Publishing the unchanged session is harmless; it must not have moved.
      expect(decodeState(json)['nr'], 0);
      expect(decodeState(json)['skipped'], isEmpty);
    }
  });
}
