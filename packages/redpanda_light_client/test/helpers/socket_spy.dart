/// A socket that notes what the client writes to it.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

class SocketSpy implements Socket {
  SocketSpy(this._socket);

  final Socket _socket;

  /// The type bytes of the protocol-24 frames written, one per write.
  final List<int> types = [];

  bool destroyed = false;

  @override
  void add(List<int> data) {
    // a protocol-24 frame is written in one call
    types.add(data.first);
    _socket.add(data);
  }

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _socket.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  Future<void> get done => _socket.done;

  @override
  bool setOption(SocketOption option, bool enabled) =>
      _socket.setOption(option, enabled);

  @override
  InternetAddress get remoteAddress => _socket.remoteAddress;

  @override
  int get remotePort => _socket.remotePort;

  @override
  void destroy() {
    destroyed = true;
    _socket.destroy();
  }

  @override
  Future<void> close() async => destroy();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
