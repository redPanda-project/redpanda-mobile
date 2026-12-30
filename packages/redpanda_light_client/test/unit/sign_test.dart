// Signs: the value, and the way through the client on the scripted node of
// `v3_receive_test.dart`.

import 'package:test/test.dart';

import 'package:redpanda_light_client/src/crypto/channel_message.dart';
import 'package:redpanda_light_client/src/crypto/ratchet.dart';
import 'package:redpanda_light_client/src/domain/decrypted_message.dart';
import 'package:redpanda_light_client/src/domain/routing_ack.dart';
import 'package:redpanda_light_client/src/domain/send_exceptions.dart';
import 'package:redpanda_light_client/src/domain/sign.dart';
import 'package:redpanda_light_client/src/domain/sign_received.dart';
import 'package:redpanda_light_client/src/generated/client/channel_message.pb.dart'
    as client_pb;
import 'package:redpanda_light_client/src/network/active_peer.dart';

import '../helpers/wait_for.dart';
import 'v3_receive_test.dart';

Sign full() => Sign(
  presence: SignPresence.here,
  ask: true,
  lastSeen: id(1),
  read: [for (var i = 0; i < Sign.maxRead; i++) id(i)],
);

ChannelMessage message(Sign sign) => ChannelMessage(
  messageId: id(9),
  timestampMs: 1,
  content: '',
  ackMessageId: id(9),
  sign: sign,
);

Matcher notSent({required bool encrypted}) => throwsA(
  isA<SignSendException>().having((e) => e.encrypted, 'encrypted', encrypted),
);

void main() {
  setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
  tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

  test('every sign is equally long', () {
    final signs = [
      const Sign(),
      full(),
      for (var n = 0; n <= Sign.maxRead; n++)
        for (final ask in [false, true])
          Sign(ask: ask, read: [for (var i = 0; i < n; i++) id(i)]),
      Sign(presence: SignPresence.gone, lastSeen: id(2)),
    ];
    expect(
      {for (final sign in signs) sign.toProto().writeToBuffer().length},
      {Sign.encodedLength},
    );
  });

  test('a sign comes back as it was', () {
    final back = ChannelMessage.decode(message(full()).encode());

    expect(back.isSign, isTrue);
    expect(back.ackMessageId, id(9), reason: 'its own id');
    expect(back.sign!.presence, SignPresence.here);
    expect(back.sign!.ask, isTrue);
    expect(back.sign!.lastSeen, id(1));
    expect(back.sign!.read, full().read);
  });

  test('what does not fit the limits is dropped, never thrown', () {
    final pb = client_pb.Sign(
      lastSeen: [1, 2, 3],
      read: [
        [1],
        for (var i = 0; i < Sign.maxRead + 3; i++) id(i),
        List.filled(17, 1),
      ],
    )..mergeFromBuffer([0x08, 0x07]); // a presence of a later version

    final sign = Sign.fromProto(pb);

    expect(sign.presence, SignPresence.unspecified);
    expect(sign.lastSeen, isNull);
    expect(sign.read, [for (var i = 0; i < Sign.maxRead; i++) id(i)]);
  });

  test('a sign reaches the contact and asks for no routing ACK', () async {
    final rig = await Rig.create();

    final sent = await rig.client.sendSign(
      channelId,
      full(),
      otherMailbox: true,
    );
    await waitFor(
      () => rig.depositsToPartner.isNotEmpty,
      description: 'the deposit',
    );

    final got = await rig.partner.decrypt(
      rig.depositsToPartner.single,
      channelId,
    );
    expect(got.sign!.ask, isTrue);
    expect(got.replyPath, isNull);
    expect(got.ackMessageId, got.messageId);
    expect(
      got.messageId.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
      sent,
    );
    expect(rig.states.whereType<RatchetStateUpdate>(), hasLength(1));
  });

  test('a fetched sign is no message and is not acknowledged', () async {
    final rig = await Rig.create();
    await rig.client.sendSign(channelId, const Sign(), otherMailbox: false);
    await waitFor(
      () => rig.depositsToPartner.isNotEmpty,
      description: 'the deposit',
    );
    await rig.partner.decrypt(rig.depositsToPartner.single, channelId);
    rig.states.clear();
    rig.batches.add([rig.item(await rig.v4(message(full())))]);

    final returned = await rig.client.fetchMessages(rig.ownOh);
    await settle();

    expect(returned, isEmpty);
    expect(rig.states.whereType<SignReceived>().single.sign.ask, isTrue);
    expect(rig.states.whereType<ChannelAckUpdate>(), isEmpty);
    expect(rig.states.whereType<DecryptedMessage>(), isEmpty);
    expect(rig.depositsToPartner, hasLength(1), reason: 'no channel-ACK');
  });

  test('nothing is encrypted for a sign which cannot go or is late', () async {
    final rig = await Rig.create();

    await expectLater(
      rig.client.sendSign('unknown', const Sign(), otherMailbox: false),
      notSent(encrypted: false),
    );
    await expectLater(
      rig.client.sendSign(
        channelId,
        const Sign(),
        otherMailbox: false,
        deadline: DateTime.now().subtract(const Duration(seconds: 1)),
      ),
      notSent(encrypted: false),
    );
    await rig.client.removeChannel(channelId);
    await expectLater(
      rig.client.sendSign(channelId, const Sign(), otherMailbox: false),
      notSent(encrypted: false),
    );
    expect(rig.states.whereType<RatchetStateUpdate>(), isEmpty);
    expect(rig.depositsToPartner, isEmpty);
  });
}
