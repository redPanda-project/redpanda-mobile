import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/shared/latest_while_paused.dart';

void main() {
  /// What a listener gets that is paused while [events] happen.
  Future<List<Object>> afterPause(
    void Function(StreamController<int> source) events,
  ) async {
    final source = StreamController<int>(sync: true);
    final got = <Object>[];
    final subscription = latestWhilePaused(source.stream).listen(
      got.add,
      onError: (Object e) => got.add('error $e'),
      onDone: () => got.add('done'),
    );
    subscription.pause();
    events(source);
    subscription.resume();
    await pumpEventQueue();
    await subscription.cancel();
    return got;
  }

  test('a value held back is not lost when the source closes', () async {
    final got = await afterPause(
      (source) => source
        ..add(1)
        ..add(2)
        ..close(),
    );
    expect(got, [2, 'done']);
  });

  test('a value held back does not arrive after a later error', () async {
    final got = await afterPause(
      (source) => source
        ..add(1)
        ..addError('gone'),
    );
    expect(got, ['error gone']);
  });
}
