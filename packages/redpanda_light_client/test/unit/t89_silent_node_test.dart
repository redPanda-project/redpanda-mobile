import 'dart:async';
import 'dart:io';

import 'package:redpanda_light_client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';
import 'package:test/test.dart';

/// T89(b): reproduction of `client never connected to the node`.
///
/// A "node" that accepts the TCP connection and then says nothing used to wedge
/// the client permanently. `ActivePeer` had a dial timeout but no handshake
/// timeout, and a TCP-connected-but-unverified peer is not `isDisconnected`
/// (that wants `_socket == null` *and* `_isDisconnecting`), so
/// `RedPandaLightClient._runConnectionCheck` neither reaped the entry nor
/// re-dialled its address — the slot in `_peers` was taken. With a single known
/// peer, the configuration the emulator gate runs, the client sat on that one
/// silent socket forever at `connecting` and the gate reported "client never
/// connected to the node" three minutes later, with no evidence of why.
///
/// Measured against this server before the fix: 1 accepted connection in 45 s
/// and status stuck at `connecting`. With `ActivePeer.handshakeTimeout` the
/// dead connection is dropped, the address goes back into the normal retry
/// backoff and the client keeps trying.
void main() {
  const handshakeTimeout = Duration(seconds: 2);

  test(
    'a node that never sends its handshake does not wedge the client',
    () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      final accepted = <Socket>[];
      // Accept and stay silent — no handshake header, and crucially no close
      // either, which is what a node with a wedged selector (or a link that ate
      // the FIN) looks like from here. The sockets are destroyed in the
      // teardown, not on accept: the point of the test is that they stay open
      // (Copilot review).
      server.listen(accepted.add);
      addTearDown(() {
        for (final socket in accepted) {
          socket.destroy();
        }
      });

      final keys = await KeyPair.generate();
      final client = RedPandaLightClient(
        selfNodeId: NodeId.fromPublicKey(keys),
        selfKeys: keys,
        seeds: const [],
        // Shorter than the default, which the second test pins.
        handshakeTimeout: handshakeTimeout,
      );
      addTearDown(client.disconnect);
      await client.addPeer('127.0.0.1:${server.port}');
      await client.connect();

      // Needed: one handshake timeout, the retry backoff (2 s) and a
      // connection-check tick (3 s). The budget leaves room for a loaded host,
      // the test ends as soon as the client re-dials.
      const budget = Duration(seconds: 25);
      final watch = Stopwatch()..start();
      while (accepted.length < 2 && watch.elapsed < budget) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }

      expect(
        accepted.length,
        greaterThan(1),
        reason:
            'the client must give up on the silent connection and re-dial; '
            'exactly one accepted connection is the T89b wedge',
      );
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test('the timeout is looser than the node-side handshake reaper', () async {
    // Also pins the client's other defaults that tests shorten.
    // PeerJobs.HANDSHAKE_TIMEOUT_MS = 10 s: the node should be the one to end a
    // handshake it cannot finish, this is only the backstop for when its close
    // never reaches us.
    expect(
      ActivePeer.handshakeTimeout,
      greaterThan(const Duration(seconds: 10)),
    );
    // And it is the one a client uses.
    final keys = await KeyPair.generate();
    final client = RedPandaLightClient(
      selfNodeId: NodeId.fromPublicKey(keys),
      selfKeys: keys,
      seeds: const [],
    );
    addTearDown(client.disconnect);
    expect(client.handshakeTimeout, ActivePeer.handshakeTimeout);
    expect(client.ohResponseTimeout, const Duration(seconds: 10));
    expect(client.fetchResponseTimeout, const Duration(seconds: 10));
    expect(client.connectionCheckInterval, const Duration(seconds: 3));
  });
}
