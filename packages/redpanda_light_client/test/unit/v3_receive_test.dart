// Receive handling of channel envelopes by version (T200): a 1:1 mailbox
// accepts the static-key v3 envelope only for a pending loopback self-test;
// every other channel item must be a v4 (ratchet) envelope.
//
// Drives the real fetch path (`fetchMessages`) of [RedPandaLightClient]
// against the scripted node of the T20 loopback suite. The loopback round
// trip itself (a v3 deposit with a pending message id completes the test and
// never surfaces) is pinned by `test/unit/t20_loopback_test.dart`
// ("T20 runLoopbackTest round trip: deposit comes back via fetch, never
// surfaces as a chat message").

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart' as fixnum;
import 'package:hex/hex.dart';
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/channel_ack.dart';
import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/generated/client/channel_message.pb.dart'
    as client_pb;
import 'package:redpanda_light_client/src/crypto/channel_message.dart';
import 'package:redpanda_light_client/src/crypto/group_control.dart';
import 'package:redpanda_light_client/src/crypto/message_crypto_v3.dart';
import 'package:redpanda_light_client/src/crypto/oh_keypair.dart';
import 'package:redpanda_light_client/src/crypto/ratchet.dart';
import 'package:redpanda_light_client/src/domain/counterpart_oh_update.dart';
import 'package:redpanda_light_client/src/domain/decrypted_message.dart';
import 'package:redpanda_light_client/src/domain/garlic_session_update.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';
import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/domain/oh_descriptor.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:redpanda_light_client/src/domain/routing_ack.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';
import 'package:redpanda_light_client/src/domain/reverse_garlic_block.dart';
import 'package:redpanda_light_client/src/garlic/garlic_builder.dart';
import 'package:redpanda_light_client/src/generated/outbound.pb.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';

import '../helpers/derived_registration.dart';
import '../helpers/garlic_test_utils.dart';
import '../helpers/scripted_socket.dart';
import '../helpers/wait_for.dart';
import 't20_loopback_test.dart' show connectedClient;

const channelId = 'chan';
final channelKey = List<int>.generate(32, (i) => i);
final counterpartOhId = Uint8List.fromList(
  List<int>.generate(20, (i) => 100 + i),
);
const tagHex = 'a0a1a2a3a4a5a6a7a8a9aaabacadaeaf';

Uint8List id(int seed) => Uint8List.fromList(List<int>.filled(16, seed));

ChannelMessage chat(int seed, String content, {Uint8List? replyPath}) =>
    ChannelMessage(
      messageId: id(seed),
      timestampMs: DateTime.now().millisecondsSinceEpoch,
      content: content,
      replyPath: replyPath,
    );

/// The receiving side (not the channel creator) of channel [channelId] with
/// a known counterpart mailbox, wired to the scripted node. The own mailbox
/// is fetched explicitly — it is not restored, so no poll loop competes for
/// the scripted fetch responses.
class Rig {
  final RedPandaLightClient client;
  final ScriptedSocket socket;
  final List<TestHop> relays;
  final OHRegistration ownOh;

  /// The counterpart (channel creator) side of the ratchet.
  final RatchetSession partner;

  /// One entry per scripted fetch response, consumed in order; an empty
  /// mailbox once exhausted.
  final batches = <List<MailItem>>[];
  final fetchRequests = <FetchRequest>[];
  final ackFetchRequests = <AckFetchRequest>[];

  /// Garlic deposits the client made into the counterpart mailbox.
  final depositsToPartner = <Uint8List>[];
  final List<StateUpdate> states;
  var _cursor = 0;

  Rig._(
    this.client,
    this.socket,
    this.relays,
    this.ownOh,
    this.partner,
    this.states,
  ) {
    socket.onCommandFrame = _handle;
  }

  static Future<Rig> create({
    Map<String, int>? sessionTags,
    String? pendingRgbHex,
    // What a restarted app hands back, with the partner going on.
    String? ratchetState,
    RatchetSession? partner,
  }) async {
    final (client, socket, relays) = await connectedClient();
    addTearDown(client.disconnect);
    final states = <StateUpdate>[];
    final sub = client.stateUpdates.listen(states.add);
    addTearDown(sub.cancel);
    client.addChannelKeys(
      channelId,
      channelKey,
      counterpartOhId: counterpartOhId,
      isChannelCreator: false,
      sessionTags: sessionTags,
      pendingRgbHex: pendingRgbHex,
      ratchetState: ratchetState,
    );
    final ownOh = OHRegistration(
      ohId: List<int>.generate(20, (i) => 60 + i),
      keypair: await OHKeypair.generate(),
      expiresAtMs: DateTime.now()
          .add(const Duration(days: 7))
          .millisecondsSinceEpoch,
      channelId: channelId,
    );
    final other =
        partner ??
        await RatchetSession.create(
          channelKey: channelKey,
          isChannelCreator: true,
        );
    return Rig._(client, socket, relays, ownOh, other, states);
  }

  void _handle(int command, Uint8List payload) {
    if (command == 152) {
      fetchRequests.add(FetchRequest.fromBuffer(payload));
      final items = batches.isEmpty ? <MailItem>[] : batches.removeAt(0);
      _cursor += items.length;
      socket.replyCommand(
        153,
        (FetchResponse()
              ..status = Status.OK
              ..nextCursor = fixnum.Int64(_cursor)
              ..items.addAll(items))
            .writeToBuffer(),
      );
    } else if (command == 156) {
      ackFetchRequests.add(AckFetchRequest.fromBuffer(payload));
      socket.replyCommand(
        157,
        (AckFetchResponse()..status = Status.OK).writeToBuffer(),
      );
    } else if (command == 142) {
      unawaited(() async {
        final deposit = await peelGarlicDeposit(payload, relays);
        if (deposit != null && _same(deposit.ohId, counterpartOhId)) {
          depositsToPartner.add(deposit.payload);
        }
      }());
    }
  }

  MailItem item(List<int> payload, {String? sessionTagHex}) => MailItem(
    payload: payload,
    receivedAtMs: fixnum.Int64(DateTime.now().millisecondsSinceEpoch),
    sessionTag: sessionTagHex == null ? null : HEX.decode(sessionTagHex),
  );

  Future<Uint8List> v3(ChannelMessage message) =>
      MessageCryptoV3.encrypt(message, channelKey, channelId);

  Future<Uint8List> v4(ChannelMessage message) =>
      partner.encrypt(message, channelId);

  /// The message ids the client channel-ACKed back to the partner.
  Future<List<String>> ackedIds() async {
    final ids = <String>[];
    for (final payload in List.of(depositsToPartner)) {
      final message = await partner.decrypt(payload, channelId);
      if (message.isChannelAck) ids.add(HEX.encode(message.ackMessageId!));
    }
    return ids;
  }

  /// Everything a fetch changed beyond the mailbox cursor: surfaced
  /// messages, emitted channel state and deposits sent back to the partner.
  List<String> effects(List<DecryptedMessage> returned) => [
    for (final m in returned) 'message surfaced: "${m.body.text}" (${m.id})',
    for (final s in states)
      if (s is ChannelAckUpdate)
        'ChannelAckUpdate for ${s.messageIdHex}'
      else if (s is CounterpartOhUpdate)
        'CounterpartOhUpdate to '
            '${s.descriptors.map((d) => d.serverEndpoint).toList()}'
      else if (s is GroupHandshakeEvent)
        'GroupHandshakeEvent for group ${s.groupIdHex}'
      else if (s is RatchetStateUpdate)
        'RatchetStateUpdate'
      else if (s is GarlicSessionUpdate)
        'GarlicSessionUpdate (tags ${s.sessionTags.keys.toList()}, '
            'reply path ${s.pendingRgbHex == null ? 'none' : 'stored'})',
    for (final _ in depositsToPartner) 'deposit into the partner mailbox',
  ];
}

bool _same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Window for side effects that must NOT happen (the channel-ACK is sent
/// fire-and-forget after the fetch returns).
Future<void> settle() => Future.delayed(const Duration(milliseconds: 300));

/// Fetches one batch holding [message] as v3 and asserts the item changed
/// nothing but the mailbox cursor, which still advances past it.
Future<void> expectV3Rejected(Rig rig, ChannelMessage message) async =>
    expectItemIgnored(
      rig,
      await rig.v3(message),
      reason: 'a v3 envelope that is not a pending loopback must be ignored',
    );

/// Fetches one batch holding the raw [payload] and asserts the item changed
/// nothing but the mailbox cursor, which still advances past it.
Future<void> expectItemIgnored(
  Rig rig,
  List<int> payload, {
  required String reason,
}) async {
  rig.batches.add([rig.item(payload)]);

  final returned = await rig.client.fetchMessages(rig.ownOh);
  await settle();

  expect(rig.effects(returned), isEmpty, reason: reason);
  expectCursorAdvanced(rig, 1);
}

/// The fetched batch is acknowledged and the cursor moves past it, so the
/// mailbox does not hand the same items out again.
void expectCursorAdvanced(Rig rig, int cursor) {
  expect(rig.ownOh.lastCursor, cursor);
  expect(
    rig.ackFetchRequests.map((r) => r.ackedSequenceId.toInt()),
    contains(cursor),
  );
}

void main() {
  setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
  tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

  group('1:1 mailbox accepts v3 envelopes only for the loopback self-test', () {
    test('a v3 chat message is not surfaced, stored or acknowledged', () async {
      final rig = await Rig.create();
      final replyPath = ReverseGarlicBlock(
        expiryTs: DateTime.now()
            .add(const Duration(hours: 1))
            .millisecondsSinceEpoch,
        sessionTag: List<int>.filled(16, 0x42),
        ohId: counterpartOhId,
        hops: [rig.relays.first.asGarlicHop],
      ).serialize();

      await expectV3Rejected(rig, chat(1, 'hello', replyPath: replyPath));
    });

    test('a v3 oh_update does not move the counterpart mailbox', () async {
      final rig = await Rig.create();
      final descriptors = jsonEncode([
        OHDescriptor(
          serverEndpoint: 'newhost:7',
          handleId: List<int>.generate(20, (i) => 200 - i),
          authPublicKey: List<int>.generate(32, (i) => 50 + i),
        ).toJsonMap(),
      ]);

      await expectV3Rejected(
        rig,
        ChannelMessage(
          messageId: id(2),
          timestampMs: DateTime.now().millisecondsSinceEpoch,
          content: '',
          ohUpdate: Uint8List.fromList(utf8.encode(descriptors)),
        ),
      );
    });

    test('a v3 group handshake emits no group handshake event', () async {
      final rig = await Rig.create();

      await expectV3Rejected(
        rig,
        ChannelMessage(
          messageId: id(3),
          timestampMs: DateTime.now().millisecondsSinceEpoch,
          content: '',
          groupHandshake: GroupHandshake.proposal(
            groupIdHex: 'a' * 64,
            groupName: 'Group',
            adminMemberIdHex: 'e' * 64,
          ).encode(),
        ),
      );
    });

    test('a join with a key anybody could open is not passed on', () async {
      final rig = await Rig.create();

      for (final key in ['00' * 32, '11' * 32]) {
        rig.batches.add([
          rig.item(
            await rig.v4(
              ChannelMessage(
                messageId: id(key == '00' * 32 ? 8 : 9),
                timestampMs: DateTime.now().millisecondsSinceEpoch,
                content: '',
                groupHandshake: GroupHandshake.accept(
                  groupIdHex: 'a' * 64,
                  memberIdHex: 'e' * 64,
                  x25519PubHex: key,
                  ohId: counterpartOhId,
                  ohEndpoint: '127.0.0.1:4000',
                ).encode(),
              ),
            ),
          ),
        ]);
        await rig.client.fetchMessages(rig.ownOh);
      }
      await settle();

      expect(
        rig.states.whereType<GroupHandshakeEvent>().map((e) => e.x25519PubHex),
        ['11' * 32],
      );
    });

    test('a v3 channel ACK does not update a message status', () async {
      final rig = await Rig.create();

      await expectV3Rejected(
        rig,
        ChannelMessage(
          messageId: id(4),
          timestampMs: DateTime.now().millisecondsSinceEpoch,
          content: '',
          ackMessageId: id(0x55),
        ),
      );
    });

    test('a v3 self-test message without a pending entry is not '
        'surfaced', () async {
      final rig = await Rig.create();

      await expectV3Rejected(rig, chat(7, 'loopback self-test'));
    });

    test('a tagged v3 item with a pending loopback id does not complete the '
        'self-test', () async {
      final (client, socket, relays) = await connectedClient();
      addTearDown(client.disconnect);
      final mailbox = <Uint8List>[];
      var cursor = 0;
      var delivered = 0;
      socket.onCommandFrame = (command, payload) {
        if (command == 150) {
          socket.replyCommand(
            151,
            (RegisterOhResponse()..status = Status.OK).writeToBuffer(),
          );
        } else if (command == 142) {
          unawaited(() async {
            final deposit = await peelGarlicDeposit(payload, relays);
            if (deposit != null) mailbox.add(deposit.payload);
          }());
        } else if (command == 152) {
          // Every self-test deposit comes back carrying an outstanding
          // session tag of the channel.
          final response = FetchResponse()..status = Status.OK;
          for (final payload in mailbox) {
            cursor++;
            delivered++;
            response.items.add(
              MailItem(
                payload: payload,
                receivedAtMs: fixnum.Int64(
                  DateTime.now().millisecondsSinceEpoch,
                ),
                sessionTag: HEX.decode(tagHex),
              ),
            );
          }
          mailbox.clear();
          response.nextCursor = fixnum.Int64(cursor);
          socket.replyCommand(153, response.writeToBuffer());
        } else if (command == 156) {
          socket.replyCommand(
            157,
            (AckFetchResponse()..status = Status.OK).writeToBuffer(),
          );
        }
      };
      client.addChannelKeys(
        channelId,
        channelKey,
        counterpartOhId: counterpartOhId,
        isChannelCreator: false,
        sessionTags: {tagHex: DateTime.now().millisecondsSinceEpoch},
      );
      await client.registerOutboundHandle(channelId: channelId);
      final incoming = <DecryptedMessage>[];
      final sub = client.incomingMessages.listen(incoming.add);
      addTearDown(sub.cancel);
      final states = <StateUpdate>[];
      final stateSub = client.stateUpdates.listen(states.add);
      addTearDown(stateSub.cancel);

      final result = await client.runLoopbackTest(
        channelId,
        timeout: const Duration(seconds: 4),
      );

      expect(result.success, isFalse);
      expect(result.error, contains('not received within'));
      expect(incoming, isEmpty);
      expect(
        states.whereType<GarlicSessionUpdate>(),
        isEmpty,
        reason: 'the session tag must stay outstanding',
      );
      expect(
        delivered,
        greaterThan(0),
        reason: 'the tagged self-test item must have been fetched',
      );
    });

    test('a tagged v3 reply leaves the session tag outstanding for the v4 '
        'reply', () async {
      final rig = await Rig.create(
        sessionTags: {tagHex: DateTime.now().millisecondsSinceEpoch},
      );
      rig.batches.add([
        rig.item(await rig.v3(chat(5, 'v3 reply')), sessionTagHex: tagHex),
      ]);

      final first = await rig.client.fetchMessages(rig.ownOh);
      await settle();
      expect(
        rig.effects(first),
        isEmpty,
        reason: 'a v3 envelope that is not a pending loopback must be ignored',
      );
      expectCursorAdvanced(rig, 1);

      rig.batches.add([
        rig.item(await rig.v4(chat(6, 'v4 reply')), sessionTagHex: tagHex),
      ]);
      final second = await rig.client.fetchMessages(rig.ownOh);
      expect(second.map((m) => m.body.text), ['v4 reply']);
      expect(second.single.viaSessionTag, isTrue);
    });
  });

  group('1:1 mailbox ignores items that are neither v3 nor v4', () {
    for (final (label, payload) in [
      ('an empty payload', <int>[]),
      ('a payload starting with 0x00', [0x00, 1, 2, 3, 4, 5, 6, 7]),
      ('a payload starting with 0x05', [0x05, 1, 2, 3, 4, 5, 6, 7]),
    ]) {
      test('$label changes nothing but the cursor', () async {
        final rig = await Rig.create();

        await expectItemIgnored(
          rig,
          payload,
          reason: 'an item of an unknown format must be ignored',
        );
      });
    }
  });

  group('a v3 item with a pending loopback id only completes the '
      'self-test', () {
    final cases = <(String, ChannelMessage Function(Uint8List, List<TestHop>))>[
      (
        'oh_update content',
        (messageId, relays) => ChannelMessage(
          messageId: messageId,
          timestampMs: DateTime.now().millisecondsSinceEpoch,
          content: '',
          ohUpdate: Uint8List.fromList(
            utf8.encode(
              jsonEncode([
                OHDescriptor(
                  serverEndpoint: 'newhost:7',
                  handleId: List<int>.generate(20, (i) => 200 - i),
                  authPublicKey: List<int>.generate(32, (i) => 50 + i),
                ).toJsonMap(),
              ]),
            ),
          ),
        ),
      ),
      (
        'channel ACK content',
        (messageId, relays) => ChannelMessage(
          messageId: messageId,
          timestampMs: DateTime.now().millisecondsSinceEpoch,
          content: '',
          ackMessageId: id(0x55),
        ),
      ),
      (
        'chat text with a reply path',
        (messageId, relays) => ChannelMessage(
          messageId: messageId,
          timestampMs: DateTime.now().millisecondsSinceEpoch,
          content: 'hello',
          replyPath: ReverseGarlicBlock(
            expiryTs: DateTime.now()
                .add(const Duration(hours: 1))
                .millisecondsSinceEpoch,
            sessionTag: List<int>.filled(16, 0x42),
            ohId: counterpartOhId,
            hops: [relays.first.asGarlicHop],
          ).serialize(),
        ),
      ),
    ];

    for (final (label, build) in cases) {
      test('$label: the self-test succeeds, nothing else happens', () async {
        final (client, socket, relays) = await connectedClient();
        addTearDown(client.disconnect);
        final mailbox = <Uint8List>[];
        final depositsToPartner = <Uint8List>[];
        var cursor = 0;
        var replaced = 0;
        socket.onCommandFrame = (command, payload) {
          if (command == 150) {
            socket.replyCommand(
              151,
              (RegisterOhResponse()..status = Status.OK).writeToBuffer(),
            );
          } else if (command == 142) {
            unawaited(() async {
              final deposit = await peelGarlicDeposit(payload, relays);
              if (deposit == null) return;
              if (_same(deposit.ohId, counterpartOhId)) {
                depositsToPartner.add(deposit.payload);
                return;
              }
              // The self-test deposit: keep its (pending) message id, replace
              // the content.
              final original = await MessageCryptoV3.decrypt(
                deposit.payload,
                channelKey,
                channelId,
              );
              mailbox.add(
                await MessageCryptoV3.encrypt(
                  build(original.messageId, relays),
                  channelKey,
                  channelId,
                ),
              );
              replaced++;
            }());
          } else if (command == 152) {
            final response = FetchResponse()..status = Status.OK;
            for (final payload in mailbox) {
              cursor++;
              response.items.add(
                MailItem(
                  payload: payload,
                  receivedAtMs: fixnum.Int64(
                    DateTime.now().millisecondsSinceEpoch,
                  ),
                ),
              );
            }
            mailbox.clear();
            response.nextCursor = fixnum.Int64(cursor);
            socket.replyCommand(153, response.writeToBuffer());
          } else if (command == 156) {
            socket.replyCommand(
              157,
              (AckFetchResponse()..status = Status.OK).writeToBuffer(),
            );
          }
        };
        client.addChannelKeys(
          channelId,
          channelKey,
          counterpartOhId: counterpartOhId,
          isChannelCreator: false,
        );
        await client.registerOutboundHandle(channelId: channelId);
        final incoming = <DecryptedMessage>[];
        final sub = client.incomingMessages.listen(incoming.add);
        addTearDown(sub.cancel);
        final states = <StateUpdate>[];
        final stateSub = client.stateUpdates.listen(states.add);
        addTearDown(stateSub.cancel);

        final result = await client.runLoopbackTest(
          channelId,
          timeout: const Duration(seconds: 4),
        );
        await settle();

        expect(result.success, isTrue, reason: result.error);
        expect(replaced, 1);
        expect(incoming, isEmpty);
        expect(states.whereType<CounterpartOhUpdate>(), isEmpty);
        expect(states.whereType<ChannelAckUpdate>(), isEmpty);
        expect(states.whereType<GarlicSessionUpdate>(), isEmpty);
        expect(
          depositsToPartner,
          isEmpty,
          reason: 'no channel-ACK is sent for the self-test item',
        );
      });
    }
  });

  group('v4 messages are processed around a v3 item', () {
    test('a v4 message in the same fetch is surfaced and ACKed', () async {
      final rig = await Rig.create();
      rig.batches.add([
        rig.item(await rig.v3(chat(1, 'v3 text'))),
        rig.item(await rig.v4(chat(2, 'v4 text'))),
      ]);

      final returned = await rig.client.fetchMessages(rig.ownOh);

      expect(returned.map((m) => m.id), [HEX.encode(id(2))]);
      await waitFor(
        () => rig.depositsToPartner.isNotEmpty,
        description: 'channel-ACK deposit',
      );
      await settle();
      expect(await rig.ackedIds(), [HEX.encode(id(2))]);
      expectCursorAdvanced(rig, 2);
    });

    test('a v4 message in the next fetch is surfaced and ACKed', () async {
      final rig = await Rig.create();
      rig.batches
        ..add([rig.item(await rig.v3(chat(1, 'v3 text')))])
        ..add([rig.item(await rig.v4(chat(2, 'v4 text')))]);

      final first = await rig.client.fetchMessages(rig.ownOh);
      final returned = await rig.client.fetchMessages(rig.ownOh);

      expect(first, isEmpty);
      expect(returned.map((m) => m.body.text), ['v4 text']);
      expect(rig.fetchRequests.last.cursor.toInt(), 1);
      await waitFor(
        () => rig.depositsToPartner.isNotEmpty,
        description: 'channel-ACK deposit',
      );
      await settle();
      expect(await rig.ackedIds(), [HEX.encode(id(2))]);
      expectCursorAdvanced(rig, 2);
    });
  });

  // Without protocol 24 a block that names a suite is not one to reply over.
  final suiteBlock = ReverseGarlicBlock(
    version: ReverseGarlicBlock.suiteVersion,
    suite: const SuiteId(0x0201),
    expiryTs: DateTime.now()
        .add(const Duration(hours: 1))
        .millisecondsSinceEpoch,
    sessionTag: id(7),
    ohId: counterpartOhId,
    hops: [
      GarlicHop(
        nodeId: List.filled(20, 1),
        encryptionPublicKey: List.filled(32, 2),
      ),
    ],
  ).serialize();

  test(
    'a message with a suite reply path is delivered, the path not',
    () async {
      final rig = await Rig.create();
      rig.batches.add([
        rig.item(await rig.v4(chat(1, 'hello', replyPath: suiteBlock))),
      ]);
      final messages = await rig.client.fetchMessages(rig.ownOh);
      await pumpEventQueue();
      expect(messages.map((m) => m.body.text), ['hello']);
      expect(rig.states.whereType<GarlicSessionUpdate>(), isEmpty);
    },
  );

  test('a stored suite reply path is removed from persistence, a message '
      'still delivered', () async {
    final rig = await Rig.create(pendingRgbHex: HEX.encode(suiteBlock));
    await pumpEventQueue();
    expect(
      rig.states.whereType<GarlicSessionUpdate>().single.pendingRgbHex,
      isNull,
    );
    rig.batches.add([rig.item(await rig.v4(chat(1, 'hello')))]);
    final messages = await rig.client.fetchMessages(rig.ownOh);
    expect(messages.map((m) => m.body.text), ['hello']);
  });

  /// The channel ACKs sent to the partner, once there are [count].
  Future<List<ChannelMessage>> acks(Rig rig, int count) async {
    await waitFor(() => rig.depositsToPartner.length >= count);
    await settle();
    return [
      for (final payload in List.of(rig.depositsToPartner))
        await rig.partner.decrypt(payload, channelId),
    ];
  }

  Future<OHRegistration> announced(Rig rig) async {
    final oh = await derivedRegistration(
      channelId: channelId,
      serverEndpoint: 'scripted:1',
    );
    await rig.client.restoreOutboundHandle(oh);
    return oh;
  }

  final mailbox = List<int>.filled(20, 5);

  group('the mailbox a receipt names', () {
    test('the ACK names the mailbox of the copy read first', () async {
      final rig = await Rig.create();
      final first = await announced(rig);
      final second = await announced(rig);
      final payload = await rig.v4(chat(1, 'one'));
      rig.batches.add([rig.item(payload)]);
      await rig.client.fetchMessages(second);
      rig.batches.add([rig.item(payload)]);
      await rig.client.fetchMessages(first);

      final sent = (await acks(rig, 1)).single;
      expect(sent.ackMailbox, second.ohId);
      expect((sent.replyPath, sent.content), (null, ''));
    });

    test('a mailbox the contact was not told of stays unnamed', () async {
      final rig = await Rig.create();
      // without an endpoint it is in no announcement
      rig.batches.add([rig.item(await rig.v4(chat(1, 'one')))]);
      await rig.client.fetchMessages(rig.ownOh);

      final sent = (await acks(rig, 1)).single;
      expect(sent.isChannelAck, isTrue);
      expect(sent.ackMailbox, isNull);
    });

    test('a received ACK reports mailbox and time; a wrong length is '
        'ignored', () async {
      final rig = await Rig.create();
      Uint8List raw(int length) {
        final message = ChannelMessage(
          messageId: id(length),
          timestampMs: 1234,
          content: '',
          ackMessageId: id(2),
        );
        final pb = client_pb.ChannelMessage.fromBuffer(message.encode())
          ..ackMailbox = List.filled(length, 5);
        return pb.writeToBuffer();
      }

      expect(ChannelMessage.decode(raw(19)).ackMailbox, isNull);
      expect(ChannelMessage.decode(raw(21)).isChannelAck, isTrue);
      rig.batches.add([
        rig.item(
          await rig.v4(
            channelAck(
              ackedId: id(2),
              readFrom: mailbox,
              announced: [
                OHDescriptor(
                  serverEndpoint: 'node:1',
                  handleId: mailbox,
                  authPublicKey: Uint8List(32),
                ),
              ],
            ),
          ),
        ),
        rig.item(await rig.v4(ChannelMessage.decode(raw(19)))),
      ]);
      await rig.client.fetchMessages(rig.ownOh);
      await waitFor(() => rig.states.whereType<ChannelAckUpdate>().length == 2);

      final updates = rig.states.whereType<ChannelAckUpdate>().toList();
      expect(
        [for (final u in updates) u.mailboxIdHex],
        [HEX.encode(mailbox), null],
      );
      expect(updates.last.timestampMs, 1234);
    });
  });
}
