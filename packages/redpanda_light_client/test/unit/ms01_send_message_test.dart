import 'package:redpanda_light_client/src/crypto/ratchet.dart';
import 'package:redpanda_light_client/src/domain/message_body.dart';
import 'package:redpanda_light_client/src/domain/send_exceptions.dart';
import 'dart:typed_data';

import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/channel_message.dart';
import 'package:redpanda_light_client/src/crypto/message_crypto_v3.dart';
import 'package:redpanda_light_client/src/domain/channel.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';

void main() {
  group('MS01 AK1 / MS02: sendMessage() reports delivery failures', () {
    late RedPandaLightClient client;

    setUp(() async {
      final keys = await KeyPair.generate();
      client = RedPandaLightClient(
        selfNodeId: NodeId.fromPublicKey(keys),
        selfKeys: keys,
        seeds: [],
      );
    });

    tearDown(() async {
      await client.disconnect();
    });

    test('sendMessage without channel keys throws StateError', () async {
      final channel = await Channel.generate('Test');

      // MS02: failures must surface so the retry queue can re-send later.
      expect(
        () => client.sendMessage(
          channel.id,
          const MessageBody(text: 'Hello World'),
        ),
        throwsA(
          isA<GroupNotRegisteredException>().having(
            (e) => e.message,
            'message',
            contains('no encryption keys'),
          ),
        ),
      );
    });

    test(
      'sendMessage with keys but no connected peer throws StateError',
      () async {
        final channel = await Channel.generate('Test');
        client.addChannelKeys(
          channel.id,
          channel.encryptionKey,
          isChannelCreator: true,
        );

        expect(
          () =>
              client.sendMessage(channel.id, const MessageBody(text: 'Hello')),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('no active peer'),
            ),
          ),
        );
      },
    );

    test('without a peer nothing is encrypted', () async {
      final channel = await Channel.generate('Test');
      client.addChannelKeys(
        channel.id,
        channel.encryptionKey,
        counterpartOhId: List.filled(20, 1),
        isChannelCreator: true,
      );
      final moved = <Object>[];
      final sub = client.stateUpdates.listen(moved.add);
      addTearDown(sub.cancel);

      await expectLater(
        client.sendMessage(channel.id, const MessageBody(text: 'Hello')),
        throwsStateError,
      );
      await Future<void>.delayed(Duration.zero);

      expect(moved.whereType<RatchetStateUpdate>(), isEmpty);
    });
  });

  group('MS03 message-format-v3: encrypt → decrypt roundtrip', () {
    test('roundtrip via MessageCryptoV3 recovers content and id', () async {
      final channel = await Channel.generate('Test');
      final encKey = channel.encryptionKey;

      final msg = ChannelMessage(
        messageId: Uint8List.fromList(List<int>.generate(16, (i) => i)),
        timestampMs: DateTime.now().millisecondsSinceEpoch,
        content: 'Hello, Bob! This is a secret message. 🎉 Ünïcödé',
      );

      final payload = await MessageCryptoV3.encrypt(msg, encKey, channel.id);
      expect(payload[0], equals(MessageCryptoV3.version));

      final decoded = await MessageCryptoV3.decrypt(
        payload,
        encKey,
        channel.id,
      );
      expect(decoded.content, equals(msg.content));
      expect(decoded.messageId, equals(msg.messageId));
      expect(decoded.timestampMs, equals(msg.timestampMs));
    });

    test('tampered payload is rejected', () async {
      final encKey = Uint8List.fromList(List.generate(32, (i) => i));
      final msg = ChannelMessage(
        messageId: Uint8List(16),
        timestampMs: 1,
        content: 'Secret',
      );
      final payload = await MessageCryptoV3.encrypt(msg, encKey, 'chan');
      payload[1 + 12 + 1] ^= 0xFF; // flip a ciphertext byte
      expect(
        () => MessageCryptoV3.decrypt(payload, encKey, 'chan'),
        throwsA(isA<AeadAuthenticationException>()),
      );
    });

    test('empty content roundtrips', () async {
      final encKey = Uint8List.fromList(List.generate(32, (i) => i));
      final msg = ChannelMessage(
        messageId: Uint8List(16),
        timestampMs: 1,
        content: '',
      );
      final decoded = await MessageCryptoV3.decrypt(
        await MessageCryptoV3.encrypt(msg, encKey, 'chan'),
        encKey,
        'chan',
      );
      expect(decoded.content, equals(''));
    });
  });
}
