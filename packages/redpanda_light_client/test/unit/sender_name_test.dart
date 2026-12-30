// The name which goes along in a 1:1 chat: never under keys the QR code gives
// away, and taken only from what is accepted.

import 'dart:typed_data';

import 'package:fixnum/fixnum.dart' as fixnum;
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/crypto/channel_message.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/message_crypto_v4.dart';
import 'package:redpanda_light_client/src/crypto/ratchet.dart';
import 'package:redpanda_light_client/src/domain/contact_name_update.dart';
import 'package:redpanda_light_client/src/domain/message_body.dart';
import 'package:redpanda_light_client/src/domain/pairing_received.dart';
import 'package:redpanda_light_client/src/garlic/garlic_builder.dart';
import 'package:redpanda_light_client/src/generated/outbound.pb.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';

import '../helpers/wait_for.dart';
import 't234_group_mailbox_test.dart' show Fixture, groupId;
import 'v3_receive_test.dart';

const myName = 'Mia';

final number = Uint8List(32)..fillRange(0, 32, 5);

ChannelMessage named(
  int seed,
  String name, {
  Uint8List? nonce,
  Uint8List? commit,
}) => ChannelMessage(
  messageId: id(seed),
  timestampMs: 1,
  content: commit == null && nonce == null ? 'hi' : '',
  pairingCommit: commit,
  pairingNonce: nonce,
  senderName: name,
);

/// What somebody knows who has seen the code and nothing else.
Future<RatchetSession> codeHolder() =>
    RatchetSession.create(channelKey: channelKey, isChannelCreator: true);

Future<void> deposited(Rig rig, int count) => waitFor(
  () => rig.depositsToPartner.length >= count,
  description: '$count deposits',
);

/// The contact answers, so the ratchet of the scanner steps.
Future<void> answer(Rig rig) async {
  // the contact answers only what it has read
  if (rig.depositsToPartner.isEmpty) {
    await rig.client.sendPairing(channelId, commit: number);
    await deposited(rig, 1);
  }
  for (final payload in rig.depositsToPartner) {
    await rig.partner.decrypt(payload, channelId);
  }
  rig.batches.add([rig.item(await rig.v4(chat(1, 'hello')))]);
  await rig.client.fetchMessages(rig.ownOh);
  await settle();
  // the channel-ACK of the answer
  for (final payload in rig.depositsToPartner) {
    try {
      await rig.partner.decrypt(payload, channelId);
    } on RatchetException {
      // read above
    }
  }
  rig.depositsToPartner.clear();
  rig.states.clear();
}

void main() {
  setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
  tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

  test('whoever has only the code reads no name', () async {
    final rig = await Rig.create();
    rig.client.setOwnName(myName);

    await rig.client.sendPairing(channelId, commit: number);
    await deposited(rig, 1);
    await rig.client.sendMessage(channelId, MessageBody(text: 'first'));
    await deposited(rig, 2);
    await rig.client.sendPairing(channelId, nonce: number);
    await deposited(rig, 3);

    final holder = await codeHolder();
    for (final payload in rig.depositsToPartner) {
      expect((await holder.decrypt(payload, channelId)).senderName, isNull);
    }

    await answer(rig);
    await rig.client.sendMessage(channelId, MessageBody(text: 'second'));
    await deposited(rig, 1);
    await rig.client.sendPairing(channelId, nonce: number);
    await deposited(rig, 2);

    for (final payload in List.of(rig.depositsToPartner)) {
      await expectLater(
        holder.decrypt(payload, channelId),
        throwsA(anything),
        reason: 'the holder of the code cannot follow',
      );
      await expectLater(
        (await codeHolder()).decrypt(payload, channelId),
        throwsA(anything),
      );
      expect(
        (await rig.partner.decrypt(payload, channelId)).senderName,
        myName,
      );
    }
  });

  test('without a name set, and in a commitment, none goes along', () async {
    final rig = await Rig.create();
    await answer(rig);

    await rig.client.sendMessage(channelId, MessageBody(text: 'unnamed'));
    await deposited(rig, 1);
    rig.client.setOwnName(myName);
    await rig.client.sendPairing(channelId, commit: number);
    await deposited(rig, 2);

    final first = await rig.partner.decrypt(
      rig.depositsToPartner.first,
      channelId,
    );
    expect(first.senderName, isNull);
    final second = await rig.partner.decrypt(
      rig.depositsToPartner.last,
      channelId,
    );
    expect(second.pairingCommit, number);
    expect(second.senderName, isNull);
  });

  test('a new name goes with the next message, and with every one', () async {
    final rig = await Rig.create();
    await answer(rig);

    for (final (index, name) in ['Mia', 'Mia', 'Mo'].indexed) {
      rig.client.setOwnName(name);
      await rig.client.sendMessage(channelId, MessageBody(text: 'n$index'));
      await deposited(rig, index + 1);
      final message = await rig.partner.decrypt(
        rig.depositsToPartner[index],
        channelId,
      );
      expect(message.senderName, name);
    }
  });

  test('every repeat of the number carries the name', () async {
    final rig = await Rig.create();
    await answer(rig);
    rig.client.setOwnName(myName);

    await rig.client.sendPairing(channelId, nonce: number);
    await deposited(rig, 1);
    await rig.client.sendPairing(channelId, nonce: number);
    await deposited(rig, 2);

    // the first is lost
    final message = await rig.partner.decrypt(
      rig.depositsToPartner.last,
      channelId,
    );
    expect(message.senderName, myName);
  });

  test('a message with no room for the name goes without it', () async {
    final rig = await Rig.create();
    await answer(rig);
    rig.client.setOwnName('x' * 100);
    // as much as one cell takes without the name
    final budget = GarlicBuilder.maxPayloadLength(3);
    int lengthOf(String content) =>
        MessageCryptoV4.minPayloadLength +
        ChannelMessage(
          messageId: id(2),
          timestampMs: DateTime.now().millisecondsSinceEpoch,
          content: content,
        ).encode().length;
    var content = 'a' * (budget - 100);
    content += 'a' * (budget - lengthOf(content));

    await rig.client.sendMessage(channelId, MessageBody(text: content));
    await deposited(rig, 1);

    final message = await rig.partner.decrypt(
      rig.depositsToPartner.single,
      channelId,
    );
    expect(message.content, content);
    expect(message.senderName, isNull);

    await rig.client.sendMessage(channelId, MessageBody(text: 'short'));
    await deposited(rig, 2);
    expect(
      (await rig.partner.decrypt(
        rig.depositsToPartner.last,
        channelId,
      )).senderName,
      'x' * 100,
    );
  });

  test('the name of an accepted message and number comes first', () async {
    final rig = await Rig.create();
    await answer(rig);
    rig.batches.add([rig.item(await rig.v4(named(2, 'Ann')))]);
    await rig.client.fetchMessages(rig.ownOh);
    await settle();
    expect(rig.states.whereType<ContactNameUpdate>().single.name, 'Ann');

    rig.states.clear();
    rig.batches.add([rig.item(await rig.v4(named(3, 'Bea', nonce: number)))]);
    await rig.client.fetchMessages(rig.ownOh);
    await settle();

    final order = [
      for (final s in rig.states)
        if (s is ContactNameUpdate || s is PairingReceived) s.runtimeType,
    ];
    expect(order, [ContactNameUpdate, PairingReceived]);
  });

  test('a name of what is dropped, too long or empty is ignored', () async {
    final rig = await Rig.create();
    rig.batches.add([
      // a number of the opening chain, and a commitment
      rig.item(await rig.v4(named(2, 'Ann', nonce: number))),
      rig.item(await rig.v4(named(3, 'Ann', commit: number))),
      rig.item(await rig.v4(named(4, 'é' * 65))),
      rig.item(await rig.v4(named(5, ''))),
    ]);

    await rig.client.fetchMessages(rig.ownOh);
    await settle();

    expect(rig.states.whereType<ContactNameUpdate>(), isEmpty);
  });

  test('a name counts from the first answer on', () async {
    final rig = await Rig.create();
    rig.batches.add([rig.item(await rig.v4(named(2, 'Ann')))]);
    final early = await rig.client.fetchMessages(rig.ownOh);
    await settle();
    expect(early.map((m) => m.body.text), ['hi']);
    expect(rig.states.whereType<ContactNameUpdate>(), isEmpty);

    await answer(rig);
    rig.batches.add([rig.item(await rig.v4(named(3, 'Bea')))]);
    await rig.client.fetchMessages(rig.ownOh);
    await settle();
    expect(rig.states.whereType<ContactNameUpdate>().single.name, 'Bea');
  });

  test('a chat older than the comparison of words takes names', () async {
    final old = await RatchetSession.create(
      channelKey: channelKey,
      isChannelCreator: false,
      pairable: false,
    );
    final rig = await Rig.create(ratchetState: old.toStored());
    rig.batches.add([rig.item(await rig.v4(named(2, 'Ann')))]);
    await rig.client.fetchMessages(rig.ownOh);
    await settle();
    expect(rig.states.whereType<ContactNameUpdate>().single.name, 'Ann');
  });

  test('a name in a group message is ignored', () async {
    final f = await Fixture.start(asAdmin: false);
    final updates = <ContactNameUpdate>[];
    f.client.stateUpdates.listen((u) {
      if (u is ContactNameUpdate) updates.add(u);
    });
    final payload = await (await f.peerSession()).encrypt(
      ChannelMessage(
        messageId: crypto.random.bytes(16),
        timestampMs: 1,
        content: 'to all',
        senderName: 'Ann',
      ).encode(),
      myMemberIdHex: f.admin.id,
      mySignSeed: f.admin.sign.privateKey.bytes,
    );

    final into = f.client.registeredOutboundHandles.lastWhere(
      (oh) => oh.channelId == groupId,
    );
    final node = f.net.nodes.firstWhere(
      (n) => n.endpoint == into.serverEndpoint,
    );
    node.mailbox.add(MailItem(payload: payload, receivedAtMs: fixnum.Int64(1)));
    final returned = await f.client.fetchMessages(into);
    await settle();

    expect(returned.map((m) => m.body.text), ['to all']);
    expect(updates, isEmpty);
  });
}
