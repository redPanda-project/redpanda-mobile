import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:redpanda_light_client/src/generated/outbound.pb.dart';

/// The node's end of a plaintext protocol 22 connection
/// (`ActivePeer.plaintextTransportForTesting`): answers the client's hello and
/// splits what the client writes into commands, however the bytes are chunked.
/// What the node answers is up to the test: set [onCommandFrame] or override
/// [onFrame].
class ScriptedSocket implements Socket {
  ScriptedSocket({this.nodeIdByte = 0, this.acksSubscribe = false});

  /// First byte of the node id in the node's hello (the others are zero).
  final int nodeIdByte;

  /// True: subscribe requests (159) are answered with OK and not reported.
  final bool acksSubscribe;

  /// Called for every complete [cmd][len][payload] frame the client sends.
  /// Only [onFrame] of this class calls it: a subclass that overrides
  /// [onFrame] does not run it unless it passes the frame to super.
  void Function(int command, Uint8List payload)? onCommandFrame;

  /// Commands followed by [4 length][protobuf]. A new one must be added here:
  /// any command not handled by [add] counts as a single byte, so its length
  /// and payload would be read as further commands.
  static const Set<int> _framedCommands = {
    8, 120, 121, 122, 130, 141, 142, 150, 152, 156, 159, //
  };

  var _incoming = StreamController<Uint8List>();
  final List<int> _buffer = [];
  bool _helloAnswered = false;

  /// Identifies the current connection; [reopen] replaces it.
  Object get connection => _incoming;

  /// Accepts a new connection if the last one is gone.
  void reopen() {
    if (!_incoming.isClosed) return;
    _incoming = StreamController<Uint8List>();
    _buffer.clear();
    _helloAnswered = false;
  }

  /// Injects node → client bytes.
  void reply(List<int> data) {
    if (!_incoming.isClosed) _incoming.add(Uint8List.fromList(data));
  }

  /// Injects a [cmd][len][protobuf] frame.
  void replyCommand(int command, List<int> protobufBytes) {
    final length = ByteData(4)..setInt32(0, protobufBytes.length);
    reply([command, ...length.buffer.asUint8List(), ...protobufBytes]);
  }

  /// A complete frame of the client.
  void onFrame(int command, Uint8List payload) {
    if (acksSubscribe && command == 159) {
      replyCommand(
        160,
        (SubscribeResponse()..status = Status.OK).writeToBuffer(),
      );
    } else {
      onCommandFrame?.call(command, payload);
    }
  }

  /// A command without a body (request public key, ping, ...).
  void onSingleByte(int command) {}

  /// The node drops the connection (not the client).
  void dropFromNodeSide() => _incoming.close();

  @override
  void add(List<int> data) {
    _buffer.addAll(data);
    if (!_helloAnswered) {
      // MAGIC(4) + VER(1) + TYPE(1) + NODEID(20) + PORT(4), both ways.
      if (_buffer.length < 30) return;
      _buffer.removeRange(0, 30);
      _helloAnswered = true;
      reply([
        ...'k3gV'.codeUnits,
        22,
        0,
        ...Uint8List(20)..[0] = nodeIdByte,
        ...Uint8List(4),
      ]);
    }
    while (_buffer.isNotEmpty) {
      final command = _buffer.first;
      if (command == 3) {
        // ACTIVATE_ENCRYPTION carries 32 random bytes without a length; read
        // as commands they would swallow the ones that follow.
        if (_buffer.length < 33) return;
        _buffer.removeRange(0, 33);
      } else if (_framedCommands.contains(command)) {
        if (_buffer.length < 5) return;
        final length = ByteData.sublistView(
          Uint8List.fromList(_buffer.sublist(1, 5)),
        ).getInt32(0);
        if (_buffer.length < 5 + length) return;
        final payload = Uint8List.fromList(_buffer.sublist(5, 5 + length));
        _buffer.removeRange(0, 5 + length);
        onFrame(command, payload);
      } else {
        _buffer.removeAt(0);
        onSingleByte(command);
      }
    }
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
  Future<void> get done => Completer<void>().future;

  @override
  bool setOption(SocketOption option, bool enabled) => true;

  @override
  void destroy() => _incoming.close();

  @override
  Future<void> close() async => _incoming.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
