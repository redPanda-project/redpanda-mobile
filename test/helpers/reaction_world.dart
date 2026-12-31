// Two or three apps with their databases, a scripted mailbox between them and
// one clock for the test to turn.

import 'dart:math';

import 'package:drift/drift.dart' show OrderingTerm;
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/database/database.dart';
import 'package:redpanda/repositories/group_repository.dart';
import 'package:redpanda/repositories/message_repository.dart';
import 'package:redpanda/repositories/outbound_handle_repository.dart';
import 'package:redpanda/services/message_sync_service.dart';
import 'package:redpanda/services/outbox_service.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import 'fake_redpanda_client.dart';
import 'test_database.dart';

class WorldClient extends FakeRedPandaClient {
  WorldClient(this.side);

  final Side side;

  @override
  Future<String> sendMessage(
    String conversationId,
    MessageBody body, {
    String? messageId,
    int? sentAtMs,
    Set<String>? onlyMemberIds,
  }) async {
    if (!side.connected) throw StateError('offline');
    side.sends++;
    // Sending takes a while; taps go on meanwhile.
    await side.world.duringSend?.call(side);
    final world = side.world;
    final id = messageId!;
    for (final to in world.sides) {
      if (to == side || !(onlyMemberIds?.contains(to.id) ?? true)) continue;
      if (!to.full) {
        world.post(to, () => to.receive(side, id, body, sentAtMs));
      }
      world.post(
        side,
        () => side.outbox.onRoutingAck(
          RoutingAckUpdate.ack(
            channelId: world.chat,
            messageIdHex: id,
            status: to.full
                ? RoutingAck.statusMailboxFull
                : RoutingAck.statusStored,
            latencyMs: 0,
            memberIdHex: world.group ? to.id : null,
          ),
        ),
      );
    }
    return id;
  }
}

class Side {
  Side(this.world, this.id);

  final World world;

  /// The member id in a group.
  final String id;
  final db = createTestDatabase();
  late WorldClient client;
  late MessageRepository messages;
  late GroupRepository groups;
  late OutboxService outbox;
  late MessageSyncService sync;
  Duration skew = Duration.zero;
  bool connected = true;

  /// Its mailbox takes nothing.
  bool full = false;
  int sends = 0;

  DateTime get wall => world.base.add(world.time + skew);

  void boot() {
    client = WorldClient(this);
    messages = MessageRepository(db, now: () => wall);
    groups = GroupRepository(db);
    outbox = OutboxService(messages, client, groups);
    sync = MessageSyncService(
      client,
      messages,
      OutboundHandleRepository(db),
      db,
      groups,
      outbox,
    );
  }

  Future<void> restart() async {
    await outbox.dispose();
    boot();
    await outbox.recoverAfterRestart();
  }

  Future<void> receive(
    Side from,
    String id,
    MessageBody body,
    int? sentAtMs,
  ) async {
    await sync.handleIncomingMessage(
      DecryptedMessage(
        id: id,
        channelId: world.chat,
        body: body,
        sentAtMs: sentAtMs,
        senderMemberIdHex: world.group ? from.id : null,
      ),
    );
    world.post(
      from,
      () => from.outbox.onChannelAck(
        ChannelAckUpdate(
          channelId: world.chat,
          messageIdHex: id,
          memberIdHex: world.group ? this.id : null,
        ),
      ),
    );
  }

  Future<void> write(String text) => outbox.enqueue(
    conversationId: world.chat,
    body: MessageBody(text: text),
  );

  Future<List<Message>> rows() =>
      (db.select(db.messages)..orderBy([(t) => OrderingTerm.asc(t.id)])).get();

  /// What this side shows: "message/who" to what was said.
  Future<Map<String, int>> shown() async => {
    for (final r in await db.select(db.reactions).get())
      if (r.kind != ReactionKind.none.index)
        '${r.targetId}/${switch (r.memberId) {
              'me' => id,
              '' => world.sides.firstWhere((s) => s != this).id,
              final member => member,
            }}':
            r.kind,
  };
}

class World {
  World._(this.random, this.group);

  final Random random;
  final bool group;
  String get chat => group ? 'g' : 'c';
  final base = DateTime(2030);
  Duration time = Duration.zero;
  final sides = <Side>[];
  Future<void> Function(Side)? duringSend;
  final mail = <(Duration, Side, Future<void> Function())>[];
  double loss = 0;
  double twice = 0;
  Duration delay = const Duration(seconds: 1);

  static Future<World> create({int seed = 1, bool group = false}) async {
    final world = World._(Random(seed), group);
    for (var i = 1; i <= (group ? 3 : 2); i++) {
      final side = Side(world, '0$i' * 32)..boot();
      world.sides.add(side);
      addTearDown(() async {
        await side.outbox.dispose();
        await side.db.close();
      });
    }
    for (final side in world.sides) {
      if (group) {
        await side.groups.insertGroup(
          groupId: world.chat,
          label: 'Runde',
          isAdmin: false,
          myMemberId: side.id,
          mySignSeed: '11' * 32,
          myX25519Priv: '22' * 32,
          keyEpoch: 1,
          members: [
            for (final member in world.sides)
              GroupMemberInfo(
                memberIdHex: member.id,
                displayName: member.id.substring(0, 2),
                x25519PubHex: '33' * 32,
                role: GroupMemberInfo.roleMember,
              ),
          ],
        );
      } else {
        await side.db
            .into(side.db.channels)
            .insert(
              ChannelsCompanion.insert(
                conversationId: world.chat,
                label: world.chat,
                encryptionKey: '00' * 32,
                authPublicKey: '00' * 32,
              ),
            );
      }
    }
    return world;
  }

  /// Puts something on its way to [to]; lost or doubled by chance.
  void post(Side to, Future<void> Function() deliver) {
    if (random.nextDouble() < loss) return;
    final copies = random.nextDouble() < twice ? 2 : 1;
    for (var i = 0; i < copies; i++) {
      mail.add((
        time + delay * random.nextDouble() + const Duration(milliseconds: 1),
        to,
        deliver,
      ));
    }
  }

  Future<void> settle() async {
    for (final side in sides) {
      await side.outbox.settled;
    }
  }

  /// Lets [by] pass: every delivery in its order, then a pass of each outbox.
  Future<void> advance(Duration by) async {
    final end = time + by;
    while (true) {
      await settle();
      var next = -1;
      for (var i = 0; i < mail.length; i++) {
        // It waits in the mailbox while the app is away.
        if (mail[i].$2.connected &&
            mail[i].$1 <= end &&
            (next < 0 || mail[i].$1 < mail[next].$1)) {
          next = i;
        }
      }
      if (next < 0) break;
      final (due, _, deliver) = mail.removeAt(next);
      if (due > time) time = due;
      await deliver();
    }
    time = end;
    for (final side in sides) {
      if (side.connected) await side.outbox.runPass();
    }
    await settle();
  }
}
