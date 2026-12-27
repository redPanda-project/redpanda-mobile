/// A clock and timers that move only when a test says so.
library;

import 'dart:async';

import 'package:test/test.dart';

class FakeTime {
  FakeTime(this.now);

  DateTime now;
  final List<FakeTimer> _timers = [];

  DateTime clock() => now;

  Timer create(Duration wait, void Function() callback) {
    final timer = FakeTimer(wait, now.add(wait), callback);
    _timers.add(timer);
    return timer;
  }

  /// The waits of all timers that are still to fire.
  List<Duration> get pending => [
    for (final timer in _timers)
      if (timer.isActive) timer.wait,
  ];

  /// Lets [time] pass, firing what is due on the way, in order.
  Future<void> advance(Duration time) async {
    final end = now.add(time);
    while (true) {
      await pumpEventQueue();
      final due =
          _timers.where((t) => t.isActive && !t.at.isAfter(end)).toList()
            ..sort((a, b) => a.at.compareTo(b.at));
      if (due.isEmpty) break;
      now = due.first.at;
      due.first.fire();
    }
    now = end;
    await pumpEventQueue();
  }

  /// Fires every timer without moving the clock.
  Future<void> fire() async {
    for (final timer in [..._timers]) {
      if (timer.isActive) timer.fire();
    }
    await pumpEventQueue();
  }

  /// The clock jumps, as after a suspension: what is overdue fires once, late.
  Future<void> jump(Duration time) async {
    now = now.add(time);
    for (final timer in [..._timers]) {
      if (timer.isActive && !timer.at.isAfter(now)) timer.fire();
    }
    await pumpEventQueue();
  }
}

class FakeTimer implements Timer {
  FakeTimer(this.wait, this.at, this._callback);

  final Duration wait;
  final DateTime at;
  final void Function() _callback;

  @override
  bool isActive = true;

  void fire() {
    isActive = false;
    _callback();
  }

  @override
  void cancel() => isActive = false;

  @override
  int get tick => 0;
}
