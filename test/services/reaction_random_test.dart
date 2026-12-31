// The reactions of two and of three apps against each other: a mailbox which
// loses, doubles and reorders, with restarts, time offline and clock jumps.
// A failure names its seed.

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/domain/group_lines.dart';
import 'package:redpanda/repositories/conversation_preview_repository.dart';
import 'package:redpanda/repositories/chat_state_repository.dart';
import 'package:redpanda/repositories/message_repository.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/reaction_world.dart';

const seeds = 6;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  for (var seed = 0; seed < seeds; seed++) {
    test('two, seed $seed', () => run(seed, group: false));
    test('three, seed $seed', () => run(seed, group: true));
  }
}

/// With nothing arriving any more, every encryption is counted but the first
/// one of a text or of a replaced confirmed reaction.
Future<void> confirmationsStop(
  World w,
  Future<void> Function(Side) react,
) async {
  w
    ..loss = 1
    ..mail.clear();
  for (final side in w.sides) {
    side.connected = true;
  }
  final side = w.sides[w.random.nextInt(w.sides.length)];
  final member = w.group ? w.sides.firstWhere((s) => s != side).id : '';
  final counted = await side.messages.resendCount(w.chat, member);
  final sends = side.sends;
  for (var i = 0; i < 20; i++) {
    await react(side);
    await w.advance(const Duration(seconds: 5));
  }
  final after = await side.messages.resendCount(w.chat, member);
  // Six texts and three messages said to.
  expect(after - counted, greaterThanOrEqualTo(side.sends - sends - 9));
}

Future<void> run(int seed, {required bool group}) async {
  final w = await World.create(seed: seed, group: group);
  final r = w.random;
  w.twice = 0.2;
  await w.sides[0].write('first');
  await w.advance(const Duration(seconds: 5));

  Future<void> react(Side side) async {
    final targets = [
      for (final m in await side.rows())
        if (MessageType.isFromPerson(m.type)) m.messageId!,
    ];
    if (targets.isEmpty) return;
    // Few targets, so that the same are said to again and again.
    final target = targets[r.nextInt(targets.length.clamp(1, 3))];
    await side.outbox.react(
      w.chat,
      target,
      ReactionKind.values[1 + r.nextInt(3)],
    );
  }

  w.duringSend = (side) async {
    if (r.nextInt(4) == 0) await react(side);
  };

  var written = 1;
  for (var step = 0; step < 40; step++) {
    final side = w.sides[r.nextInt(w.sides.length)];
    switch (r.nextInt(12)) {
      case 0:
        if (written < 6) await side.write('t${written++}');
      case 1:
        side.connected = !side.connected;
      case 2:
        await side.restart();
      case 3:
        side.skew = Duration(hours: r.nextInt(97) - 48);
      case 4:
        w.loss = const [0.0, 0.3, 0.9][r.nextInt(3)];
      case 5:
        w.delay = Duration(seconds: const [1, 30, 200][r.nextInt(3)]);
      case 6:
        // Twice at once.
        await react(side);
        await react(side);
      default:
        await react(side);
    }
    await w.advance(Duration(seconds: r.nextInt(r.nextInt(8) == 0 ? 900 : 60)));
  }

  await confirmationsStop(w, react);

  // Everything works again.
  w.duringSend = null;
  w
    ..loss = 0
    ..twice = 0
    ..delay = const Duration(seconds: 1);
  for (final side in w.sides) {
    side
      ..skew = Duration.zero
      ..connected = true;
  }
  Future<bool> done() async {
    for (final side in w.sides) {
      for (final m in await side.rows()) {
        if (m.direction == MessageDirection.outgoing &&
            m.status != MessageStatus.delivered) {
          return false;
        }
      }
    }
    return w.mail.isEmpty;
  }

  for (var day = 0; day < 40 && !await done(); day++) {
    await w.advance(const Duration(days: 1));
  }

  final why = 'seed $seed, group $group';
  expect(await done(), isTrue, reason: why);
  final expected = await w.sides.first.shown();
  for (final side in w.sides) {
    expect(await side.shown(), expected, reason: why);
    final rows = await side.rows();
    final people = [
      for (final m in rows)
        if (MessageType.isFromPerson(m.type)) m,
    ];
    // At most one carrier per message, and nothing kept of a replaced one.
    final carriers = [
      for (final m in rows)
        if (m.type == MessageType.reaction) m.replyTo,
    ];
    expect(carriers.toSet().length, carriers.length, reason: why);
    final ids = {for (final m in rows) m.messageId};
    for (final receipt in await side.db.select(side.db.messageReceipts).get()) {
      expect(ids, contains(receipt.messageId), reason: why);
    }
    expect(
      (await side.db.select(side.db.reactions).get()).length,
      lessThanOrEqualTo(people.length * w.sides.length),
      reason: why,
    );
    // No carrier shows anywhere.
    final chat = await side.messages.watchConversation(w.chat).first;
    expect(
      chat.map((m) => m.id),
      unorderedEquals(people.map((m) => m.id)),
      reason: why,
    );
    final previews = ConversationPreviewRepository(side.db);
    final last = (await previews.watchLastMessages().first)[w.chat]!;
    expect(last.content, isNotEmpty, reason: why);
    expect(await previews.watchWaiting().first, isEmpty, reason: why);
    expect(await previews.watchFailed().first, isEmpty, reason: why);
    final unread = await ChatStateRepository(side.db).watchUnreadCounts().first;
    expect(
      unread[w.chat] ?? 0,
      people.where((m) => m.direction == MessageDirection.incoming).length,
      reason: why,
    );
  }
}
