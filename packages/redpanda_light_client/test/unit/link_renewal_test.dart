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
    elapsed: () => time.now.difference(DateTime(2027)),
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
      for (var i = 0; i < 5; i++)
        _Connection('$i', RenewalReason.suitePreference),
    ];
    connections.forEach(rig.renewal.consider);
    await rig.seconds(10);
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
    rig.renewal.consider(_Connection('a', RenewalReason.suitePreference));
    rig.renewal.consider(_Connection('b', RenewalReason.suitePreference));
    await rig.seconds(24.9);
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

  for (final (number, retired, gone) in [(0, 5, 15), (15000, 20, 20)]) {
    test('refused suites wait for nobody: due after $retired s, gone after '
        '$gone s at the latest', () async {
      final rig = _Rig()..draw.number = number;
      final connections = [
        for (var i = 0; i < 5; i++)
          _Connection('$i', RenewalReason.suiteRefused)..idle = false,
      ];
      rig.renewal.policyChanged();
      connections.forEach(rig.renewal.consider);
      await rig.seconds(retired - 0.001);
      expect(connections.where((c) => c.retired), isEmpty);
      await rig.seconds(0.001);
      expect(connections.where((c) => c.retired), hasLength(5));
      await rig.seconds(gone - retired);
      expect(rig.replaced, ['0', '1', '2', '3', '4']);
    });
  }

  test('a refused suite is finished within the 20 s only', () async {
    // due after 19 s, which leaves one
    final rig = _Rig()..draw.number = 14000;
    final connection = _Connection('a', RenewalReason.suiteRefused)
      ..idle = false;
    rig.renewal.policyChanged();
    rig.renewal.consider(connection);
    await rig.seconds(19.9);
    expect(connection.retired, isTrue);
    expect(connection.replaced, isFalse);
    await rig.seconds(0.1);
    expect(connection.replaced, isTrue);
  });

  test('one that stands after the change has no more time', () async {
    final rig = _Rig()..draw.number = 15000;
    rig.renewal.policyChanged();
    await rig.seconds(8);
    final connection = _Connection('a', RenewalReason.suiteRefused);
    rig.renewal.consider(connection);
    await rig.seconds(11.9);
    expect(connection.replaced, isFalse);
    await rig.seconds(0.1);
    expect(connection.replaced, isTrue);
  });

  test('a suite refused while the connection waits for its turn', () async {
    final rig = _Rig();
    final first = _Connection('a', RenewalReason.suitePreference)..idle = false;
    final second = _Connection('b', RenewalReason.suitePreference);
    rig.renewal.consider(first);
    rig.renewal.consider(second);
    await rig.seconds(10);
    expect(first.retired, isTrue);
    second.reason = RenewalReason.suiteRefused;
    rig.renewal.consider(second);
    await rig.seconds(5);
    expect(rig.replaced, ['b']);
  });

  test('a refused one gives up its turn', () async {
    final rig = _Rig();
    final first = _Connection('a', RenewalReason.suitePreference)..idle = false;
    final second = _Connection('b', RenewalReason.suitePreference);
    rig.renewal.consider(first);
    rig.renewal.consider(second);
    await rig.seconds(10);
    second.reason = RenewalReason.suiteRefused;
    rig.draw.number = 15000;
    rig.renewal.consider(second);
    first.idle = true;
    await rig.seconds(0.25);
    await rig.back(first);
    expect(second.retired, isFalse);
    await rig.seconds(20);
    expect(rig.replaced, ['a', 'b']);
  });

  test('another reason draws another time', () async {
    final rig = _Rig()..draw.number = 110000;
    final connection = _Connection('a', RenewalReason.suitePreference);
    rig.renewal.consider(connection);
    await rig.seconds(1);
    connection.reason = RenewalReason.suiteRefused;
    rig.renewal.consider(connection);
    await rig.seconds(20);
    expect(connection.replaced, isTrue);
  });

  test('the 10 s are counted in checks, not read off the clock', () async {
    final rig = _Rig();
    final connection = _Connection('a', RenewalReason.suitePreference)
      ..idle = false;
    rig.renewal.consider(connection);
    await rig.seconds(10);
    expect(connection.retired, isTrue);
    rig.time.now = rig.time.now.subtract(const Duration(hours: 1));
    for (var check = 0; check < 39; check++) {
      await rig.time.fire();
    }
    expect(connection.replaced, isFalse);
    await rig.time.fire();
    expect(connection.replaced, isTrue);
  });

  test('closing stops what is under way', () async {
    final rig = _Rig();
    final connections = [
      _Connection('a', RenewalReason.suitePreference)..idle = false,
      _Connection('b', RenewalReason.suiteRefused)..idle = false,
    ];
    connections.forEach(rig.renewal.consider);
    await rig.seconds(11);
    expect(connections.where((c) => c.retired), hasLength(2));
    rig.renewal.close();
    expect(rig.time.pending, isEmpty);
    rig.renewal.consider(_Connection('c', RenewalReason.suiteRefused));
    expect(rig.time.pending, isEmpty);
    await rig.seconds(600);
    expect(rig.replaced, isEmpty);
  });

  test('the 15 s of one that is back do not end the next', () async {
    final rig = _Rig();
    final connections = [
      for (var i = 0; i < 3; i++)
        _Connection('$i', RenewalReason.suitePreference),
    ];
    connections.forEach(rig.renewal.consider);
    await rig.seconds(11);
    await rig.back(connections[0]);
    expect(rig.replaced, ['0', '1']);
    // 15 s after the first was replaced
    await rig.seconds(14.5);
    expect(connections[2].retired, isFalse);
    await rig.seconds(0.5);
    expect(connections[2].retired, isTrue);
  });

  test('one that is lost while it waits takes no turn', () async {
    final rig = _Rig();
    final connections = [
      for (var i = 0; i < 3; i++)
        _Connection('$i', RenewalReason.suitePreference),
    ];
    connections.forEach(rig.renewal.consider);
    await rig.seconds(10);
    connections[1].alive = false;
    await rig.back(connections[0]);
    expect(rig.replaced, ['0', '2']);
    expect(connections[1].retired, isFalse);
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
