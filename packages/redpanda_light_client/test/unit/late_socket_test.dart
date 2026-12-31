import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';
import 'package:test/test.dart';

/// Records what is done with it.
class _RecordingSocket implements Socket {
  bool destroyed = false;
  final List<int> written = [];

  @override
  Future<void> get done => Completer<void>().future;

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => const Stream<Uint8List>.empty().listen(onData);

  @override
  void add(List<int> data) => written.addAll(data);

  @override
  void destroy() => destroyed = true;

  @override
  bool setOption(SocketOption option, bool enabled) => true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('a socket which arrives after the peer was given up is destroyed and '
      'nothing is written to it', () async {
    final keys = await KeyPair.generate();
    final dial = Completer<Socket>();
    final peer = ActivePeer(
      address: '127.0.0.1:5100',
      selfNodeId: NodeId.fromPublicKey(keys),
      selfKeys: keys,
      socketFactory: (_, _) => dial.future,
      onStatusChange: (_) {},
      onDisconnect: () {},
    );
    final connecting = peer.connect();
    await peer.disconnect();

    final socket = _RecordingSocket();
    dial.complete(socket);
    await connecting;

    expect(socket.destroyed, isTrue);
    expect(socket.written, isEmpty);
  });
}
