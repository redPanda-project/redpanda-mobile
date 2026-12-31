// Quotes and reactions: on the wire, and through the client in a 1:1 chat and
// in a group.

import 'dart:convert';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart';
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/crypto/channel_message.dart';
import 'package:redpanda_light_client/src/crypto/group_crypto.dart';
import 'package:redpanda_light_client/src/domain/message_body.dart';
import 'package:redpanda_light_client/src/domain/reaction.dart';
import 'package:redpanda_light_client/src/generated/client/channel_message.pb.dart'
    as client_pb;
import 'package:redpanda_light_client/src/generated/outbound.pb.dart'
    show MailItem;
import 'package:redpanda_light_client/src/network/active_peer.dart';

import '../helpers/wait_for.dart';
import 'picture_carry_test.dart' show picture;
import 't234_group_mailbox_test.dart' show Fixture, groupId;
import 'v3_receive_test.dart';

final quoted = '0a' * 16;
final heart = Reaction(target: 'b7' * 16, kind: ReactionKind.heart);

ChannelMessage wire(client_pb.ChannelMessage pb) =>
    ChannelMessage.decode(pb.writeToBuffer());

void main() {
  setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
  tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

  group('wire', () {
    test('the order of the kinds is stored: only append', () {
      expect(ReactionKind.values.map((k) => k.name), [
        'none',
        'thumbsUp',
        'heart',
        'laugh',
        'surprised',
        'sad',
        'thanks',
      ]);
    });

    ChannelMessage both(Reaction? reaction, Uint8List? replyTo) =>
        ChannelMessage.decode(
          ChannelMessage(
            messageId: id(1),
            timestampMs: 1,
            content: 'x',
            replyTo: replyTo,
            reaction: reaction,
          ).encode(),
        );

    test('a quote and every reaction travel', () {
      expect(both(null, id(10)).replyTo, id(10));
      expect(both(null, id(10)).reaction, isNull);
      for (final kind in ReactionKind.values) {
        final sent = Reaction(target: 'b7' * 16, kind: kind);
        expect(both(sent, null).reaction, sent);
      }
    });

    test('a quote of another length is none', () {
      for (final length in [1, 15, 17]) {
        expect(both(null, Uint8List(length)).replyTo, isNull);
        final read = wire(
          client_pb.ChannelMessage(content: 'x', replyTo: Uint8List(length)),
        );
        expect((read.content, read.replyTo), ('x', null));
      }
    });

    test('a reaction which says nothing known stays one', () {
      for (final bad in [
        client_pb.Reaction(),
        client_pb.Reaction(target: id(1)),
        client_pb.Reaction(kind: client_pb.Reaction_Kind.HEART),
        client_pb.Reaction(
          target: Uint8List(15),
          kind: client_pb.Reaction_Kind.HEART,
        ),
        // a kind of a later version
        client_pb.Reaction.fromBuffer([
          ...client_pb.Reaction(target: id(1)).writeToBuffer(),
          0x10,
          99,
        ]),
      ]) {
        final read = wire(client_pb.ChannelMessage(reaction: bad)).reaction;
        expect(read, const Reaction.unusable(), reason: '$bad');
        expect(both(read, null).reaction, const Reaction.unusable());
      }
    });
  });

  group('1:1', () {
    Future<ChannelMessage> sent(Rig rig, MessageBody body) async {
      final before = rig.depositsToPartner.length;
      await rig.client.sendMessage(channelId, body);
      await waitFor(() => rig.depositsToPartner.length > before);
      return rig.partner.decrypt(rig.depositsToPartner.last, channelId);
    }

    test('sends a quote, and a reaction without anything else', () async {
      final rig = await Rig.create();
      final reply = await sent(rig, MessageBody(text: 'yes', replyTo: quoted));
      expect(reply.content, 'yes');
      expect(reply.replyTo, id(10));

      final reaction = await sent(
        rig,
        MessageBody(
          text: 'ignored',
          picture: picture(),
          replyTo: quoted,
          reaction: heart,
        ),
      );
      expect(reaction.reaction, heart);
      expect(
        (reaction.content, reaction.picture, reaction.replyTo),
        ('', null, null),
      );
    });

    test('the longest caption still fits with a quote', () async {
      final rig = await Rig.create();
      // the bound of the app (PictureService.maxCaptionBytes)
      final caption = 'a' * 900;
      final got = await sent(
        rig,
        MessageBody(text: caption, picture: picture(), replyTo: quoted),
      );
      expect(got.content, caption);
      expect(got.replyTo, id(10));
      expect(got.picture, picture());
    });

    test('hands up both, and confirms an unusable reaction', () async {
      final rig = await Rig.create();
      ChannelMessage message(
        int seed, {
        Uint8List? replyTo,
        Reaction? reaction,
      }) => ChannelMessage(
        messageId: id(seed),
        timestampMs: 1,
        content: 'hi',
        replyTo: replyTo,
        reaction: reaction,
      );
      rig.batches.add([
        rig.item(await rig.v4(message(1, replyTo: id(10)))),
        rig.item(await rig.v4(message(2, replyTo: id(10), reaction: heart))),
        rig.item(await rig.v4(message(3, reaction: const Reaction.unusable()))),
      ]);

      final got = await rig.client.fetchMessages(rig.ownOh);
      await waitFor(() => rig.depositsToPartner.length == 3);

      expect(got.map((m) => m.body), [
        MessageBody(text: 'hi', replyTo: quoted),
        MessageBody(text: '', reaction: heart),
        const MessageBody(text: '', reaction: Reaction.unusable()),
      ]);
      expect(await rig.ackedIds(), ['01' * 16, '02' * 16, '03' * 16]);
    });
  });

  group('group', () {
    test('sends and hands up a quote and a reaction', () async {
      final f = await Fixture.start(asAdmin: false);
      final peer = await f.peerSession();
      await f.client.sendMessage(
        groupId,
        MessageBody(text: 'yes', replyTo: quoted),
      );
      await f.client.sendMessage(
        groupId,
        MessageBody(text: 'ignored', reaction: heart),
      );
      final mine = <ChannelMessage>[];
      final seen = <String>{};
      for (final deposit in await f.deposits(
        GroupCryptoSession.versionGroupMessage,
        atLeast: 4,
      )) {
        // one for each of the two other members
        if (!seen.add(base64Encode(deposit.payload))) continue;
        final opened = await peer.decrypt(deposit.payload);
        mine.add(ChannelMessage.decode(opened.plaintext));
      }
      expect(mine.map((m) => (m.content, m.reaction)), [
        ('yes', null),
        ('', heart),
      ]);
      expect(mine.map((m) => m.replyTo), [id(10), null]);

      final other = await f.peerSession();
      final into = f.client.registeredOutboundHandles.lastWhere(
        (oh) => oh.channelId == groupId,
      );
      final mailbox = f.net.nodes
          .firstWhere((n) => n.endpoint == into.serverEndpoint)
          .mailbox;
      for (final message in [
        ChannelMessage(
          messageId: id(1),
          timestampMs: 1,
          content: 'hi',
          replyTo: id(10),
        ),
        ChannelMessage(
          messageId: id(2),
          timestampMs: 1,
          content: 'ignored',
          replyTo: id(10),
          reaction: heart,
        ),
        ChannelMessage(
          messageId: id(3),
          timestampMs: 1,
          content: '',
          reaction: const Reaction.unusable(),
        ),
      ]) {
        mailbox.add(
          MailItem(
            payload: await other.encrypt(
              message.encode(),
              myMemberIdHex: f.carol.id,
              mySignSeed: f.carol.sign.privateKey.bytes,
            ),
            receivedAtMs: Int64(1),
          ),
        );
      }
      final before = (await f.deposits(
        GroupCryptoSession.versionGroupMessage,
        atLeast: 4,
      )).length;
      final got = await f.client.fetchMessages(into);
      expect(got.map((m) => m.body), [
        MessageBody(text: 'hi', replyTo: quoted),
        MessageBody(text: '', reaction: heart),
        const MessageBody(text: '', reaction: Reaction.unusable()),
      ]);
      // each of the three is confirmed to the two other members
      final acked = <String>{};
      final sent = <String>{};
      for (final deposit in (await f.deposits(
        GroupCryptoSession.versionGroupMessage,
        atLeast: before + 6,
      )).skip(before)) {
        if (!sent.add(base64Encode(deposit.payload))) continue;
        final opened = await peer.decrypt(deposit.payload);
        final ack = ChannelMessage.decode(opened.plaintext).ackMessageId;
        if (ack != null) acked.add(ack.map((b) => '$b').join(','));
      }
      expect(acked, {
        for (final n in [1, 2, 3]) id(n).join(','),
      });
    });
  });
}
