import 'package:test/test.dart';

import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/oh_keypair.dart';
import 'package:redpanda_light_client/src/crypto/oh_id.dart';
import 'package:redpanda_light_client/src/generated/outbound.pb.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';

import '../helpers/scripted_node.dart';
import '../helpers/wait_for.dart';

/// Responses carry no request id: each connection answers in its own order,
/// shown with renewals on two nodes.
void main() {
  setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
  tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

  late ScriptedNetwork net;
  late ScriptedNode a;
  late ScriptedNode b;

  setUp(() async {
    net = await ScriptedNetwork.start(nodeCount: 2);
    [a, b] = net.nodes;
  });
  tearDown(() => net.client.disconnect());

  Future<OHRegistration> mailboxOn(ScriptedNode node) async {
    final keypair = await OHKeypair.generate();
    return OHRegistration(
      ohId: OhId.derive(keypair.publicKeyBytes),
      keypair: keypair,
      expiresAtMs: DateTime.now()
          .add(const Duration(days: 1))
          .millisecondsSinceEpoch,
      channelId: crypto.random.bytes(4).toString(),
      serverEndpoint: node.endpoint,
    );
  }

  Future<bool> renew(ScriptedNode node) async =>
      net.client.renewOutboundHandle(await mailboxOn(node));

  Future<void> received(ScriptedNode node, int count) => waitFor(
    () => node.registrations.length == count,
    description: 'request $count at ${node.endpoint}',
  );

  test('a lost answer of one node does not disturb another', () async {
    a.answersRegistration = false;
    expect(await renew(a), isFalse);
    for (var i = 0; i < 3; i++) {
      expect(await renew(b), isTrue);
    }
  });

  test('a late answer stays with its node and is dropped', () async {
    a.answersRegistration = false;
    b.answersRegistration = false;
    expect(await renew(a), isFalse);
    final next = renew(b);
    await received(b, 1);
    b.answerRegistration(Status.OK);
    expect(await next, isTrue);

    a.answerRegistration(Status.BAD_REQUEST); // the late one
    await Future<void>.delayed(const Duration(milliseconds: 100));
    a.answersRegistration = true;
    expect(await renew(a), isTrue);
  });

  test('registrations on two nodes at once get their own answers', () async {
    // Both are answered by hand: neither must time out before.
    await net.client.disconnect();
    net = await ScriptedNetwork.start(
      nodeCount: 2,
      ohResponseTimeout: const Duration(seconds: 10),
    );
    [a, b] = net.nodes;
    a.answersRegistration = false;
    b.answersRegistration = false;
    final first = renew(a);
    await received(a, 1);
    final second = renew(b);
    await received(b, 1);
    b.answerRegistration(Status.BAD_REQUEST);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    a.answerRegistration(Status.OK);
    expect(await first, isTrue);
    expect(await second, isFalse);
  });

  test('a connection lost mid-wait ends the wait at once, and the next one '
      'starts afresh', () async {
    // With the client's own answer timeout: the wait has to end long before.
    await net.client.disconnect();
    net = await ScriptedNetwork.start(
      nodeCount: 2,
      ohResponseTimeout: const Duration(seconds: 10),
    );
    [a, b] = net.nodes;
    a.answersRegistration = false;
    final waiting = renew(a);
    await received(a, 1);
    final watch = Stopwatch()..start();
    a.destroy();
    expect(await waiting, isFalse);
    expect(watch.elapsed, lessThan(const Duration(seconds: 5)));

    a.answersRegistration = true;
    // Past the retry backoff.
    net.clockOffset += const Duration(minutes: 5);
    await waitFor(
      () => net.client.activePeerAddresses.length == 2,
      timeout: const Duration(seconds: 20),
      description: 'reconnected',
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(await renew(a), isTrue);
  });
}
