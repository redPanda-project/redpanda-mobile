import 'dart:async';
import 'dart:io';

import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/crypto/oh_keypair.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';
import 'package:redpanda_light_client/src/peer_repository.dart';

import '../helpers/scripted_socket.dart';
import '../helpers/wait_for.dart';

/// Loads when told to, so that the handles are restored before the first
/// connection check sees an address.
class _GatedRepository extends InMemoryPeerRepository {
  final loaded = Completer<void>();

  @override
  Future<void> load() => loaded.future;
}

String _node(int i) => '10.0.0.$i:59558';

Future<OHRegistration> _restoredOh(int seed, String host) async =>
    OHRegistration(
      ohId: List.generate(20, (i) => (i + seed * 31) & 0xff),
      keypair: await OHKeypair.generate(),
      expiresAtMs: DateTime.now()
          .add(const Duration(days: 7))
          .millisecondsSinceEpoch,
      serverEndpoint: host,
    );

void main() {
  setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
  tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

  group('pickReservedDial', () {
    String? pick({
      List<String> candidates = const ['h', 'a', 'b'],
      Set<String> busy = const {},
      Set<String> waiting = const {},
    }) => RedPandaLightClient.pickReservedDial(
      candidates: candidates,
      hosts: {'h'},
      busy: busy,
      notNow: waiting.contains,
    );

    test('the first node that is no host and may be dialled', () {
      expect(pick(), 'a');
      expect(pick(waiting: {'a'}), 'b');
      expect(pick(busy: {'h'}), 'a');
    });

    test('none when hosts are all there is, or such a node is busy', () {
      expect(pick(candidates: ['h']), isNull);
      expect(pick(waiting: {'a', 'b'}), isNull);
      expect(pick(busy: {'b'}), isNull);
    });
  });

  group('connection check', () {
    /// Starts a client with mailboxes on the first [hosts] nodes and one
    /// other node; dials to [hanging] never end.
    Future<RedPandaLightClient> start({
      required int hosts,
      required bool Function(String address) hanging,
    }) async {
      final never = Completer<Socket>();
      final keys = await KeyPair.generate();
      final repository = _GatedRepository();
      final client = RedPandaLightClient(
        selfNodeId: NodeId.fromPublicKey(keys),
        selfKeys: keys,
        seeds: [for (var i = 1; i <= hosts + 1; i++) _node(i)],
        peerRepository: repository,
        socketFactory: (host, port) => hanging('$host:$port')
            ? never.future
            : Future.value(ScriptedSocket(nodeIdByte: 1)),
        // the first check has to do it
        connectionCheckInterval: const Duration(minutes: 5),
      );
      addTearDown(client.disconnect);
      for (var i = 1; i <= hosts; i++) {
        await client.restoreOutboundHandle(await _restoredOh(i, _node(i)));
      }
      repository.loaded.complete();
      await client.connect();
      return client;
    }

    test('hosts that hang do not keep every slot', () async {
      final other = _node(7);
      final client = await start(hosts: 6, hanging: (a) => a != other);

      await waitFor(
        () => client.activePeerAddresses.contains(other),
        timeout: const Duration(seconds: 5),
        description: 'the node that hosts nothing',
      );
    });

    test('five reachable hosts are all connected at once', () async {
      final client = await start(hosts: 5, hanging: (_) => false);

      await waitFor(
        () => client.activePeerAddresses.length == 6,
        timeout: const Duration(seconds: 5),
        description: 'five hosts and the other node',
      );
    });
  });
}
