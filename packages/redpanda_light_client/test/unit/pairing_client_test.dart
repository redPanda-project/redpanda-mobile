// The messages of the comparison of words through the client: the fetch path
// of the scripted node of `v3_receive_test.dart` (the client is the scanner,
// the partner the creator), sending, and the unreadable ratchet state.

import 'dart:typed_data';

import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/isolate_client.dart';
import 'package:redpanda_light_client/src/crypto/channel_message.dart';
import 'package:redpanda_light_client/src/crypto/ratchet.dart';
import 'package:redpanda_light_client/src/domain/pairing_received.dart';
import 'package:redpanda_light_client/src/domain/send_exceptions.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';

import '../helpers/wait_for.dart';
import 'v3_receive_test.dart';

ChannelMessage pairingMessage({List<int>? commit, List<int>? nonce}) =>
    ChannelMessage(
      messageId: id(7),
      timestampMs: 1,
      content: '',
      pairingCommit: commit == null ? null : Uint8List.fromList(commit),
      pairingNonce: nonce == null ? null : Uint8List.fromList(nonce),
    );

final value = List<int>.filled(32, 5);

List<PairingReceived> received(Rig rig) =>
    rig.states.whereType<PairingReceived>().toList();

Future<void> deposited(Rig rig, int count) => waitFor(
  () => rig.depositsToPartner.length >= count,
  description: '$count deposits',
);

void main() {
  setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
  tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

  test(
    'a sent commitment reaches the contact, not as a chat message',
    () async {
      final rig = await Rig.create();

      await rig.client.sendPairing(channelId, commit: value);
      await deposited(rig, 1);

      final message = await rig.partner.decrypt(
        rig.depositsToPartner.single,
        channelId,
      );
      expect(message.pairingCommit, value);
      expect(message.content, isEmpty);
      final stored = rig.states.whereType<RatchetStateUpdate>().last.stateJson;
      expect(stored, contains('"pairing"'));
    },
  );

  test('a number is reported after the ratchet state which binds it, and '
      'neither shown nor acknowledged', () async {
    final rig = await Rig.create();
    // the partner steps before it sends its number
    await rig.client.sendPairing(channelId, commit: value);
    await deposited(rig, 1);
    await rig.partner.decrypt(rig.depositsToPartner.single, channelId);
    rig.states.clear();
    rig.batches.add([rig.item(await rig.v4(pairingMessage(nonce: value)))]);

    final returned = await rig.client.fetchMessages(rig.ownOh);
    await settle();

    expect(returned, isEmpty);
    expect(received(rig).single.nonce, value);
    expect(received(rig).single.commit, isNull);
    final kinds = rig.states
        .where((s) => s is PairingReceived || s is RatchetStateUpdate)
        .toList();
    expect(kinds.first, isA<RatchetStateUpdate>());
    expect(
      RatchetSession.bindingOf((kinds.first as RatchetStateUpdate).stateJson),
      RatchetSession.bindingOf(rig.partner.toStored()),
    );
    expect(rig.depositsToPartner, hasLength(1), reason: 'no channel-ACK');
  });

  test(
    'a number of the opening chain and a malformed message are dropped',
    () async {
      final rig = await Rig.create();
      rig.batches.add([
        // the creator has heard nothing yet: the chain the QR code gives away
        rig.item(await rig.v4(pairingMessage(nonce: value))),
        rig.item(await rig.v4(pairingMessage(commit: value.sublist(1)))),
        rig.item(await rig.v4(pairingMessage(commit: value, nonce: value))),
      ]);

      final returned = await rig.client.fetchMessages(rig.ownOh);
      await settle();

      expect(returned, isEmpty);
      expect(received(rig), isEmpty);
      expect(rig.depositsToPartner, isEmpty);
      expect(rig.states.whereType<RatchetStateUpdate>(), isNotEmpty);
    },
  );

  test('a send which cannot go out takes no ratchet step', () async {
    final rig = await Rig.create();

    await expectLater(
      rig.client.sendPairing('unknown', commit: value),
      throwsA(
        isA<PairingSendException>().having((e) => e.encrypted, 'sent', false),
      ),
    );
    await expectLater(
      rig.client.sendPairing(channelId, commit: value.sublist(1)),
      throwsArgumentError,
    );
    expect(rig.states.whereType<RatchetStateUpdate>(), isEmpty);
  });

  test(
    'a send of a channel removed meanwhile neither stores nor deposits',
    () async {
      final rig = await Rig.create();

      final sending = expectLater(
        rig.client.sendPairing(channelId, commit: value),
        throwsA(isA<PairingSendException>()),
      );
      await rig.client.removeChannel(channelId);
      await sending;
      await settle();

      expect(rig.states.whereType<RatchetStateUpdate>(), isEmpty);
      expect(rig.depositsToPartner, isEmpty);
    },
  );

  test('a failed send keeps its type across the isolate', () async {
    // never connected: nothing is dialled
    final client = RedPandaIsolateClient(seeds: const []);
    addTearDown(client.dispose);

    await expectLater(
      client.sendPairing('unknown', nonce: value),
      throwsA(
        isA<PairingSendException>()
            .having((e) => e.channelId, 'channel', 'unknown')
            .having((e) => e.encrypted, 'encrypted', false),
      ),
    );
  });

  test(
    'an unreadable stored ratchet does not start again from the QR code',
    () async {
      final rig = await Rig.create();
      const other = 'broken';
      rig.client.addChannelKeys(
        other,
        channelKey,
        counterpartOhId: counterpartOhId,
        isChannelCreator: false,
        ratchetState: 'garbage',
      );

      await rig.client.sendPairing(other, commit: value);
      await deposited(rig, 1);

      final creator = await RatchetSession.create(
        channelKey: channelKey,
        isChannelCreator: true,
      );
      await expectLater(
        creator.decrypt(rig.depositsToPartner.single, other),
        throwsA(anything),
      );
      expect(
        rig.states.whereType<RatchetStateUpdate>().last.stateJson,
        isNot(contains('"pairing"')),
      );
    },
  );
}
