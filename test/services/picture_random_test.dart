// Both sides of the pictures against each other: a mailbox which loses,
// doubles, reorders, forgets and fills up, with restarts, days offline and
// clock jumps. A failure names its seed.

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/repositories/picture_repository.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';

import '../helpers/picture_pair.dart';

const seeds = 200;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  for (var seed = 0; seed < seeds; seed++) {
    test('seed $seed', () => run(seed));
  }
}

/// At most eight pictures of a side are on their way.
Future<void> places(Pair p, int seed) async {
  for (final side in p.sides) {
    expect(
      (await side.sent).where((s) => s.state == SendState.sending).length,
      lessThanOrEqualTo(picturePlaces),
      reason: 'seed $seed',
    );
  }
}

Future<void> run(int seed) async {
  final p = await Pair.create(seed: seed);
  final r = p.random;
  final jpegs = <Side, List<List<int>>>{p.mia: [], p.ben: []};

  p
    ..jitter = true
    ..twice = 0.1;
  // Some seeds begin with more pictures than there are places.
  if (seed % 4 == 0) {
    for (var i = 0; i < 10; i++) {
      jpegs[p.mia]!.add(await p.mia.sendPicture(100 + r.nextInt(400)));
    }
  }
  var away = 0;
  for (var step = 0; step < 25; step++) {
    final side = p.sides[r.nextInt(2)];
    switch (r.nextInt(12)) {
      case 0 || 1 || 2:
        if (jpegs[side]!.length < 12) {
          final length = 100 + r.nextInt(3 * picturePieceSize());
          jpegs[side]!.add(await side.sendPicture(length, 'p$step'));
        }
      case 3:
        await side.write('t$step');
      case 4:
        await side.connect(!side.connected);
      case 5:
        await side.restart();
      case 6:
        side.skew = Duration(hours: r.nextInt(97) - 48);
      case 7:
        p.loss = const [0.0, 0.3, 0.9][r.nextInt(3)];
      case 8:
        p.delay = Duration(seconds: const [1, 30, 200][r.nextInt(3)]);
      case 9:
        p.capacity = r.nextBool() ? 5 : 1 << 20;
      case 10:
        side.pieceFailure = r.nextBool()
            ? DepositException(DepositStatus.lost)
            : null;
      default:
        // Days away: what waits in the mailbox may expire.
        if (away++ < 2) {
          await side.connect(false);
          await p.advance(Duration(days: 1 + r.nextInt(8)));
        }
    }
    await p.advance(Duration(seconds: r.nextInt(r.nextInt(8) == 0 ? 900 : 60)));
    await places(p, seed);
  }

  // Everything works again.
  p
    ..loss = 0
    ..twice = 0
    ..jitter = false
    ..capacity = 1 << 20
    ..delay = const Duration(seconds: 1);
  for (final side in p.sides) {
    side
      ..skew = Duration.zero
      ..pieceFailure = null;
    await side.connect(true);
  }
  var hours = 0;
  while (!(await p.mia.done && await p.ben.done) && hours < 24 * 25) {
    await p.advance(const Duration(hours: 1));
    await places(p, seed);
    hours++;
  }
  await p.advance(const Duration(days: 2));

  for (final side in p.sides) {
    final sent = await side.sent;
    final why =
        'seed $seed: ${[for (final s in sent) (s.state, s.sent)]} '
        '${[for (final m in await side.rows()) (m.direction, m.status)]}';
    expect(await side.done, isTrue, reason: why);
    expect(sent, hasLength(jpegs[side]!.length), reason: why);
    final expected = jpegs[side]!.map((j) => j.join(',')).toSet();
    final arrived = <String>{};
    for (final row in await side.other.pictures(outgoing: false)) {
      expect(row.state, PictureState.complete, reason: why);
      final bytes = await side.other
          .file(row.id, outgoing: false)
          .readAsBytes();
      expect(
        bytes,
        await side.file(row.id, outgoing: true).readAsBytes(),
        reason: why,
      );
      arrived.add(bytes.join(','));
    }
    expect(arrived, expected, reason: why);
    // Every place is free and no timer is left.
    expect(
      sent.where((s) => s.state == SendState.sending),
      isEmpty,
      reason: why,
    );
    expect(side.service.hasTimer, isFalse, reason: why);
    // Deposits and reports end; a way which fails is tried at most every 30
    // minutes, but for the start of each row of failures.
    expect(side.failed, lessThan(p.time.inMinutes ~/ 30 + 100), reason: why);
    for (final row in sent) {
      expect(
        side.pieces[row.id] ?? 0,
        lessThanOrEqualTo(12 * row.pieceCount + 40),
        reason: why,
      );
    }
    expect(side.sentReports, lessThan(200), reason: why);
  }
}
