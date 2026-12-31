// Pictures on their way through the client: pieces, reports, the message with
// its reference and the word that a mailbox is empty. Over the scripted node
// of `v3_receive_test.dart`.

import 'dart:convert';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart' as fixnum;
import 'package:hex/hex.dart';
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/crypto/channel_message.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/group_control.dart';
import 'package:redpanda_light_client/src/crypto/group_crypto.dart';
import 'package:redpanda_light_client/src/crypto/group_wire.dart';
import 'package:redpanda_light_client/src/crypto/picture_pieces.dart';
import 'package:redpanda_light_client/src/crypto/ratchet.dart';
import 'package:redpanda_light_client/src/domain/decrypted_message.dart';
import 'package:redpanda_light_client/src/domain/garlic_session_update.dart';
import 'package:redpanda_light_client/src/domain/message_body.dart';
import 'package:redpanda_light_client/src/domain/oh_descriptor.dart';
import 'package:redpanda_light_client/src/domain/picture_reference.dart';
import 'package:redpanda_light_client/src/domain/picture_updates.dart';
import 'package:redpanda_light_client/src/domain/received_batch.dart';
import 'package:redpanda_light_client/src/domain/routing_ack.dart';
import 'package:redpanda_light_client/src/domain/send_exceptions.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';
import 'package:redpanda_light_client/src/generated/outbound.pb.dart';
import 'package:redpanda_light_client/src/logging/logger.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';
import 'package:redpanda_light_client/src/peer_repository.dart';

import '../helpers/garlic_test_utils.dart';
import '../helpers/memory_crypto_store.dart';
import '../helpers/node24.dart';
import '../helpers/node24_mailbox.dart';
import '../helpers/policy_vectors.dart';
import '../helpers/socket24.dart';
import '../helpers/wait_for.dart';
import 't234_group_mailbox_test.dart' show Fixture, groupId;
import 't42_multi_oh_test.dart' show connectedClient;
import 'v3_receive_test.dart';

Uint8List piece(int n, [int length = 100]) =>
    Uint8List(length)..setAll(0, [0x07, n & 0xff, n >> 8]);

PictureReport report() => PictureReport([
  PictureStatus(id: Uint8List(16), standing: PictureStanding.complete),
]);

ChannelMessage reportMessage(int n) => ChannelMessage(
  messageId: id(n),
  timestampMs: 1,
  content: '',
  ackMessageId: id(n),
  pictureReport: report(),
);

ShownPicture picture() => ShownPicture(
  key: Uint8List(32),
  size: 600,
  sha256: Uint8List(32),
  place: MailboxPieces(id: Uint8List(16), count: 3, pieceSize: 256),
);

List<T> of<T>(Rig rig) => rig.states.whereType<T>().toList();

/// Pieces, reports and drained words, whether or not in a batch.
List<StateUpdate> flat(List<StateUpdate> states) => [
  for (final s in states)
    if (s is ReceivedBatch) ...s.updates else s,
];

Future<ReceivedBatch> nextBatch(Rig rig, int count) async {
  await waitFor(
    () => of<ReceivedBatch>(rig).length >= count,
    description: '$count batches',
  );
  return of<ReceivedBatch>(rig)[count - 1];
}

Matcher deposit(String status) => throwsA(
  isA<DepositException>().having((e) => e.statusName, 'status', status),
);

/// A client whose partner has [mailboxes] mailboxes, with what it deposited
/// by mailbox.
Future<(RedPandaLightClient, List<(int, Uint8List)>, List<StateUpdate>)> many(
  int mailboxes,
) async {
  final (client, socket, relays) = await connectedClient();
  addTearDown(client.disconnect);
  final sent = <(int, Uint8List)>[];
  final states = <StateUpdate>[];
  addTearDown(client.stateUpdates.listen(states.add).cancel);
  socket.onCommandFrame = (command, payload) async {
    if (command != 142) return;
    final got = await peelGarlicDeposit(payload, relays);
    if (got != null) sent.add((got.ohId.first, got.payload));
  };
  client.addChannelKeys(
    channelId,
    channelKey,
    counterpartOhSet: [
      for (var i = 0; i < mailboxes; i++)
        OHDescriptor(
          serverEndpoint: 'host$i:1',
          handleId: List.filled(20, 10 + i),
          authPublicKey: List.filled(32, 1),
        ),
    ],
    isChannelCreator: false,
  );
  return (client, sent, states);
}

void main() {
  setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
  tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

  test('a picture message carries its reference both ways', () async {
    final rig = await Rig.create();
    await rig.client.sendMessage(
      channelId,
      MessageBody(text: 'look', picture: picture()),
    );
    await waitFor(() => rig.depositsToPartner.isNotEmpty);
    final got = await rig.partner.decrypt(
      rig.depositsToPartner.single,
      channelId,
    );
    expect(got.picture, picture());

    rig.batches.add([
      rig.item(
        await rig.v4(
          ChannelMessage(
            messageId: id(2),
            timestampMs: 1,
            content: 'back',
            picture: picture(),
          ),
        ),
      ),
    ]);
    final messages = await rig.client.fetchMessages(rig.ownOh);
    expect(messages.single.body, MessageBody(text: 'back', picture: picture()));
  });

  test('pieces, texts and reports mixed, doubled, reordered and with one '
      'lost', () async {
    final rig = await Rig.create();
    final first = await rig.v4(chat(1, 'one'));
    final told = await rig.v4(reportMessage(9));
    final second = await rig.v4(chat(2, 'two'));
    rig.batches.add([
      rig.item(piece(3)),
      rig.item(second),
      rig.item(piece(1)),
      rig.item(told),
      rig.item(piece(1)),
      rig.item(first),
      rig.item(piece(0)),
    ]);

    final messages = await rig.client.fetchMessages(rig.ownOh);
    await waitFor(() => rig.depositsToPartner.length == 2);
    await settle();

    expect(messages.map((m) => m.body.text), ['two', 'one']);
    expect(of<PicturePieceReceived>(rig).map((p) => p.bytes), [
      piece(3),
      piece(1),
      piece(1),
      piece(0),
    ]);
    expect(of<PicturePieceReceived>(rig).map((p) => p.conversationId).toSet(), {
      channelId,
    });
    expect(
      of<PictureReportReceived>(rig).single.report.pictures.single.standing,
      PictureStanding.complete,
    );
    expect(of<ChannelAckUpdate>(rig), isEmpty);
    expect(await rig.ackedIds(), ['02' * 16, '01' * 16]);
    expect(of<MailboxDrained>(rig).single.ohId, rig.ownOh.ohId);
    expect(
      rig.states.indexWhere((s) => s is MailboxDrained),
      greaterThan(rig.states.lastIndexWhere((s) => s is PicturePieceReceived)),
    );
    expectCursorAdvanced(rig, 7);
  });

  test('a report alone publishes the ratchet state and is not '
      'acknowledged', () async {
    final rig = await Rig.create();
    rig.client.awaitsStored = true;
    rig.batches.add([rig.item(await rig.v4(reportMessage(9)))]);
    final fetch = rig.client.fetchMessages(rig.ownOh);
    final batch = await nextBatch(rig, 1);

    expect(batch.updates.whereType<RatchetStateUpdate>(), hasLength(1));
    expect(batch.updates.whereType<PictureReportReceived>(), hasLength(1));
    expect(batch.updates.whereType<ChannelAckUpdate>(), isEmpty);
    rig.client.confirmReceived(batch.id);
    await fetch;
    await settle();
    expect(rig.depositsToPartner, isEmpty);
  });

  test('a piece is in the batch, moves no ratchet and leaves the node only '
      'once stored', () async {
    final rig = await Rig.create();
    rig.client.awaitsStored = true;
    rig.batches.add([rig.item(piece(1))]);
    final fetch = rig.client.fetchMessages(rig.ownOh);
    final batch = await nextBatch(rig, 1);

    expect(batch.updates.whereType<PicturePieceReceived>(), hasLength(1));
    expect(batch.updates.whereType<MailboxDrained>(), hasLength(1));
    expect(batch.updates.whereType<RatchetStateUpdate>(), isEmpty);
    await settle();
    expect(rig.ackFetchRequests, isEmpty);
    rig.client.confirmReceived(batch.id);
    await fetch;
    await waitFor(() => rig.ackFetchRequests.length == 1);
  });

  test('a piece not stored is not deleted and comes again after a '
      'restart', () async {
    final rig = await Rig.create();
    rig.client.awaitsStored = true;
    rig.batches.add([rig.item(piece(1))]);
    final fetch = rig.client.fetchMessages(rig.ownOh);
    final batch = await nextBatch(rig, 1);
    rig.client.confirmReceived(batch.id, stored: false);
    await fetch;
    await settle();
    expect(rig.ackFetchRequests, isEmpty);
    expect(rig.ownOh.lastCursor, 0);

    final again = await Rig.create();
    again.batches.add([again.item(piece(1))]);
    await again.client.fetchMessages(rig.ownOh);
    await pumpEventQueue();
    expect(again.fetchRequests.single.cursor.toInt(), 0);
    expect(of<PicturePieceReceived>(again).single.bytes, piece(1));
  });

  test('an empty answer says drained without a batch', () async {
    final rig = await Rig.create();
    rig.client.awaitsStored = true;
    final before = DateTime.now().millisecondsSinceEpoch;

    await rig.client.fetchMessages(rig.ownOh);
    await rig.client.fetchMessages(rig.ownOh);

    await pumpEventQueue();
    expect(of<ReceivedBatch>(rig), isEmpty);
    expect(of<MailboxDrained>(rig), hasLength(2));
    expect(
      of<MailboxDrained>(rig).first.askedAtMs,
      greaterThanOrEqualTo(before),
    );
  });

  test('an item above 2048 bytes and one with a session tag are dropped, '
      'with one log line for all pieces', () async {
    final rig = await Rig.create();
    final lines = <String>[];
    final sink = RpLog.sink;
    RpLog.sink = (message, level) {
      if (message.contains('picture piece')) lines.add(message);
    };
    addTearDown(() => RpLog.sink = sink);
    rig.batches.add([
      rig.item(piece(1, 2048)),
      rig.item(piece(2, 2049)),
      rig.item(piece(3), sessionTagHex: tagHex),
      rig.item(piece(4, 2049)),
    ]);

    await rig.client.fetchMessages(rig.ownOh);

    expect(of<PicturePieceReceived>(rig).map((p) => p.bytes.length), [2048]);
    expect(lines, hasLength(1));
  });

  test('a full answer which does not move the cursor is not asked for '
      'again at once', () async {
    final rig = await Rig.create();
    var fetches = 0;
    rig.socket.onCommandFrame = (command, payload) {
      if (command == 152) {
        fetches++;
        rig.socket.replyCommand(
          153,
          (FetchResponse()
                ..status = Status.OK
                ..nextCursor = fixnum.Int64(0)
                ..items.addAll([
                  for (var i = 0; i < RedPandaLightClient.fetchBatchLimit; i++)
                    rig.item(piece(i)),
                ]))
              .writeToBuffer(),
        );
      }
    };
    await rig.client.restoreOutboundHandle(rig.ownOh);
    await rig.client.fetchMessages(rig.ownOh);
    await Future<void>.delayed(const Duration(seconds: 2));

    // The own one and at most the first poll cycle; follow-ups would be many.
    expect(fetches, lessThanOrEqualTo(2));
    expect(rig.client.queuedFollowUpsForTesting, isEmpty);
    expect(of<MailboxDrained>(rig), isEmpty);
  });

  test('a short answer of large items is followed up and says not '
      'drained', () async {
    final rig = await Rig.create();
    rig.batches
      ..add([for (var i = 0; i < 2; i++) rig.item(Uint8List(40 * 1024))])
      ..add([rig.item(await rig.v4(chat(1, 'behind')))]);
    await rig.client.restoreOutboundHandle(rig.ownOh);
    await rig.client.fetchMessages(rig.ownOh);

    // Less than the shortest poll interval.
    await waitFor(
      () => of<DecryptedMessage>(rig).isNotEmpty,
      timeout: const Duration(seconds: 4),
      description: 'the text',
    );
    await waitFor(() => of<MailboxDrained>(rig).isNotEmpty);
    // Only the second answer said so, not the short first one.
    expect(of<MailboxDrained>(rig), hasLength(1));
  });

  test('drained comes after the messages of its batch', () async {
    final rig = await Rig.create();
    rig.client.awaitsStored = true;
    rig.batches.add([rig.item(piece(1)), rig.item(await rig.v4(chat(1, 'a')))]);
    final fetch = rig.client.fetchMessages(rig.ownOh);
    final batch = await nextBatch(rig, 1);

    expect(batch.updates.last, isA<MailboxDrained>());
    expect(batch.updates.whereType<DecryptedMessage>(), hasLength(1));
    rig.client.confirmReceived(batch.id);
    await fetch;
  });

  test('a piece moves no ratchet: the next text follows the one '
      'before', () async {
    final rig = await Rig.create();
    Future<int> sent(int n) async {
      await rig.client.sendMessage(channelId, const MessageBody(text: 't'));
      await waitFor(() => rig.depositsToPartner.length == n);
      await rig.partner.decrypt(rig.depositsToPartner.last, channelId);
      await pumpEventQueue();
      return (jsonDecode(of<RatchetStateUpdate>(rig).last.stateJson)
              as Map<String, dynamic>)['ns']
          as int;
    }

    final before = await sent(1);
    final states = of<RatchetStateUpdate>(rig).length;
    await rig.client.sendPicturePiece(channelId, piece(1), turn: 0);
    await waitFor(() => rig.depositsToPartner.length == 2);
    rig.batches.add([rig.item(piece(2))]);
    await rig.client.fetchMessages(rig.ownOh);
    await pumpEventQueue();
    expect(of<RatchetStateUpdate>(rig), hasLength(states));
    expect(await sent(3), before + 1);
  });

  test('full batches which raise the cursor are followed up only so '
      'often', () async {
    final rig = await Rig.create();
    var fetches = 0;
    var cursor = 0;
    rig.socket.onCommandFrame = (command, payload) {
      if (command == 150) {
        rig.socket.replyCommand(
          151,
          (RegisterOhResponse()..status = Status.OK).writeToBuffer(),
        );
      } else if (command == 152 &&
          HEX.encode(FetchRequest.fromBuffer(payload).ohId) !=
              HEX.encode(rig.ownOh.ohId)) {
        // Of a mailbox the client added itself: empty.
        rig.socket.replyCommand(
          153,
          (FetchResponse()..status = Status.OK).writeToBuffer(),
        );
      } else if (command == 152) {
        fetches++;
        cursor += RedPandaLightClient.fetchBatchLimit;
        rig.socket.replyCommand(
          153,
          (FetchResponse()
                ..status = Status.OK
                ..nextCursor = fixnum.Int64(cursor)
                ..items.addAll([
                  for (var i = 0; i < RedPandaLightClient.fetchBatchLimit; i++)
                    rig.item(piece(i)),
                ]))
              .writeToBuffer(),
        );
      }
    };
    await rig.client.restoreOutboundHandle(rig.ownOh);
    await rig.client.fetchMessages(rig.ownOh);
    await waitFor(
      () => fetches >= RedPandaLightClient.maxFetchFollowUps + 2,
      timeout: const Duration(seconds: 80),
      description: 'the follow-ups',
    );
    final asked = fetches;
    await Future<void>.delayed(const Duration(seconds: 3));

    // At most a regular poll; follow-ups come twice a second.
    expect(fetches - asked, lessThanOrEqualTo(1));
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('a text behind 250 pieces is there within the follow-up '
      'fetches', () async {
    final rig = await Rig.create();
    for (var b = 0; b < 5; b++) {
      rig.batches.add([
        for (var i = 0; i < RedPandaLightClient.fetchBatchLimit; i++)
          rig.item(piece(b * 50 + i)),
      ]);
    }
    rig.batches.add([rig.item(await rig.v4(chat(1, 'behind')))]);
    await rig.client.restoreOutboundHandle(rig.ownOh);
    await rig.client.fetchMessages(rig.ownOh);

    // Less than the shortest poll interval.
    await waitFor(
      () => of<DecryptedMessage>(rig).isNotEmpty,
      timeout: const Duration(seconds: 4),
      description: 'the text',
    );
    expect(of<PicturePieceReceived>(rig), hasLength(250));
    expect(of<MailboxDrained>(rig), hasLength(1));
  });

  test('the same on protocol 24', () async {
    const address = '10.0.0.1:1';
    final identity = await Node24Identity.load();
    final waiting = <List<MailItem>>[];
    var cursor = 0;
    final keys = await KeyPair.generate();
    final client = RedPandaLightClient(
      selfNodeId: NodeId.fromPublicKey(keys),
      selfKeys: keys,
      seeds: [address],
      protocol24: true,
      testRootJson: testnetRootJson,
      peerRepository: InMemoryPeerRepository(),
      socketFactory: (host, port) async {
        final node = Node24(
          identity,
          epoch: 1,
          signedPolicy: vectorPolicy('baseline'),
        );
        Node24Mailboxes(node).onFetch = (response) {
          if (waiting.isEmpty) return;
          response.items.addAll(waiting.removeAt(0));
          cursor += response.items.length;
          response.nextCursor = fixnum.Int64(cursor);
        };
        return Socket24(node);
      },
      now: () => DateTime.fromMillisecondsSinceEpoch(node24Now * 1000),
    );
    addTearDown(client.disconnect);
    await useMemoryCryptoStore(client);
    await waitFor(
      () => client.peerForTesting(address)?.canSendCommands == true,
      description: 'connected',
    );
    final states = <StateUpdate>[];
    addTearDown(client.stateUpdates.listen(states.add).cancel);
    client.addChannelKeys(channelId, channelKey, isChannelCreator: false);
    final partner = await RatchetSession.create(
      channelKey: channelKey,
      isChannelCreator: true,
    );
    MailItem item(List<int> payload) =>
        MailItem(payload: payload, receivedAtMs: fixnum.Int64(1));
    final oh = await client.registerOutboundHandle(channelId: channelId);
    for (var b = 0; b < 5; b++) {
      waiting.add([for (var i = 0; i < 50; i++) item(piece(b * 50 + i))]);
    }
    waiting.add([item(await partner.encrypt(chat(1, 'behind'), channelId))]);

    await client.fetchMessages(oh);
    await waitFor(
      () => states.any((s) => s is DecryptedMessage),
      timeout: const Duration(seconds: 4),
      description: 'the text',
    );
    expect(states.whereType<PicturePieceReceived>(), hasLength(250));
    await waitFor(() => states.any((s) => s is MailboxDrained));
  });

  for (final mailboxes in [1, 2, 3]) {
    test('a piece goes to one of $mailboxes mailboxes, by turn', () async {
      final (client, sent, states) = await many(mailboxes);
      for (var turn = 0; turn < 4; turn++) {
        await client.sendPicturePiece(channelId, piece(turn), turn: turn);
        await waitFor(() => sent.length == turn + 1);
      }
      await settle();

      expect(sent.map((s) => s.$1), [
        for (var turn = 0; turn < 4; turn++) 10 + turn % mailboxes,
      ]);
      expect(sent.map((s) => s.$2), [for (var i = 0; i < 4; i++) piece(i)]);
      // No ratchet step, no reply path used.
      expect(states.whereType<RatchetStateUpdate>(), isEmpty);
      expect(states.whereType<GarlicSessionUpdate>(), isEmpty);
    });
  }

  test('a piece waits for no batch, a report does', () async {
    final rig = await Rig.create();
    rig.client.awaitsStored = true;
    rig.batches.add([rig.item(await rig.v4(chat(1, 'one')))]);
    final fetch = rig.client.fetchMessages(rig.ownOh);
    final batch = await nextBatch(rig, 1);
    var reported = false;
    final sending = rig.client
        .sendPictureReport(channelId, report(), turn: 0)
        .then((_) => reported = true);

    await rig.client.sendPicturePiece(channelId, piece(1), turn: 0);
    await waitFor(() => rig.depositsToPartner.length == 1);
    await settle();
    expect(reported, isFalse);
    expect(rig.depositsToPartner.single, piece(1));

    rig.client.confirmReceived(batch.id);
    await fetch;
    await sending;
  });

  test('a report is encrypted and reads as a receipt of nothing', () async {
    final rig = await Rig.create();
    await rig.client.sendPictureReport(channelId, report(), turn: 0);
    await waitFor(() => rig.depositsToPartner.length == 1);

    final got = await rig.partner.decrypt(
      rig.depositsToPartner.single,
      channelId,
    );
    expect(got.isPictureReport, isTrue);
    expect(got.ackMessageId, got.messageId);
    expect(got.content, isEmpty);
    expect(got.replyPath, isNull);
    expect(of<RatchetStateUpdate>(rig), hasLength(1));
  });

  test('a report goes to the mailbox of its turn', () async {
    final (client, sent, _) = await many(2);
    const turns = [1, 1, 0, 3];
    for (var n = 0; n < turns.length; n++) {
      await client.sendPictureReport(channelId, report(), turn: turns[n]);
      await waitFor(() => sent.length == n + 1);
    }
    expect(sent.map((s) => s.$1), [11, 11, 10, 11]);
  });

  test('what cannot go says why', () async {
    final rig = await Rig.create();
    await expectLater(
      rig.client.sendPicturePiece('unknown', piece(1), turn: 0),
      throwsA(isA<GroupNotRegisteredException>()),
    );
    await expectLater(
      rig.client.sendPicturePiece(channelId, piece(1, 2049), turn: 0),
      deposit(DepositStatus.badRequest),
    );
    // Within the limit, too long for the way.
    await expectLater(
      rig.client.sendPicturePiece(channelId, piece(1, 2048), turn: 0),
      deposit(DepositStatus.badRequest),
    );
    // What is no piece.
    for (final other in [
      Uint8List(0),
      Uint8List(100),
      piece(1, PicturePieces.overhead),
    ]) {
      await expectLater(
        rig.client.sendPicturePiece(channelId, other, turn: 0),
        deposit(DepositStatus.badRequest),
      );
    }
    expect(rig.depositsToPartner, isEmpty);
    rig.client.beforeSubmitForTesting = () => throw StateError('gone');
    await expectLater(
      rig.client.sendPicturePiece(channelId, piece(1), turn: 0),
      deposit(DepositStatus.lost),
    );
    rig.client.beforeSubmitForTesting = null;
    await expectLater(
      rig.client.sendPictureReport(
        channelId,
        report(),
        turn: 0,
        deadline: DateTime.now().subtract(const Duration(seconds: 1)),
      ),
      throwsA(
        isA<PictureReportSendException>().having(
          (e) => e.encrypted,
          'encrypted',
          isFalse,
        ),
      ),
    );

    final (client, _, _) = await many(0);
    await expectLater(
      client.sendPicturePiece(channelId, piece(1), turn: 0),
      throwsA(isA<UnknownCounterpartException>()),
    );
    await client.disconnect();
  });

  test('without a connection there is no route now', () async {
    final keys = await KeyPair.generate();
    final client = RedPandaLightClient(
      selfNodeId: NodeId.fromPublicKey(keys),
      selfKeys: keys,
      seeds: const [],
      peerRepository: InMemoryPeerRepository(),
    );
    addTearDown(client.disconnect);
    client.addChannelKeys(
      channelId,
      channelKey,
      counterpartOhId: counterpartOhId,
      isChannelCreator: false,
    );
    await expectLater(
      client.sendPicturePiece(channelId, piece(1), turn: 0),
      deposit(DepositStatus.noRoute),
    );
  });

  test('a group takes no picture, and drops pieces and reports', () async {
    final f = await Fixture.start(asAdmin: false);
    await expectLater(
      f.client.sendMessage(
        groupId,
        MessageBody(text: 'no', picture: picture()),
      ),
      deposit(DepositStatus.badRequest),
    );
    await expectLater(
      f.client.sendPicturePiece(groupId, piece(1), turn: 0),
      deposit(DepositStatus.badRequest),
    );
    final got = <StateUpdate>[];
    addTearDown(f.client.stateUpdates.listen(got.add).cancel);

    await f.deliver(piece(1));
    Future<Uint8List> from(GroupCryptoSession session, int n) =>
        session.encrypt(
          reportMessage(n).encode(),
          myMemberIdHex: f.carol.id,
          mySignSeed: f.carol.sign.privateKey.bytes,
        );
    await f.deliver(await from(await f.peerSession(), 1));

    // And one of an epoch whose key is still to come.
    final secret = crypto.random.bytes(32);
    final later = GroupCryptoSession.empty(groupId);
    await later.installEpoch(2, secret, [f.admin.id, f.bob.id, f.carol.id]);
    await f.deliver(await from(later, 2));
    await waitFor(() => f.states.last.pendingItems.isNotEmpty);
    final control = GroupControl.rotation(
      KeyRotation(
        groupSecret: secret,
        keyEpoch: 2,
        members: f.members,
        groupName: 'T234',
      ),
    ).encode();
    final signed = await signGroupControl(
      control,
      signSeed: f.admin.sign.privateKey.bytes,
      groupId: groupId,
    );
    await f.deliver(
      (await sealGroupControl(
        signed,
        [f.me.info(0)],
        me: f.admin.id,
        groupId: groupId,
      ))[f.me.id]!,
    );
    await waitFor(() => f.states.last.pendingItems.isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 300));

    final all = flat(got);
    expect(all.whereType<PicturePieceReceived>(), isEmpty);
    expect(all.whereType<PictureReportReceived>(), isEmpty);
    expect(all.whereType<DecryptedMessage>(), isEmpty);
    expect(all.whereType<ChannelAckUpdate>(), isEmpty);
    expect(all.whereType<MailboxDrained>(), isEmpty);
  });
}
