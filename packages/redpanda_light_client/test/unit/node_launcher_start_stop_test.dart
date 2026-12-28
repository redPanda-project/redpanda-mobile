import 'dart:async';
import 'dart:io';

import 'package:test/test.dart';

import '../e2e/redpanda_node_launcher.dart';

/// A node that only records what the launcher helpers do with it.
class _FakeNode implements RedPandaNodeLauncher {
  _FakeNode(this.name, this.log, {this.startError, this.stopError});

  final String name;
  final List<String> log;
  final Object? startError;
  final Object? stopError;
  final started = Completer<void>();
  final stopped = Completer<void>();

  // The helpers use nothing but start() and stop().
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<void> start() async {
    log.add('start $name');
    await started.future;
    if (startError != null) throw startError!;
    log.add('ready $name');
  }

  @override
  Future<void> stop({bool keepData = false}) async {
    log.add('stop $name');
    await stopped.future;
    if (stopError != null) throw stopError!;
  }
}

/// Lets all pending microtasks and zero timers run.
Future<void> _settle() => Future<void>.delayed(Duration.zero);

bool _hasJava() {
  try {
    return Process.runSync('java', ['-version']).exitCode == 0;
  } on ProcessException {
    return false;
  }
}

void main() {
  test('startNodes starts one node after the other, in list order', () async {
    final log = <String>[];
    final nodes = [
      for (final n in ['a', 'b', 'c']) _FakeNode(n, log),
    ];
    final done = startNodes(nodes);
    await _settle();
    expect(log, ['start a']);

    nodes[0].started.complete();
    await _settle();
    expect(log, ['start a', 'ready a', 'start b']);

    nodes[1].started.complete();
    await _settle();
    expect(log, ['start a', 'ready a', 'start b', 'ready b', 'start c']);

    nodes[2].started.complete();
    await done;
  });

  test('a failed start stops every node and starts no further one', () async {
    final log = <String>[];
    final nodes = [
      _FakeNode('a', log),
      _FakeNode('b', log, startError: StateError('b is broken')),
      _FakeNode('c', log),
    ];
    for (final node in nodes) {
      node.started.complete();
      node.stopped.complete();
    }
    await expectLater(startNodes(nodes), throwsStateError);
    expect(log, [
      'start a',
      'ready a',
      'start b',
      'stop a',
      'stop b',
      'stop c',
    ]);
  });

  test(
    'stopNodes stops all at once and throws after all have stopped',
    () async {
      final log = <String>[];
      final nodes = [
        _FakeNode('a', log, stopError: StateError('a does not stop')),
        _FakeNode('b', log),
      ];
      Object? error;
      var finished = false;
      final done = stopNodes(nodes)
          .catchError((Object e) {
            error = e;
          })
          .whenComplete(() => finished = true);
      await _settle();
      expect(log, ['stop a', 'stop b']);

      nodes[0].stopped.complete();
      await _settle();
      expect(finished, isFalse, reason: 'b is still stopping');

      nodes[1].stopped.complete();
      await done;
      expect(error, isA<StateError>());
    },
  );

  // Without a running process: what kill() and stop() leave on disk.
  test('kill removes the working directory, stop can keep it', () async {
    Set<String> workingDirs() => {
      for (final dir in Directory.systemTemp.listSync())
        if (dir.path.split('/').last.startsWith('redpanda_node_21951'))
          dir.path,
    };
    final before = workingDirs();
    final node = RedPandaNodeLauncher(port: 21951);
    addTearDown(node.stop);
    final own = workingDirs().difference(before);
    expect(own, hasLength(1));

    await node.stop(keepData: true);
    expect(Directory(own.single).existsSync(), isTrue);

    await node.kill();
    expect(Directory(own.single).existsSync(), isFalse);
  });

  test(
    'a node process that ends is reported at once, with its output',
    () async {
      final dir = Directory.systemTemp.createTempSync('not_a_jar');
      addTearDown(() => dir.deleteSync(recursive: true));
      final jar = File('${dir.path}/broken.jar')..writeAsStringSync('no jar');
      final node = RedPandaNodeLauncher(
        port: 21950,
        jar: jar.path,
        protocol24: false,
      );
      addTearDown(node.stop);

      final elapsed = Stopwatch()..start();
      await expectLater(
        node.start(),
        throwsA(
          isA<Exception>().having(
            (e) => '$e',
            'message',
            allOf(
              contains('port 21950'),
              contains('the process exited with code 1'),
              contains('waiting for the line'),
              contains('broken.jar'),
            ),
          ),
        ),
      );
      // Far below the 60 s a node gets to become ready.
      expect(elapsed.elapsed, lessThan(const Duration(seconds: 30)));
    },
    skip: _hasJava() ? null : 'no java on PATH',
  );
}
