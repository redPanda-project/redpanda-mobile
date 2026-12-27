/// The wire between a protocol-24 client and the small node of `node24.dart`,
/// without a network.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'node24.dart';

class Socket24 implements Socket {
  Socket24(this.node, {this.remote = '10.0.0.1', this.peerPort = 1});

  final Node24 node;

  /// What the socket says the other end is.
  final String remote;
  final int peerPort;

  /// The node reads nothing while true.
  bool deaf = false;

  /// Instead of the node's answer to the first bytes of the client.
  List<int>? firstAnswer;

  /// Everything the client has written.
  final List<int> written = [];

  bool destroyed = false;

  /// While set, a flush does not complete before it does: the node does not
  /// take the bytes.
  Completer<void>? stall;

  /// Completed with an error, a write has failed.
  final Completer<void> writeError = Completer();

  bool _answered = false;
  bool _flushing = false;

  /// Whether the client has stopped reading.
  bool get paused => _incoming.isPaused;
  Future<void> _work = Future.value();
  final StreamController<Uint8List> _incoming = StreamController();

  /// Bytes to the client.
  void reply(List<int> bytes) {
    if (!_incoming.isClosed && bytes.isNotEmpty) {
      _incoming.add(Uint8List.fromList(bytes));
    }
  }

  /// A traffic frame of the node.
  Future<void> send(int type, [List<int> body = const []]) async =>
      reply(await node.send(type, body));

  /// The node drops the connection.
  void drop() => _incoming.close();

  @override
  void add(List<int> data) {
    // as a socket does
    if (_flushing) throw StateError('add while flushing');
    written.addAll(data);
    if (deaf) return;
    final first = firstAnswer;
    if (first != null) {
      if (!_answered) {
        _answered = true;
        reply(first);
      }
      return;
    }
    final bytes = Uint8List.fromList(data);
    _work = _work.then((_) async => reply(await node.receive(bytes)));
  }

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _incoming.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  Future<void> flush() {
    _flushing = true;
    return (stall?.future ?? Future<void>.value()).whenComplete(
      () => _flushing = false,
    );
  }

  @override
  Future<void> get done => writeError.future;

  @override
  bool setOption(SocketOption option, bool enabled) => true;

  @override
  InternetAddress get remoteAddress => InternetAddress(remote);

  @override
  int get remotePort => peerPort;

  @override
  void destroy() {
    destroyed = true;
    _incoming.close();
  }

  @override
  Future<void> close() async => destroy();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
