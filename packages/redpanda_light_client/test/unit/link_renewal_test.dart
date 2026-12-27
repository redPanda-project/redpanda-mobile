/// When and in which order connections are made anew after a new policy.
library;

import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/network/v24/link_renewal.dart';
import 'package:redpanda_light_client/src/network/v24/link_terms.dart';
import 'package:test/test.dart';

import '../helpers/fake_time.dart';

/// Draws [number] every time.
class _Draw implements RandomSource {
  int number = 0;

  @override
  Uint8List bytes(int length) =>
      (ByteData(4)..setUint32(0, number)).buffer.asUint8List();
}

class _Connection {
  _Connection(this.address, [this.reason]);

  final String address;
  RenewalReason? reason;
  bool alive = true;
  bool idle = true;
  bool retired = false;
  bool replaced = false;
}

class _Rig {
  final FakeTime time = FakeTime(DateTime(2027));
  final _Draw draw = _Draw();
  int epoch = 2;

  /// The addresses replaced, in order.
  final List<String> replaced = [];

  late final LinkRenewal<_Connection> renewal = LinkRenewal(
    now: time.clock,
    createTimer: time.create,
    random: draw,
    epoch: () => epoch,
    judge: (c) => c.reason,
    addressOf: (c) => c.address,
    alive: (c) => c.alive,
    idle: (c) => c.idle,
    retire: (c) => c.retired = true,
    replace: (c) {
      c.replaced = true;
      c.alive = false;
      replaced.add(c.address);
    },
  );

  Future<void> seconds(num seconds) =>
      time.advance(Duration(milliseconds: (seconds * 1000).round()));

  /// The new connection of [old] stands.
  Future<_Connection> back(_Connection old, [RenewalReason? reason]) async {
    final next = _Connection(old.address, reason);
    renewal.consider(next);
    await time.advance(Duration.zero);
    return next;
  }
}

void main() {
  for (final MapEntry(key: reason, value: (earliest, latest)) in const {
    RenewalReason.suiteRefused: (5, 20),
    RenewalReason.signaturesRefused: (65, 80),
    RenewalReason.suitePreference: (10, 120),
  }.entries) {
    for (final (number, seconds) in [
      (0, earliest),
      ((latest - earliest) * 1000, latest),
      // one millisecond more is the earliest moment again
      ((latest - earliest) * 1000 + 1, earliest),
    ]) {
      test('${reason.name} draws $number: due after $seconds s', () async {
        final rig = _Rig()..draw.number = number;
        final connection = _Connection('a', reason);
        rig.renewal.consider(connection);
        await rig.seconds(seconds - 0.001);
        expect(connection.retired, isFalse);
        await rig.seconds(0.001);
        expect(connection.replaced, isTrue);
      });
    }
  }

  test('a connection the policy leaves alone is not renewed', () async {
    final rig = _Rig();
    final connection = _Connection('a');
    rig.renewal.consider(connection);
    await rig.seconds(600);
    expect(connection.retired, isFalse);
  });

  test('a reason that is gone by then renews nothing', () async {
    final rig = _Rig();
    final connection = _Connection('a', RenewalReason.suiteRefused);
    rig.renewal.consider(connection);
    await rig.seconds(1);
    connection.reason = null;
    await rig.seconds(600);
    expect(connection.retired, isFalse);
  });

  test('the drawn time stays when the policy changes again', () async {
    final rig = _Rig();
    final connection = _Connection('a', RenewalReason.suitePreference);
    rig.renewal.consider(connection);
    await rig.seconds(9);
    rig.renewal.consider(connection);
    await rig.seconds(1);
    expect(connection.replaced, isTrue);
  });

  test('what is under way is finished first', () async {
    final rig = _Rig();
    final connection = _Connection('a', RenewalReason.suiteRefused)
      ..idle = false;
    rig.renewal.consider(connection);
    await rig.seconds(5);
    expect(connection.retired, isTrue);
    await rig.seconds(3);
    expect(connection.replaced, isFalse);
    connection.idle = true;
    await rig.seconds(0.25);
    expect(connection.replaced, isTrue);
  });

  test('but for 10 s at most', () async {
    final rig = _Rig();
    final connection = _Connection('a', RenewalReason.suiteRefused)
      ..idle = false;
    rig.renewal.consider(connection);
    await rig.seconds(14.9);
    expect(connection.replaced, isFalse);
    await rig.seconds(0.1);
    expect(connection.replaced, isTrue);
  });

  test('one at a time: the next when the previous stands again', () async {
    final rig = _Rig();
    final connections = [
      for (var i = 0; i < 5; i++) _Connection('$i', RenewalReason.suiteRefused),
    ];
    connections.forEach(rig.renewal.consider);
    await rig.seconds(5);
    expect(rig.replaced, ['0']);
    expect(connections[1].retired, isFalse);
    await rig.back(connections[0]);
    expect(rig.replaced, ['0', '1']);
    // another address coming up does not count
    await rig.back(connections[4]);
    expect(rig.replaced, ['0', '1']);
  });

  test('the next after 15 s if the previous does not come back', () async {
    final rig = _Rig();
    rig.renewal.consider(_Connection('a', RenewalReason.suiteRefused));
    rig.renewal.consider(_Connection('b', RenewalReason.suiteRefused));
    await rig.seconds(19.9);
    expect(rig.replaced, ['a']);
    await rig.seconds(0.1);
    expect(rig.replaced, ['a', 'b']);
  });

  test('one that is lost while draining is not replaced', () async {
    final rig = _Rig();
    final connection = _Connection('a', RenewalReason.suiteRefused)
      ..idle = false;
    rig.renewal.consider(connection);
    await rig.seconds(6);
    connection.alive = false;
    await rig.seconds(1);
    expect(connection.replaced, isFalse);
  });

  test('for another first choice twice per address and epoch', () async {
    final rig = _Rig();
    var connection = _Connection('a', RenewalReason.suitePreference);
    rig.renewal.consider(connection);
    for (var i = 0; i < 5; i++) {
      await rig.seconds(30);
      connection = await rig.back(connection, RenewalReason.suitePreference);
    }
    expect(rig.replaced, ['a', 'a']);

    // another address, and another epoch, count anew
    rig.renewal.consider(_Connection('b', RenewalReason.suitePreference));
    await rig.seconds(30);
    expect(rig.replaced, ['a', 'a', 'b']);
    rig.epoch = 3;
    rig.renewal.consider(_Connection('a', RenewalReason.suitePreference));
    await rig.seconds(30);
    expect(rig.replaced, ['a', 'a', 'b', 'a']);
  });

  test('after closing nothing is renewed', () async {
    final rig = _Rig();
    final connection = _Connection('a', RenewalReason.suiteRefused);
    rig.renewal.consider(connection);
    rig.renewal.close();
    await rig.seconds(600);
    expect(connection.retired, isFalse);
  });
}
