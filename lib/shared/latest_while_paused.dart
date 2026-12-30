import 'dart:async';

/// [source] for a listener who only needs the current value. A paused
/// subscription to a broadcast stream keeps every event until it is resumed,
/// and a covered page pauses its providers. Here [source] stays unpaused and
/// only the newest event, value or error, waits.
Stream<T> latestWhilePaused<T>(Stream<T> source) {
  late final StreamController<T> controller;
  StreamSubscription<T>? subscription;
  void Function()? waiting;
  void deliver() {
    final event = waiting;
    waiting = null;
    event?.call();
  }

  void forward(void Function() event) {
    waiting = event;
    if (!controller.isPaused) deliver();
  }

  controller = StreamController<T>(
    onListen: () {
      subscription = source.listen(
        (value) => forward(() => controller.add(value)),
        onError: (Object error, StackTrace stack) =>
            forward(() => controller.addError(error, stack)),
        onDone: () {
          // A paused controller keeps it, ahead of the end.
          deliver();
          controller.close();
        },
      );
    },
    onResume: deliver,
    onCancel: () async {
      final sub = subscription;
      subscription = null;
      await sub?.cancel();
    },
  );
  return controller.stream;
}
