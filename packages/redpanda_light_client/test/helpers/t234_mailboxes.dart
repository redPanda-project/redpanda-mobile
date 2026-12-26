// Shared by the t234 mailbox tests (t234_mailbox_id, t234_expired_mailbox and
// t234_mailbox_failover), which are separate files so that they run in parallel.

import 'dart:async';
import 'dart:convert';

import 'package:hex/hex.dart';
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/oh_keypair.dart';
import 'package:redpanda_light_client/src/domain/oh_descriptor.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';

import 'scripted_node.dart';
import 'wait_for.dart';

/// The derived form of a mailbox id, computed independently of the client.
List<int> derivedId(List<int> authKey) => crypto.digest
    .hash([...utf8.encode('redpanda.oh.v1'), ...authKey])
    .sublist(0, 20);

Future<OHRegistration> mailbox({
  required bool derived,
  String? channelId = 'chan',
  String? endpoint = 'node0:5000',
  Duration lifetime = const Duration(days: 7),
  int fill = 7,
}) async {
  final keypair = await OHKeypair.generate();
  return OHRegistration(
    ohId: derived
        ? derivedId(keypair.publicKeyBytes)
        : List<int>.filled(20, fill),
    keypair: keypair,
    expiresAtMs: DateTime.now().add(lifetime).millisecondsSinceEpoch,
    channelId: channelId,
    serverEndpoint: endpoint,
  );
}

final channelKey = List<int>.generate(32, (i) => i + 1);

Future<OHDescriptor> counterpart({
  required bool derived,
  String endpoint = 'node0:5000',
  int fill = 99,
}) async {
  final keypair = await OHKeypair.generate();
  return OHDescriptor(
    serverEndpoint: endpoint,
    handleId: derived
        ? derivedId(keypair.publicKeyBytes)
        : List<int>.filled(20, fill),
    authPublicKey: keypair.publicKeyBytes,
  );
}

/// Waits until every node of [net] is connected again.
Future<void> redialed(ScriptedNetwork net) async {
  await waitFor(
    () => net.client.activePeerAddresses.length == net.nodes.length,
    timeout: const Duration(seconds: 15),
    description: 'redialed',
  );
  // The node id arrives right after the magic.
  await Future<void>.delayed(const Duration(milliseconds: 100));
}

/// Waits until the client has given up on an unanswered request to each of
/// [nodes] (it drops the connection after the answer timeout), is connected
/// again, and then a further half timeout for work that follows at once. The
/// poll and the connection check may not have run again by then: a test about
/// what happens later has to move the client's clock and ask again. [before]
/// are the connection counts of [nodes] before.
Future<void> gaveUp(
  ScriptedNetwork net,
  List<ScriptedNode> nodes,
  List<int> before,
) async {
  await waitFor(
    () => [
      for (var i = 0; i < nodes.length; i++) nodes[i].connections > before[i],
    ].every((dropped) => dropped),
    description: 'the client gave up',
  );
  await redialed(net);
  await Future<void>.delayed(net.answerTimeout ~/ 2);
}

bool holds(RedPandaLightClient client, OHRegistration oh) => client
    .registeredOutboundHandles
    .any((h) => HEX.encode(h.ohId) == HEX.encode(oh.ohId));

Future<ScriptedNetwork> network({
  int nodes = 1,
  Duration ohResponseTimeout = const Duration(seconds: 1),
}) async {
  final net = await ScriptedNetwork.start(
    nodeCount: nodes,
    ohResponseTimeout: ohResponseTimeout,
  );
  addTearDown(net.client.disconnect);
  return net;
}
