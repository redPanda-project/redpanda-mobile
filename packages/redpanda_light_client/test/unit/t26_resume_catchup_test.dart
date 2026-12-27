import 'dart:async';

import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/generated/outbound.pb.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';

import '../helpers/scripted_socket.dart';

Future<void> pumpUntil(
  bool Function() predicate, {
  Duration timeout = const Duration(seconds: 10),
  String? reason,
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!predicate()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('pumpUntil timed out${reason != null ? ': $reason' : ''}');
    }
    await Future.delayed(const Duration(milliseconds: 10));
  }
}

/// T26 resume catch-up: after [RedPandaLightClient.onResume] the next
/// mailbox poll happens within ~1 s instead of waiting for the regular
/// 5–30 s tick — the iOS foreground-only reception depends on it.
///
/// Same plaintext ScriptedSocket harness as the T38/T21 suites.
void main() {
  // Plaintext scripted-socket suite: the key exchange never completes, so
  // let commands flow right after the magic (T156 test seam).
  setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
  tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

  test('onResume pulls the next mailbox poll forward to ~1 s', () async {
    final socket = ScriptedSocket();
    final keys = await KeyPair.generate();
    final client = RedPandaLightClient(
      selfNodeId: NodeId.fromPublicKey(keys),
      selfKeys: keys,
      seeds: ['scripted:1'],
      socketFactory: (h, p) async => socket,
    );
    addTearDown(client.disconnect);
    await client.connect();
    await pumpUntil(
      () => client.activePeerAddresses.isNotEmpty,
      reason: 'peer never became handshake-verified',
    );

    var fetches = 0;
    socket.onCommandFrame = (command, payload) {
      if (command == 150) {
        socket.replyCommand(
          151,
          (RegisterOhResponse()..status = Status.OK).writeToBuffer(),
        );
      } else if (command == 159) {
        socket.replyCommand(
          160,
          (SubscribeResponse()..status = Status.OK).writeToBuffer(),
        );
      } else if (command == 152) {
        fetches++;
        socket.replyCommand(
          153,
          (FetchResponse()..status = Status.OK).writeToBuffer(),
        );
      }
    };

    await client.registerOutboundHandle(channelId: 'chan');

    // Let a regular poll complete, then measure from right after it: the
    // next scheduled poll is >= 4 s away (active cadence 5 s, fixed rate).
    await pumpUntil(() => fetches > 0, reason: 'no initial poll happened');
    final baseline = fetches;

    client.onResume();

    // The resume-triggered poll fires at ~1 s — far before the next
    // cadence tick could.
    await pumpUntil(
      () => fetches > baseline,
      timeout: const Duration(milliseconds: 2500),
      reason: 'onResume did not pull the mailbox poll forward',
    );
  });
}
