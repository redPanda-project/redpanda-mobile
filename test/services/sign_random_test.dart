// Two apps, their databases and a mailbox which loses (also in one direction
// only), delays, doubles and reorders, with restarts, clock jumps and texts
// waiting to be sent again. A failure names its seed.

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/domain/message_direction.dart';
import 'package:redpanda/domain/message_lifecycle.dart';

import '../helpers/sign_world.dart';

const seeds = 200;

void main() {
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  for (var seed = 0; seed < seeds; seed++) {
    test('seed $seed', () => run(seed));
  }
}

Future<void> run(int seed) async {
  final w = await World.create(seed: seed);
  final r = w.random;
  final sides = [w.mia, w.ben];
  final seen = {w.mia: <String>{}, w.ben: <String>{}};
  final states = <(Side, String), int>{};
  final released = {w.mia: 0, w.ben: 0};

  w.check = () async {
    for (final side in sides) {
      expect(side.unanswered, lessThanOrEqualTo(20), reason: 'seed $seed');
      expect(side.gap, lessThan(512), reason: 'seed $seed');
    }
  };

  Future<void> monotonic() async {
    for (final side in sides) {
      for (final m in await side.rows()) {
        final key = (side, m.messageId!);
        expect(
          m.readState,
          greaterThanOrEqualTo(states[key] ?? 0),
          reason: 'seed $seed: read state went back',
        );
        states[key] = m.readState;
      }
    }
  }

  // What the outbox does on a sign of life: the waiting texts go again.
  Future<void> waitingTexts() async {
    for (final side in sides) {
      if (side.outbox.released == released[side]) continue;
      released[side] = side.outbox.released;
      for (final m in await side.rows()) {
        if (m.direction != MessageDirection.outgoing ||
            m.status == MessageStatus.delivered) {
          continue;
        }
        await side.messages.noteResend(chat, ['']);
        side.gap++;
        w.resend(side, m.messageId!);
      }
    }
  }

  Future<void> see(Side side) async {
    seen[side]!.addAll(await side.incoming());
    await side.see();
  }

  w
    ..jitter = true
    ..twice = 0.1;
  for (var step = 0; step < 40; step++) {
    final side = sides[r.nextInt(2)];
    switch (r.nextInt(14)) {
      case 0 || 1:
        await side.show();
      case 2:
        await side.hide();
      case 3:
        await side.service.chatHidden(chat);
      case 4:
        await side.service.appVisible(r.nextBool());
      case 5:
        await side.write();
      case 6 || 7:
        await see(side);
      case 8:
        await side.connect(!side.connected);
      case 9:
        await side.restart(visible: r.nextBool());
        released[side] = 0;
      case 10:
        side.skew = Duration(hours: r.nextInt(97) - 48);
      case 11:
        w.loss[side] = const [0.0, 0.3, 1.0][r.nextInt(3)];
      case 12:
        w.delay = Duration(seconds: const [1, 30, 200][r.nextInt(3)]);
      default:
        break;
    }
    await w.advance(Duration(seconds: r.nextInt(r.nextInt(8) == 0 ? 900 : 60)));
    await waitingTexts();
    await monotonic();
  }

  // Nothing arrives for long: the signs end at the bound, and nothing waits.
  w.loss.clear();
  for (final side in sides) {
    side.skew = Duration.zero;
    await side.connect(true);
  }
  final silent = sides[r.nextInt(2)];
  await silent.other.write();
  await w.advance(const Duration(minutes: 10));
  w.loss[w.mia] = w.loss[w.ben] = 1;
  await w.advance(const Duration(minutes: 10));
  for (var i = 0; i < 12; i++) {
    await silent.show();
    await w.advance(const Duration(seconds: 60));
    await silent.hide();
  }
  expect((await silent.row)!.unanswered, 20, reason: 'seed $seed');
  await silent.service.appVisible(true);
  await see(silent);
  await silent.hide();
  await w.advance(const Duration(minutes: 5));
  expect(silent.service.hasTimer, isFalse, reason: 'seed $seed');

  // Everything works again.
  w
    ..loss.clear()
    ..jitter = false
    ..twice = 0
    ..delay = const Duration(seconds: 1);
  for (final side in sides) {
    side.skew = Duration.zero;
    await side.connect(true);
  }
  await w.advance(const Duration(minutes: 5));
  for (var round = 0; round < 3; round++) {
    for (final side in sides) {
      await side.write();
      await side.show();
    }
    await w.advance(const Duration(seconds: 30));
    for (final side in sides) {
      await see(side);
    }
    await w.advance(const Duration(seconds: 90));
    await waitingTexts();
    await w.advance(const Duration(seconds: 10));
    await monotonic();
  }
  for (final side in sides) {
    for (final id in seen[side]!) {
      expect(
        (await side.other.message(id)).readState,
        1,
        reason: 'seed $seed: ${side.name} saw $id',
      );
    }
  }

  // Chats closed, apps still on screen: the traffic ends.
  for (final side in sides) {
    await side.service.chatHidden(chat);
  }
  await w.advance(const Duration(minutes: 5));
  final count = w.mia.sent.length + w.ben.sent.length;
  await w.advance(const Duration(hours: 1));
  expect(w.mia.sent.length + w.ben.sent.length, count, reason: 'seed $seed');
  for (final side in sides) {
    await side.hide();
  }
  await w.advance(const Duration(minutes: 5));
  for (final side in sides) {
    expect(side.service.hasTimer, isFalse, reason: 'seed $seed');
  }
}
