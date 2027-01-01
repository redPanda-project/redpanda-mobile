import 'dart:typed_data';

import 'package:hex/hex.dart';

import 'package:redpanda_light_client/src/crypto/channel_message.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/message_crypto_v4.dart';
import 'package:redpanda_light_client/src/domain/oh_descriptor.dart';
import 'package:redpanda_light_client/src/domain/routing_ack.dart';

/// The confirmation of the message [ackedId] of a 1:1 chat.
///
/// It names [readFrom], the own mailbox the message was read from, only if
/// that is one of the mailboxes [announced] to the contact, and only if the
/// payload then still fits into [budget] bytes.
ChannelMessage channelAck({
  required Uint8List ackedId,
  required List<int> readFrom,
  required Iterable<OHDescriptor> announced,
  int? budget,
}) {
  final messageId = crypto.random.bytes(16);
  final timestampMs = DateTime.now().millisecondsSinceEpoch;
  ChannelMessage ack(Uint8List? mailbox) => ChannelMessage(
    messageId: messageId,
    timestampMs: timestampMs,
    content: '',
    ackMessageId: ackedId,
    ackMailbox: mailbox,
  );
  final id = Uint8List.fromList(readFrom);
  final told = announced.any(
    (d) =>
        d.handleId.length == id.length &&
        Iterable<int>.generate(id.length).every((i) => d.handleId[i] == id[i]),
  );
  if (!told) return ack(null);
  final named = ack(id);
  final size = MessageCryptoV4.minPayloadLength + named.encode().length;
  return budget != null && size > budget ? ack(null) : named;
}

/// What the confirmation [ack] of a 1:1 contact says to the app.
ChannelAckUpdate receivedAck(String channelId, ChannelMessage ack) {
  final mailbox = ack.ackMailbox;
  return ChannelAckUpdate(
    channelId: channelId,
    messageIdHex: HEX.encode(ack.ackMessageId!),
    mailboxIdHex: mailbox == null ? null : HEX.encode(mailbox),
    timestampMs: ack.timestampMs,
  );
}
