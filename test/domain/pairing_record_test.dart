import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/domain/pairing_record.dart';

void main() {
  test('the wait doubles from 10 seconds up to a day', () {
    for (final (sends, seconds) in [
      (0, 10),
      (1, 10),
      (2, 20),
      (3, 40),
      (4, 80),
      (14, 81920),
      (15, 86400),
      (500, 86400),
    ]) {
      expect(pairingDelay(sends), Duration(seconds: seconds), reason: '$sends');
    }
  });

  test('when a repeat is due', () {
    final sentAt = DateTime(2026, 6, 1);
    // sends, seconds since the last one, sign of life, due
    for (final (sends, since, sign, due) in [
      (1, 9, false, false),
      (1, 10, false, true),
      (3, 39, false, false),
      (3, 40, false, true),
      (3, 9, true, false),
      (3, 10, true, true),
      (29, 86400, false, true),
      (30, 864000, false, false),
      (30, 10, true, true),
      (500, 9, true, false),
      (30, -1, false, true),
    ]) {
      expect(
        pairingSendDue(
          sends: sends,
          sentAt: sentAt,
          now: sentAt.add(Duration(seconds: since)),
          signOfLife: sign,
        ),
        due,
        reason: '$sends sends, $since s, sign $sign',
      );
    }
    expect(
      pairingSendDue(sends: 0, sentAt: null, now: sentAt, signOfLife: false),
      isTrue,
    );
  });
}
