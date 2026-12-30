import 'dart:async';

/// [source] for a listener who only needs the current value. A paused
/// subscription to a broadcast stream keeps every event until it is resumed,
/// and a covered page pauses its providers. Here [source] stays unpaused and
/// only the newest event waits.
Stream<T> latestWhilePaused<T>(Stream<T> source) {
  late final StreamController<T> controller;
  StreamSubscription<T>? subscription;
  (T,)? waiting;
  controller = StreamController<T>(
    onListen: () {
      subscription = source.listen(
        (event) {
          if (controller.isPaused) {
            waiting = (event,);
          } else {
            controller.add(event);
          }
        },
        onError: controller.addError,
        onDone: controller.close,
      );
    },
    onResume: () {
      if (waiting case (final event,)) {
        waiting = null;
        controller.add(event);
      }
    },
    onCancel: () async {
      final sub = subscription;
      subscription = null;
      await sub?.cancel();
    },
  );
  return controller.stream;
}
