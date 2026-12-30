import 'dart:typed_data';

import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';
import 'package:test/test.dart';

import '../helpers/scripted_socket.dart';
import '../helpers/wait_for.dart';

class _Node extends ScriptedSocket {
  int pongs = 0;

  @override
  void onSingleByte(int command) {
    if (command == 6) pongs++;
  }
}

const int _max = ActivePeer.maxPacketBytes;

List<int> _header(int command, int length) => [
  command,
  ...(ByteData(4)..setInt32(0, length)).buffer.asUint8List(),
];

void main() {
  setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
  tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

  Future<(ActivePeer, _Node, List<int>)> connect() async {
    final node = _Node();
    final keys = await KeyPair.generate();
    final answers = <int>[];
    final peer = ActivePeer(
      address: 'scripted:1',
      selfNodeId: NodeId.fromPublicKey(keys),
      selfKeys: keys,
      socketFactory: (h, p) async => node,
      onStatusChange: (_) {},
      onDisconnect: () {},
    )..onCommandResponse = (_, payload) => answers.add(payload.length);
    addTearDown(peer.disconnect);
    await peer.connect();
    await waitFor(() => peer.isHandshakeVerified);
    return (peer, node, answers);
  }

  test('the limit is 1 MiB', () => expect(_max, 1048576));

  // one of each kind: the peer list, a command the client ignores, an answer
  for (final (kind, command) in [
    ('a peer list', 8),
    ('an ignored command', 120),
    ('an answer', 153),
  ]) {
    group(kind, () {
      test('of exactly the limit is read', () async {
        final (peer, node, answers) = await connect();

        node.reply([..._header(command, _max), ...Uint8List(_max), 5]);

        // the ping behind it is answered, so the payload was taken whole
        await waitFor(() => node.pongs == 1);
        expect(peer.isDisconnected, isFalse);
        expect(answers, command == 153 ? [_max] : isEmpty);
      });

      for (final length in [_max + 1, -1]) {
        test('naming $length bytes closes on the header alone', () async {
          final (peer, node, answers) = await connect();

          node.reply(_header(command, length));

          await waitFor(() => peer.isDisconnected);
          expect(peer.disconnectReason, startsWith('buffer_error'));
          expect(answers, isEmpty);
        });
      }
    });
  }
}
