/// The protocol-24 client with a crypto policy that changes while it is
/// connected, against the small node of `helpers/node24.dart`.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/proto/proto.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';
import 'package:redpanda_light_client/src/network/v24/frame_type.dart';
import 'package:test/test.dart';

import '../crypto_core/support/policy_fixtures.dart';
import '../helpers/derived_registration.dart';
import '../helpers/fake_time.dart';
import '../helpers/node24.dart';
import '../helpers/socket24.dart';
import '../helpers/wait_for.dart';

late Node24Identity _identity;
late TestPolicies _signer;

/// Policies of the root of [_signer]: 1 is the baseline, 2 forbids the first
/// LINK suite, 3 puts the second one first, 4 refuses the signature set of the
/// node, 5 changes nothing a connection could notice.
late Map<int, Uint8List> _signed;

/// 2 as another policy: it allows the first LINK suite only.
late Uint8List _firstOnly;

class _Repository extends InMemoryPeerRepository {
  int failures = 0;

  @override
  void updatePeer(
    String address, {
    String? nodeId,
    String? encryptionPublicKey,
    int? latencyMs,
    bool? isSuccess,
    bool? isFailure,
  }) {
    if (isFailure == true) failures++;
    super.updatePeer(
      address,
      nodeId: nodeId,
      encryptionPublicKey: encryptionPublicKey,
      latencyMs: latencyMs,
      isSuccess: isSuccess,
      isFailure: isFailure,
    );
  }
}

class _World {
  final FakeTime time = FakeTime(
    DateTime.fromMillisecondsSinceEpoch(node24Now * 1000),
  );
  final _Repository repository = _Repository();

  /// Every socket the client has been given, in the order of the dials.
  final List<({String address, Socket24 socket})> dials = [];
  final List<PolicyStoreRequest> stored = [];
  late RedPandaLightClient client;

  /// Addresses whose dials hang from now on.
  final Set<String> unreachable = {};

  /// What the nodes of the next dials hold and accept.
  int nodeEpoch = 1;
  List<int> nodeSuites = const [0x0111, 0x0112];

  Uint8List? nodePolicy;

  /// The nodes of the next dials leave PINGs for the test to answer.
  bool holdPong = false;

  /// While true, a policy to be stored is not confirmed.
  bool holdStore = false;

  static Future<_World> connected({
    int nodes = 1,
    Duration fetchResponseTimeout = const Duration(seconds: 10),
    List<OHRegistration> mailboxes = const [],
  }) async {
    final world = _World();
    final seeds = [for (var i = 1; i <= nodes; i++) '10.0.0.$i:$i'];
    final keys = await KeyPair.generate();
    final start = world.time.now;
    world.client = RedPandaLightClient(
      selfNodeId: NodeId.fromPublicKey(keys),
      selfKeys: keys,
      seeds: seeds,
      protocol24: true,
      fetchResponseTimeout: fetchResponseTimeout,
      testRootJson: jsonEncode({
        'format': 'redpanda-policy-root',
        'version': 1,
        'rootProfile': testnetProfile,
        'minPolicyEpoch': 1,
        'publicKeys': [for (final key in await _rootKeys()) base64Encode(key)],
        'signedBaseline': base64Encode(_signed[1]!),
      }),
      peerRepository: world.repository,
      socketFactory: (host, port) async {
        final address = '$host:$port';
        if (!seeds.contains(address)) {
          throw const SocketException('unreachable in this test');
        }
        if (world.unreachable.contains(address)) {
          return Completer<Socket>().future;
        }
        final socket = Socket24(
          Node24(
            _identity,
            epoch: world.nodeEpoch,
            signedPolicy: world.nodePolicy ?? _signed[world.nodeEpoch]!,
            suites: world.nodeSuites,
          )..holdPong = world.holdPong,
          remote: host,
          peerPort: port,
        );
        world.dials.add((address: address, socket: socket));
        return socket;
      },
      now: world.time.clock,
      elapsed: () => world.time.now.difference(start),
      createTimer: world.time.create,
    );
    addTearDown(world.client.disconnect);
    world.client.stateUpdates.listen((update) {
      if (update is! PolicyStoreRequest) return;
      world.stored.add(update);
      if (world.holdStore) return;
      world.client.confirmPolicyPersisted(update.signedPolicy, stored: true);
    });
    await world.client.restoreCryptoState(const StoredCryptoState());
    for (final mailbox in mailboxes) {
      await world.client.restoreOutboundHandle(mailbox);
    }
    await waitFor(
      () => seeds.every((s) => world.peer(s)?.canSendCommands == true),
    );
    await world.settle();
    return world;
  }

  ActivePeer? peer([String address = '10.0.0.1:1']) =>
      client.peerForTesting(address);

  Socket24 get socket => dials.last.socket;

  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      await pumpEventQueue(times: 200);
    }
  }

  Future<void> seconds(int seconds) async {
    for (var i = 0; i < seconds; i++) {
      await time.advance(const Duration(seconds: 1));
      await pumpEventQueue(times: 200);
    }
  }

  Future<void> apply(int epoch) async {
    await client.acceptPolicy(_signed[epoch]!);
    await settle();
  }

  /// The bodies of the frames of [command] the node of [socket] has got.
  List<Uint8List> got(Command24 command, [Socket24? of]) => [
    for (final frame in (of ?? socket).node.received)
      if (frame.type == command.byte) frame.body,
  ];

  /// Lets time pass until [done], a second at a time.
  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 130 && !done(); i++) {
      await seconds(1);
    }
    expect(done(), isTrue);
  }

  List<int> announced([Socket24? of]) => [
    for (final body in got(Command24.policyAnnounce, of))
      WirePolicyAnnounce.parse(body).epoch,
  ];

  Future<void> send(
    Command24 command, [
    List<int> body = const [],
    Socket24? of,
  ]) async {
    await (of ?? socket).send(command.byte, body);
    await settle();
  }
}

Future<List<Uint8List>> _rootKeys() async {
  final ed = await _signer.provider
      .signer(ed25519Id)
      .deriveKeyPair(List.filled(32, 7), '');
  return [ed.publicKey.bytes, Uint8List(64)..fillRange(0, 64, 7)];
}

void main() {
  setUpAll(() async {
    _identity = await Node24Identity.load();
    _signer = await TestPolicies.create(verifyReal: true);
    _signed = {
      1: await _signer.signed(1),
      2: await _signer.signed(
        2,
        rules: {0x0112: 1, 0x0201: 2, 0x0202: 1, 0x0301: 2},
      ),
      3: await _signer.signed(
        3,
        rules: {0x0111: 1, 0x0112: 2, 0x0201: 2, 0x0301: 2},
      ),
      4: await _signer.signed(
        4,
        sigSets: [
          [0x0201, 0x0210],
        ],
      ),
      5: await _signer.signed(5),
    };
    _firstOnly = await _signer.signed(
      2,
      rules: {0x0111: 2, 0x0201: 2, 0x0202: 1, 0x0301: 2},
    );
  });
  // the root of the tests fakes SLH-DSA, the node's identity does not
  setUp(
    () => overrideCryptoForTesting(CryptoRoot.fromRegistry(_signer.registry)),
  );
  tearDown(resetCryptoForTesting);

  test('a policy the node announces is asked for and applied', () async {
    final world = await _World.connected();
    await world.send(Command24.policyAnnounce, WirePolicyAnnounce(5).encode());
    expect(world.got(Command24.policyRequest), hasLength(1));
    await world.send(
      Command24.policyAnswer,
      WirePolicyAnswer(_signed[5]!).encode(),
    );
    expect(world.stored.single.signedPolicy, _signed[5]);
    expect(world.announced(), [5]);
    expect(world.peer()!.canSendCommands, isTrue);
  });

  test('a policy of the client is announced on every connection, and '
      'delivered when asked', () async {
    final world = await _World.connected(nodes: 3);
    await world.apply(5);
    for (final dial in world.dials) {
      expect(world.announced(dial.socket), [5]);
    }
    await world.send(Command24.policyRequest);
    expect(
      WirePolicyAnswer.parse(
        world.got(Command24.policyAnswer).single,
      ).signedPolicy,
      _signed[5],
    );
  });

  test('two connections bring one policy at once', () async {
    final world = await _World.connected(nodes: 2);
    final sockets = [for (final dial in world.dials) dial.socket];
    for (final socket in sockets) {
      await world.send(
        Command24.policyAnnounce,
        WirePolicyAnnounce(5).encode(),
        socket,
      );
    }
    await Future.wait([
      for (final socket in sockets)
        socket.send(
          Command24.policyAnswer.byte,
          WirePolicyAnswer(_signed[5]!).encode(),
        ),
    ]);
    await world.settle();
    expect(world.stored, hasLength(1));
    expect(sockets.where((s) => s.destroyed), isEmpty);
  });

  test('a policy at fault closes the connection, in memory only', () async {
    final world = await _World.connected(nodes: 2);
    final socket = world.socket;
    final address = world.dials.last.address;
    await world.send(Command24.policyAnnounce, WirePolicyAnnounce(5).encode());
    await world.send(
      Command24.policyAnswer,
      WirePolicyAnswer([1, 2, 3]).encode(),
    );
    expect(socket.destroyed, isTrue);
    expect(world.client.dialFailingForTesting(address), isNotNull);
    expect(world.repository.failures, 0);
    expect(world.dials, hasLength(2), reason: 'the backoff holds');
  });

  test('a suite that is forbidden is left after 5 to 20 s', () async {
    final world = await _World.connected();
    final first = world.socket;
    expect(world.peer()!.linkSuite, 'L-H1');
    await world.apply(2);
    await world.seconds(4);
    expect(first.destroyed, isFalse);
    await world.seconds(17);
    expect(first.destroyed, isTrue);
    expect(world.dials, hasLength(2));
    expect(world.peer()!.linkSuite, 'L-H2');
    expect(world.repository.failures, 0);
    await world.seconds(200);
    expect(world.dials, hasLength(2));
  });

  test('a connection that stands only after the change has no more time '
      'than the others', () async {
    final world = await _World.connected();
    // the handshake is done, the connection does not stand before a PONG
    world.holdPong = true;
    world.socket.drop();
    await world.settle();
    await world.seconds(3);
    await world.client.addPeer('10.0.0.1:1');
    await world.settle();
    final socket = world.socket;
    expect(socket.node.done, isTrue);
    expect(world.peer()!.canSendCommands, isFalse);
    await world.apply(2);
    // past the 20 s, without the deadline of the handshake firing
    world.time.now = world.time.now.add(const Duration(seconds: 30));
    await world.send(Command24.pong);
    await world.seconds(1);
    expect(socket.destroyed, isTrue);
  });

  test('a node penalized and refused is backed off', () async {
    final world = await _World.connected();
    await world.apply(2);
    await world.send(Command24.policyAnnounce, WirePolicyAnnounce(5).encode());
    await world.send(
      Command24.policyAnswer,
      WirePolicyAnswer([1, 2, 3]).encode(),
    );
    expect(world.socket.destroyed, isTrue);
    expect(world.dials, hasLength(1));
    expect(world.client.dialFailingForTesting('10.0.0.1:1'), isNotNull);
  });

  test('a node that closes first for a forbidden suite ends the pause of '
      'its mailbox', () async {
    // only with another node connected is there no catch-up of its own
    final world = await _World.connected(
      nodes: 2,
      fetchResponseTimeout: const Duration(milliseconds: 100),
    );
    final oh = await derivedRegistration(
      protocol24: true,
      channelId: 'channel',
      serverEndpoint: '10.0.0.1:1',
    );
    await world.client.restoreOutboundHandle(oh);
    Socket24 current() =>
        world.dials.lastWhere((d) => d.address == '10.0.0.1:1').socket;
    int asked() => world.got(Command24.outboundFetchReq, current()).length;
    // two unanswered fetches start a pause
    for (var i = 0; i < 2; i++) {
      await world.client.fetchMessages(oh);
      await world.settle();
    }
    await world.client.fetchMessages(oh);
    expect(asked(), 0, reason: 'paused');

    await world.apply(2);
    current().drop();
    await waitFor(
      () => asked() > 0,
      timeout: const Duration(milliseconds: 700),
    );
  });

  test('a new first suite renews, twice for a node that stays', () async {
    final world = await _World.connected();
    // the node keeps choosing its own first suite, on its old policy
    await world.apply(3);
    await world.seconds(600);
    expect(world.dials, hasLength(3));
    expect(world.peer()!.canSendCommands, isTrue);
    expect(world.repository.failures, 0);
  });

  test('a new first suite is taken with a node that has the policy', () async {
    final world = await _World.connected();
    world
      ..nodeEpoch = 3
      ..nodeSuites = const [0x0112, 0x0111];
    await world.apply(3);
    await world.seconds(121);
    expect(world.dials, hasLength(2));
    expect(world.peer()!.linkSuite, 'L-H2');
    await world.seconds(300);
    expect(world.dials, hasLength(2));
  });

  test('a policy that changes nothing for a link renews none', () async {
    final world = await _World.connected();
    await world.apply(5);
    await world.seconds(200);
    expect(world.dials, hasLength(1));
  });

  test('a refused signature set closes after 65 to 80 s', () async {
    final world = await _World.connected();
    final first = world.socket;
    await world.apply(4);
    await world.seconds(64);
    expect(first.destroyed, isFalse);
    await world.seconds(17);
    expect(first.destroyed, isTrue);
    expect(world.dials.length, greaterThan(1));
    expect(world.repository.failures, 0);
  });

  test('a suite the node could not name under its policy renews', () async {
    final world = await _World.connected();
    // both sides on a policy that allows the first suite only
    world
      ..nodeEpoch = 2
      ..nodePolicy = _firstOnly
      ..nodeSuites = const [0x0111];
    await world.client.acceptPolicy(_firstOnly);
    await world.settle();
    world.socket.drop();
    await world.settle();
    // past the backoff
    await world.seconds(3);
    await world.client.addPeer('10.0.0.1:1');
    await world.settle();
    expect(world.peer()!.canSendCommands, isTrue);
    expect(world.dials, hasLength(2));

    await world.apply(3);
    world
      ..nodeEpoch = 3
      ..nodePolicy = null
      ..nodeSuites = const [0x0112, 0x0111];
    await world.seconds(121);
    expect(world.dials, hasLength(3));
    expect(world.peer()!.linkSuite, 'L-H2');
    await world.seconds(300);
    expect(world.dials, hasLength(3));
  });

  test('a node that cannot use the new first suite is tried twice', () async {
    final world = await _World.connected();
    world.nodeSuites = const [0x0111];
    await world.apply(3);
    await world.seconds(600);
    expect(world.dials, hasLength(3));
    expect(world.peer()!.linkSuite, 'L-H1');
  });

  test('forbidden connections are all gone within 20 s, also when none '
      'comes back', () async {
    final world = await _World.connected(nodes: 5);
    final sockets = [for (final dial in world.dials) dial.socket];
    world.unreachable.addAll([for (final dial in world.dials) dial.address]);
    await world.apply(2);
    await world.seconds(20);
    expect(sockets.where((s) => !s.destroyed), isEmpty);
  });

  test('a renewal long after a policy counts against nobody', () async {
    final world = await _World.connected();
    await world.apply(3);
    // past the time in which no end of a connection counts
    await world.time.jump(const Duration(minutes: 6));
    await world.seconds(2);
    expect(world.dials, hasLength(2));
    expect(world.repository.failures, 0);
  });

  test('disconnecting ends a renewal that is under way', () async {
    final world = await _World.connected();
    final oh = await derivedRegistration(
      protocol24: true,
      channelId: 'channel',
      serverEndpoint: '10.0.0.1:1',
    );
    await world.apply(3);
    unawaited(world.client.fetchMessages(oh));
    await world.client.restoreOutboundHandle(oh);
    unawaited(world.client.fetchMessages(oh));
    await world.until(() => !world.peer()!.canSendCommands);
    await world.apply(5);
    await world.client.disconnect();
    expect(world.time.pending, isEmpty);
    await world.seconds(200);
    expect(world.dials, hasLength(1));
  });

  for (final (name, epoch, redialled) in [
    ('forbidden suite', 2, true),
    ('refused signature set', 4, true),
    // the node has no reason to close this one
    ('new first suite', 3, false),
  ]) {
    test('a node that closes first for a $name is '
        '${redialled ? 'dialled at once' : 'backed off'}', () async {
      final world = await _World.connected();
      await world.apply(epoch);
      world.socket.drop();
      await world.settle();
      expect(world.dials, hasLength(redialled ? 2 : 1));
    });
  }

  test('a judgement over a standing connection has no limit of 3 s', () async {
    final world = await _World.connected();
    world.holdStore = true;
    await world.send(Command24.policyAnnounce, WirePolicyAnnounce(5).encode());
    await world.send(
      Command24.policyAnswer,
      WirePolicyAnswer(_signed[5]!).encode(),
    );
    await world.seconds(5);
    world.client.confirmPolicyPersisted(_signed[5]!, stored: true);
    await world.settle();
    // the request is closed by the judgement, so this one is asked for at once
    await world.send(Command24.policyAnnounce, WirePolicyAnnounce(6).encode());
    expect(world.got(Command24.policyRequest), hasLength(2));
  });

  test('five connections are renewed one at a time', () async {
    final world = await _World.connected(nodes: 5);
    await world.apply(3);
    var open = 5;
    for (var i = 0; i < 130; i++) {
      await world.seconds(1);
      final standing = [
        for (var n = 1; n <= 5; n++)
          world.peer('10.0.0.$n:$n')?.canSendCommands == true,
      ].where((up) => up).length;
      if (standing < open) open = standing;
    }
    expect(open, greaterThanOrEqualTo(4));
    expect(world.dials.length, greaterThanOrEqualTo(10));
  });

  group('a renewal', () {
    test('lets a request and a send finish first', () async {
      final world = await _World.connected();
      final oh = await derivedRegistration(
        protocol24: true,
        channelId: 'channel',
        serverEndpoint: '10.0.0.1:1',
      );
      await world.client.restoreOutboundHandle(oh);
      final first = world.socket;
      await world.apply(3);
      final fetch = world.client.fetchMessages(oh);
      await waitFor(
        () => world.got(Command24.outboundFetchReq, first).isNotEmpty,
      );
      await world.until(() => !world.peer()!.canSendCommands);
      // due, and the fetch is still open
      await world.seconds(3);
      expect(first.destroyed, isFalse);
      expect(world.peer()!.canSendCommands, isFalse);
      await first.send(
        Command24.outboundFetchRes.byte,
        (FetchResponse()
              ..status = Status.OK
              ..nextCursor = Int64(0))
            .writeToBuffer(),
      );
      expect(await fetch, isEmpty);
      await world.seconds(1);
      expect(first.destroyed, isTrue);
      expect(world.peer()!.canSendCommands, isTrue);
    });

    // Retires the connection with one request open: it closes with the
    // answer, not before.
    Future<void> finishes(
      _World world,
      Command24 request,
      Command24 response,
      List<int> answer,
    ) async {
      final first = world.socket;
      await waitFor(() => world.got(request, first).isNotEmpty);
      await world.until(() => !world.peer()!.canSendCommands);
      // the regular poll may have asked as well; answered, it hides nothing
      for (
        var i = world.got(Command24.outboundFetchReq, first).length;
        i > 0;
        i--
      ) {
        await first.send(
          Command24.outboundFetchRes.byte,
          (FetchResponse()
                ..status = Status.OK
                ..nextCursor = Int64(0))
              .writeToBuffer(),
        );
      }
      await world.settle();
      await world.seconds(3);
      expect(first.destroyed, isFalse);
      await first.send(response.byte, answer);
      await world.settle();
      await world.seconds(1);
      expect(first.destroyed, isTrue);
    }

    test('lets a registration finish first', () async {
      final world = await _World.connected();
      await world.apply(3);
      unawaited(
        world.client
            .registerOutboundHandle(channelId: 'channel')
            .then((_) {}, onError: (Object _) {}),
      );
      await finishes(
        world,
        Command24.outboundRegisterOhReq,
        Command24.outboundRegisterOhRes,
        (RegisterOhResponse()..status = Status.OK).writeToBuffer(),
      );
    });

    test('lets an ack finish first', () async {
      final world = await _World.connected();
      final oh = await derivedRegistration(
        protocol24: true,
        channelId: 'channel',
        serverEndpoint: '10.0.0.1:1',
      );
      await world.apply(3);
      unawaited(world.client.ackFetch(oh, 1));
      await finishes(
        world,
        Command24.outboundAckFetchReq,
        Command24.outboundAckFetchRes,
        (AckFetchResponse()..status = Status.OK).writeToBuffer(),
      );
    });

    test('lets a subscription finish first', () async {
      final oh = await derivedRegistration(
        protocol24: true,
        channelId: 'channel',
        serverEndpoint: '10.0.0.1:1',
      );
      // subscribed as soon as the connection stands
      final world = await _World.connected(mailboxes: [oh]);
      await world.apply(3);
      await finishes(
        world,
        Command24.outboundSubscribeReq,
        Command24.outboundSubscribeRes,
        (SubscribeResponse()..status = Status.OK).writeToBuffer(),
      );
    });

    test('lets a send that waits finish first', () async {
      final world = await _World.connected();
      final first = world.socket;
      await world.apply(3);
      // a frame the node does not take, anew before it counts as stalled
      var stall = first.stall = Completer<void>();
      world.peer()!.requestPeerList();
      for (var i = 0; i < 130 && world.peer()!.canSendCommands; i++) {
        await world.seconds(1);
        if (i % 20 != 19 || !world.peer()!.canSendCommands) continue;
        final taken = stall;
        stall = first.stall = Completer<void>();
        world.peer()!.requestPeerList();
        taken.complete();
      }
      expect(world.peer()!.canSendCommands, isFalse);
      await world.seconds(3);
      expect(first.destroyed, isFalse);
      first.stall = null;
      stall.complete();
      await world.settle();
      await world.seconds(1);
      expect(first.destroyed, isTrue);
    });

    test('fetches the mailbox as soon as its host is back', () async {
      // only with another node connected is there no catch-up of its own
      final world = await _World.connected(nodes: 2);
      final oh = await derivedRegistration(
        protocol24: true,
        channelId: 'channel',
        serverEndpoint: '10.0.0.1:1',
      );
      await world.client.restoreOutboundHandle(oh);
      final first = world.dials
          .firstWhere((d) => d.address == '10.0.0.1:1')
          .socket;
      await world.apply(3);
      await world.until(() => first.destroyed);
      final next = world.dials
          .lastWhere((d) => d.address == '10.0.0.1:1')
          .socket;
      await waitFor(
        () => world.got(Command24.outboundFetchReq, next).isNotEmpty,
        timeout: const Duration(milliseconds: 700),
      );
    });

    for (final byTheNode in [false, true]) {
      test('${byTheNode ? 'by the node ' : ''}does not count against the '
          'mailbox host for 25 s', () async {
        final counted = <int>[];
        final previous = RpDiag.sink;
        final wasEnabled = RpDiag.enabled;
        RpDiag.sink = (event) {
          if (event.name == DiagEvt.ohUnreachable) {
            counted.add(event.attrs[DiagKey.failCount] as int);
          }
        };
        RpDiag.setEnabled(true);
        addTearDown(() {
          RpDiag.setEnabled(wasEnabled);
          RpDiag.sink = previous;
        });
        // only with another node connected does a fetch count
        final world = await _World.connected(nodes: 2);
        final oh = await derivedRegistration(
          protocol24: true,
          channelId: 'channel',
          serverEndpoint: '10.0.0.1:1',
        );
        await world.client.restoreOutboundHandle(oh);
        final first = world.dials
            .firstWhere((d) => d.address == '10.0.0.1:1')
            .socket;
        world.unreachable.add('10.0.0.1:1');
        await world.apply(2);
        if (byTheNode) {
          first.drop();
          await world.settle();
        } else {
          await world.until(() => first.destroyed);
        }
        await world.seconds(23);
        expect(await world.client.fetchMessages(oh), isEmpty);
        expect(counted, isEmpty);
        await world.seconds(2);
        expect(await world.client.fetchMessages(oh), isEmpty);
        expect(counted, [1]);
      });
    }
  });
}
