import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:redpanda/database/database.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/domain/message_direction.dart';
import 'package:redpanda/domain/message_lifecycle.dart';
import 'package:redpanda/repositories/message_way_repository.dart';
import 'package:redpanda/repositories/sign_repository.dart' show ReadState;
import 'package:redpanda_light_client/redpanda_light_client.dart';

/// An own message of a chat with Mia and made-up ways, for the picture of them.

const wayChat = 'mia';
final wayMessageId = 'ab' * 16;
final wayWritten = DateTime(2027, 1, 1, 14, 5, 1);

/// A node id made of one byte, [n] from 1 on.
String nodeHex(int n) => n.toRadixString(16).padLeft(2, '0') * 20;

/// What happens to one copy.
enum Copy {
  stored,
  pickedUp,
  silent,
  full,
  notAsked,
  notAskedPickedUp,
  unanswered,
}

PeerStatsSnapshot waySnapshot() {
  final peers = [
    for (var n = 1; n <= 16; n++)
      PeerStats(
        address: 'node$n:1',
        nodeId: nodeHex(n),
        successCount: 40,
        failureCount: n.isEven ? 1 : 5,
        averageLatencyMs: 30 + n,
      ),
  ];
  return PeerStatsSnapshot(
    allPeers: peers,
    activePeerAddresses: {'node1:1', 'node5:1', 'node9:1'},
    connectingPeerAddresses: const {},
  );
}

Future<Message> seedWay(
  AppDatabase db, {
  required List<Copy> copies,
  int status = MessageStatus.delivered,
  bool read = true,
  String text = 'See you at two',
  int stations = 3,
  DateTime? written,
  String contact = 'Mia',
  int type = MessageType.text,
  int? photoState,
  int pieces = 12,
}) async {
  final sent = written ?? wayWritten;
  await db
      .into(db.channels)
      .insert(
        ChannelsCompanion.insert(
          conversationId: wayChat,
          label: contact,
          encryptionKey: '00' * 32,
          authPublicKey: '00' * 32,
        ),
      );
  final arrived = status == MessageStatus.delivered;
  final rowId = await db
      .into(db.messages)
      .insert(
        MessagesCompanion.insert(
          conversationId: wayChat,
          content: text,
          timestamp: sent,
          status: status,
          type: type,
          direction: const Value(MessageDirection.outgoing),
          messageId: Value(wayMessageId),
          routedAt: Value(
            status == MessageStatus.routed || arrived
                ? sent.add(const Duration(seconds: 3))
                : null,
          ),
          deliveredAt: Value(
            arrived ? sent.add(const Duration(minutes: 4)) : null,
          ),
          readAt: Value(read ? sent.add(const Duration(minutes: 7)) : null),
          readState: Value(read ? ReadState.readByContact : 0),
        ),
      );
  if (photoState != null) {
    await db
        .into(db.pictures)
        .insert(
          PicturesCompanion.insert(
            conversationId: wayChat,
            id: 'cd' * 16,
            outgoing: true,
            messageId: wayMessageId,
            size: pieces * 1000,
            pieceCount: pieces,
            pieceSize: 1000,
            sha256: Uint8List(32),
            state: photoState,
            pieces: Uint8List(2),
            lastAt: 0,
            createdAt: 0,
          ),
        );
  }
  if (copies.isNotEmpty) {
    await seedAttempt(db, copies, stations: stations, written: sent);
  }
  return (db.select(db.messages)..where((t) => t.id.equals(rowId))).getSingle();
}

Future<void> seedAttempt(
  AppDatabase db,
  List<Copy> copies, {
  int stations = 3,
  DateTime? written,
}) async {
  final sent = (written ?? wayWritten).millisecondsSinceEpoch;
  final repository = MessageWayRepository(db);
  await repository.storeAttempt(
    MessageWaysUpdate(
      channelId: wayChat,
      messageIdHex: wayMessageId,
      attemptId: 'aa',
      handedOverAtMs: sent,
      ways: [
        for (var i = 0; i < copies.length; i++)
          MessageWay(
            index: i,
            entryId: nodeHex(i * 4 + 1),
            stationIds: [
              for (var s = 0; s < stations; s++) nodeHex(i * 4 + 2 + s),
            ],
            mailboxId: '0${i + 1}' * 20,
            hostId: nodeHex(13 + i),
            endsAtHost: true,
            asksReceipt:
                copies[i] != Copy.notAsked &&
                copies[i] != Copy.notAskedPickedUp,
            viaReplyPath: false,
          ),
      ],
    ),
  );
  for (var i = 0; i < copies.length; i++) {
    final copy = copies[i];
    Future<void> pickUp() =>
        (db.update(db.messageWays)..where((t) => t.way.equals(i))).write(
          MessageWaysCompanion(
            pickedUpAt: Value(sent + 240000),
            pickedUpBounded: const Value(false),
          ),
        );
    if (copy == Copy.notAskedPickedUp) await pickUp();
    if (copy == Copy.notAsked ||
        copy == Copy.notAskedPickedUp ||
        copy == Copy.unanswered) {
      continue;
    }
    final at = sent + 2000 + i * 100;
    await repository.storeResult(
      MessageWayResult(
        channelId: wayChat,
        messageIdHex: wayMessageId,
        attemptId: 'aa',
        index: i,
        status: switch (copy) {
          Copy.silent => null,
          Copy.full => RoutingAck.statusMailboxFull,
          _ => RoutingAck.statusStored,
        },
        serverTimeMs: copy == Copy.silent ? null : at,
        atMs: at + 400,
      ),
    );
    if (copy == Copy.pickedUp) await pickUp();
  }
}

const wayGroup = 'garden';

/// An own message of a group with Mia, Ben and Nora: Mia has it, it is in
/// Ben's mailbox, of Nora nothing is known.
Future<Message> seedGroupMessage(AppDatabase db) async {
  await db
      .into(db.groupChannels)
      .insert(
        GroupChannelsCompanion.insert(
          groupId: wayGroup,
          label: 'Garden',
          myMemberId: 'me',
          mySignSeed: '00' * 32,
          myX25519Priv: '00' * 32,
        ),
      );
  for (final (id, name) in [
    ('me', 'Tom'),
    ('mia', 'Mia'),
    ('ben', 'Ben'),
    ('nora', 'Nora'),
  ]) {
    await db
        .into(db.groupMembers)
        .insert(
          GroupMembersCompanion.insert(
            groupId: wayGroup,
            memberId: id,
            displayName: name,
            x25519Pub: '00' * 32,
            role: 1,
          ),
        );
  }
  for (final (id, delivered) in [('mia', true), ('ben', false)]) {
    await db
        .into(db.messageReceipts)
        .insert(
          MessageReceiptsCompanion.insert(
            conversationId: wayGroup,
            messageId: wayMessageId,
            memberId: id,
            routed: const Value(true),
            delivered: Value(delivered),
          ),
        );
  }
  final rowId = await db
      .into(db.messages)
      .insert(
        MessagesCompanion.insert(
          conversationId: wayGroup,
          content: 'Garden on Sunday?',
          timestamp: wayWritten,
          status: MessageStatus.sent,
          type: MessageType.text,
          direction: const Value(MessageDirection.outgoing),
          messageId: Value(wayMessageId),
        ),
      );
  return (db.select(db.messages)..where((t) => t.id.equals(rowId))).getSingle();
}

/// A message received from [contact].
Future<Message> seedReceived(AppDatabase db, {String contact = 'Mia'}) async {
  final message = await seedWay(db, copies: const [], contact: contact);
  await (db.update(db.messages)..where((t) => t.id.equals(message.id))).write(
    MessagesCompanion(
      content: const Value('I will bring the bread'),
      direction: const Value(MessageDirection.incoming),
      status: const Value(MessageStatus.received),
      arrivedAt: Value(wayWritten.add(const Duration(seconds: 6))),
    ),
  );
  return (db.select(
    db.messages,
  )..where((t) => t.id.equals(message.id))).getSingle();
}
