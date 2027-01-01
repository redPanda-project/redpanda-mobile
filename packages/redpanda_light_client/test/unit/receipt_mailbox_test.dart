import 'dart:typed_data';

import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/channel_ack.dart';
import 'package:redpanda_light_client/src/crypto/channel_message.dart';
import 'package:redpanda_light_client/src/crypto/message_crypto_v4.dart';
import 'package:redpanda_light_client/src/domain/oh_descriptor.dart';
import 'package:redpanda_light_client/src/generated/client/channel_message.pb.dart'
    as client_pb;

void main() {
  final mailbox = List<int>.filled(20, 5);

  ChannelMessage ack({List<int>? readFrom, int? budget}) => channelAck(
    ackedId: Uint8List.fromList(List.filled(16, 2)),
    readFrom: readFrom ?? mailbox,
    announced: [
      OHDescriptor(
        serverEndpoint: 'node:1',
        handleId: mailbox,
        authPublicKey: Uint8List(32),
      ),
    ],
    budget: budget,
  );

  /// The numbers of the fields set in the encoded [message].
  Set<int> fields(ChannelMessage message) {
    final pb = client_pb.ChannelMessage.fromBuffer(message.encode());
    return {
      for (final field in pb.info_.fieldInfo.values)
        if (pb.hasField(field.tagNumber)) field.tagNumber,
    };
  }

  test('an ACK says the announced mailbox and nothing else of the way', () {
    expect(ack().ackMailbox, mailbox);
    // message id, time, acknowledged id, mailbox: no entry, stations or host
    expect(fields(ack()), {1, 2, 6, 18});
  });

  test('a mailbox which was not announced is not named', () {
    expect(ack(readFrom: List.filled(20, 6)).ackMailbox, isNull);
  });

  test('an ACK which no longer fits goes without the mailbox', () {
    final size = MessageCryptoV4.minPayloadLength + ack().encode().length;
    expect(ack(budget: size).ackMailbox, mailbox);
    expect(ack(budget: size - 1).ackMailbox, isNull);
    expect(fields(ack(budget: size - 1)), {1, 2, 6});
  });
}
