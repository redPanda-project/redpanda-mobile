import 'dart:async';

import 'package:hex/hex.dart';
import 'package:redpanda_light_client/src/domain/send_exceptions.dart';
import 'package:redpanda_light_client/src/crypto/identity/identity.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/diagnostics/diag_catalogue.dart';
import 'package:redpanda_light_client/src/diagnostics/rp_diag.dart';
import 'package:redpanda_light_client/src/domain/decrypted_message.dart';
import 'package:redpanda_light_client/src/domain/oh_descriptor.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:test/test.dart';

import '../helpers/memory_crypto_store.dart';
import '../helpers/wait_for.dart';
import 'redpanda_node_launcher.dart';

// The topology lock (bound loopback port 59557) is gone (T30): every
// multi-node suite now uses suite-private ports and seeds its relays
// explicitly, so no two suites contend for a port anymore. Serialization
// against RESOURCE pressure (4 JVM nodes per suite) still comes from
// `--concurrency=1`, the CI default for the e2e tag.

/// Polls until [client.isEncryptionActive] is true or timeout (40s).
/// Returns true if encryption became active, false on timeout.
///
/// The poll returns as soon as encryption is up, so a generous timeout only
/// costs wall time on a genuine failure — it buys headroom for a slow
/// handshake when the CI runner is warm from the heavy garlic suites
/// (the 20s default occasionally expired mid-handshake under that load).
Future<bool> waitForEncryption(
  RedPandaLightClient client, {
  int maxWaitMs = 40000,
  int intervalMs = 50,
}) async {
  final elapsed = Stopwatch()..start();
  while (!client.isEncryptionActive) {
    if (elapsed.elapsedMilliseconds >= maxWaitMs) return false;
    await Future.delayed(Duration(milliseconds: intervalMs));
  }
  return true;
}

/// [protocol24Skip], and also a skip for a node that has the switch but takes
/// no mailbox registration signed in `auth_signature`: one is asked for, and
/// only `INVALID_SIGNATURE` means that. In CI such a node is an error, unless
/// [kAllowOldJarEnv] says it is meant to be one.
Future<String?> protocol24FormatsSkip({
  required int port,
  required String testRootJson,
}) async {
  final skip = await protocol24Skip(port: port, testRootJson: testRootJson);
  if (skip != null) return skip;
  final node = RedPandaNodeLauncher(
    port: port,
    protocol24: true,
    testRootJson: testRootJson,
  );
  final keys = await KeyPair.generate();
  final client = RedPandaLightClient(
    selfNodeId: NodeId.fromPublicKey(keys),
    selfKeys: keys,
    seeds: ['127.0.0.1:$port'],
    protocol24: true,
    testRootJson: testRootJson,
  );
  try {
    await node.start();
    await useMemoryCryptoStore(client);
    await client.connect();
    // a node just started may close the first connection: one more try
    for (var retried = false; ; retried = true) {
      if (!await waitForEncryption(client)) {
        throw StateError('no link to the node of the probe');
      }
      try {
        // with `takeOverIf` a lost link after sending is a refusal too
        final oh = await client.registerOutboundHandle(takeOverIf: () => true);
        if (oh.serverEndpoint != null) return null;
        if (retried) throw StateError('no node was asked');
      } on RegistrationRejectedException catch (e) {
        if (e.statusName == 'INVALID_SIGNATURE') {
          final old =
              'the node of ${RedPandaNodeLauncher.locateJar()} takes no '
              'mailbox registration with auth_signature ($e)';
          if (oldJarMayBeSkipped) return old;
          throw StateError(
            '$old: an older JAR; set $kAllowOldJarEnv=true to skip',
          );
        }
        if (retried || e.statusName != 'no response') rethrow;
      }
    }
  } finally {
    await client.disconnect();
    await node.stop();
  }
}

/// Polls until [client] knows every relay in [relayAddresses] incl. its
/// X25519 key and node id (the entry node learns the relay identities during
/// their handshakes and shares them in the peer list). Re-requests the peer
/// lists on every poll; fails after 120 s naming [who] and the count found.
Future<void> waitForRelayCandidates(
  RedPandaLightClient client,
  Set<String> relayAddresses, {
  required String who,
}) {
  // Protocol 24 takes no hop keys from peer lists, and a bundle names no
  // address: wait for one per relay and per other node the client is at.
  if (client.protocol24) {
    return waitForHopBundles(
      client,
      relayAddresses.length +
          client.activePeerAddresses.difference(relayAddresses).length,
      who: who,
    );
  }
  int known() => client
      .getDebugPeerStats()
      .where(
        (p) =>
            relayAddresses.contains(p.address) &&
            p.encryptionPublicKey != null &&
            p.nodeId != null,
      )
      .length;
  return waitFor(
    () => known() >= relayAddresses.length,
    timeout: const Duration(seconds: 120),
    interval: const Duration(seconds: 2),
    onPoll: client.requestPeerLists,
    message: () =>
        '$who discovered only ${known()} of ${relayAddresses.length} relay '
        'candidates with encryption keys',
  );
}

/// Waits until the protocol-24 [client] holds [count] usable key bundles, which
/// is what it chooses hops from.
Future<void> waitForHopBundles(
  RedPandaLightClient client,
  int count, {
  required String who,
}) => waitFor(
  () => client.hopBundles.length >= count,
  timeout: const Duration(seconds: 120),
  interval: const Duration(seconds: 1),
  onPoll: client.requestPeerLists,
  message: () =>
      '$who has only ${client.hopBundles.length} of $count usable key bundles',
);

/// The node ids (hex) of protocol-24 [relays] by port, from the fingerprint each
/// logged and the bundles [client] holds: the peer table knows no id of a node
/// the client is not connected to. Waits until all are there.
Future<Map<int, String>> waitForRelayIds(
  RedPandaLightClient client,
  List<RedPandaNodeLauncher> relays,
) async {
  Map<int, String> known() => nodeIdsByPort({
    for (final relay in relays) relay.port: relay.fingerprintPrefix,
  }, client.hopBundles.keys);
  await waitFor(
    () => known().length == relays.length,
    timeout: const Duration(seconds: 120),
    interval: const Duration(seconds: 1),
    onPoll: client.requestPeerLists,
    message: () => 'ids of ${known().length} of ${relays.length} relays known',
  );
  return known();
}

/// The node id of each port whose fingerprint prefix starts one of
/// [fingerprints].
Map<int, String> nodeIdsByPort(
  Map<int, String?> prefixes,
  Iterable<Fingerprint> fingerprints,
) => {
  for (final MapEntry(key: port, value: prefix) in prefixes.entries)
    for (final fingerprint in fingerprints)
      if (prefix != null && HEX.encode(fingerprint.bytes).startsWith(prefix))
        port: HEX.encode(fingerprint.bytes.sublist(0, NodeId.length)),
};

/// Accumulates messages delivered to [client] via its production delivery
/// path — the mailbox poll loop, which decrypts fetched items and publishes
/// them on [RedPandaClient.incomingMessages].
///
/// Connection-Notify (T38) makes the background poll drain the mailbox in
/// real time (the node signals new mail, the client fetches and ACKs at
/// once), so a manual `fetchMessages()` can no longer be relied on to be the
/// first — and only — consumer of a deposit. E2E tests therefore observe
/// delivery here instead of racing the poll with an explicit fetch.
///
/// Construct the collector BEFORE the message is sent: the stream is a
/// broadcast with no replay, so an item delivered before the collector
/// subscribes (in its constructor) is missed.
class DeliveryCollector {
  DeliveryCollector(RedPandaLightClient client) {
    _sub = client.incomingMessages.listen((m) {
      messages.add(m);
      for (final w in _waiters) {
        if (!w.completer.isCompleted && w.predicate(messages)) {
          w.completer.complete();
        }
      }
    });
  }

  late final StreamSubscription<DecryptedMessage> _sub;
  final List<DecryptedMessage> messages = [];
  final List<
    ({
      Completer<void> completer,
      bool Function(List<DecryptedMessage>) predicate,
    })
  >
  _waiters = [];

  /// Waits until [predicate] holds over the accumulated messages, or until
  /// [timeout]. Returns the accumulated list either way (callers assert on it).
  Future<List<DecryptedMessage>> waitUntil(
    bool Function(List<DecryptedMessage>) predicate, {
    Duration timeout = const Duration(seconds: 20),
  }) async {
    if (predicate(messages)) return messages;
    final completer = Completer<void>();
    final waiter = (completer: completer, predicate: predicate);
    _waiters.add(waiter);
    try {
      await completer.future.timeout(timeout);
    } on TimeoutException {
      // Fall through: the caller asserts on whatever arrived.
    } finally {
      // Keep the list bounded and stop a timed-out waiter from completing
      // later against a stale message.
      _waiters.remove(waiter);
    }
    return messages;
  }

  /// Convenience: wait for at least [count] messages.
  Future<List<DecryptedMessage>> waitForCount(
    int count, {
    Duration timeout = const Duration(seconds: 20),
  }) => waitUntil((m) => m.length >= count, timeout: timeout);

  Future<void> cancel() => _sub.cancel();
}

/// How long after a mailbox registration its host node has announced it.
///
/// redpandaj `OhAnnounceJob.announceNewRegistration` schedules the announce of
/// a new handle 0–2 s (`NEW_REGISTRATION_STAGGER_MS`) after the node handled
/// the registration, before it answers the client. The insert (redpandaj
/// `KademliaInsertJob`) stores the record on the host and sends it to the two
/// peers closest to the key, where the lookup of a relay finds it. 2 s is the
/// longest stagger, plus 1 s for the job to run on a loaded machine.
const Duration ohAnnounceBound = Duration(seconds: 3);

/// Waits out the rest of [ohAnnounceBound]; [sinceRegistration] must be
/// started when the last `registerOutboundHandle` returned, so time spent
/// waiting for other things counts.
///
/// A deposit forwarded by another node before the announce is parked there for
/// 15 s (redpandaj `OhForwarder.RETRY_DELAY_MS`). A time bound, because
/// nothing shows the announce from outside: the node logs it at debug level
/// only, and a client can look up channel records but not mailbox announces.
Future<void> waitForOhAnnounce(Stopwatch sinceRegistration) async {
  final rest = ohAnnounceBound - sinceRegistration.elapsed;
  if (rest > Duration.zero) await Future.delayed(rest);
}

/// The mailbox of a contact as the app stores it, with its key: on protocol 24
/// a bare id does not count as a known contact.
List<OHDescriptor> contactSet(OHRegistration oh) => [
  OHDescriptor(
    serverEndpoint: oh.serverEndpoint!,
    handleId: oh.ohId,
    authPublicKey: oh.keypair.publicKeyBytes,
  ),
];

/// Registers a mailbox and fails unless the node confirmed it.
///
/// `registerOutboundHandle` returns an unconfirmed handle after 10 s when the
/// node never answers, so a returned handle proves nothing. The `oh.register`
/// event of this mailbox must carry the result `ok`.
Future<OHRegistration> registerConfirmed(
  RedPandaLightClient client, {
  String? channelId,
}) async {
  final events = <DiagEvent>[];
  final previousSink = RpDiag.sink;
  final wasEnabled = RpDiag.enabled;
  RpDiag.sink = events.add;
  RpDiag.setEnabled(true);
  try {
    final oh = await client.registerOutboundHandle(channelId: channelId);
    final mailbox = oh.ohId
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    final results = events
        .where(
          (e) =>
              e.name == DiagEvt.ohRegister &&
              e.attrs[DiagKey.mailbox] == mailbox,
        )
        .map((e) => e.attrs[DiagKey.result])
        .toList();
    expect(
      results,
      equals(['ok']),
      reason: 'the node must confirm the registration',
    );
    return oh;
  } finally {
    RpDiag.setEnabled(wasEnabled);
    RpDiag.sink = previousSink;
  }
}
