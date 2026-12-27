import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart' as fixnum;
import 'package:hex/hex.dart';
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/client/rendezvous_timing.dart';
import 'package:redpanda_light_client/src/garlic/garlic_builder.dart';
import 'package:redpanda_light_client/src/generated/outbound.pb.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import 'package:redpanda_light_client/src/peer_repository.dart';

import 'garlic_test_utils.dart';
import 'wait_for.dart';

/// A request the node received and has not answered. [answer] sends on the
/// connection the request came in on, and nothing once that one is gone.
class HeldRequest {
  HeldRequest(this.command, this.payload, this.answer);

  final int command;
  final Uint8List payload;
  final void Function(List<int> protobuf) answer;
}

/// A scripted full node with its own identity: it announces a public key, so
/// the client knows its node id and can use it as a garlic hop. The exchange
/// stays plaintext (`ActivePeer.plaintextTransportForTesting`).
class ScriptedNode implements Socket {
  ScriptedNode._(this.endpoint, this.hop, this._export);

  static Future<ScriptedNode> create(String address, int seed) async {
    final keys = await TestHopKeys.generate();
    final export = Uint8List.fromList([
      ...List<int>.generate(32, (i) => i + seed),
      ...keys.publicKey,
    ]);
    final nodeId = NodeId.fromPublicKeyBytes(export);
    return ScriptedNode._(
      address,
      TestHop(Uint8List.fromList(HEX.decode(nodeId.toHex())), keys),
      export,
    );
  }

  final String endpoint;
  final TestHop hop;
  final Uint8List _export;

  /// False: the node does not announce its public key, so the client knows
  /// neither its node id nor a key to use it as a hop.
  bool announcesKey = true;

  /// Status of the answers to register (150) and fetch (152).
  Status registerStatus = Status.OK;

  /// False: registrations are received and never answered.
  bool answersRegistration = true;

  /// False: fetches are received and never answered.
  bool answersFetch = true;

  /// If set, decides per fetch instead of [answersFetch].
  bool Function(FetchRequest request)? answersFetchIf;

  /// Requests with these commands (150, 152, 156) go to [held] instead of
  /// being answered.
  final Set<int> hold = {};
  final List<HeldRequest> held = [];

  /// Connections accepted so far.
  int connections = 0;

  /// Sends a fetch answer of its own accord on the current connection.
  void sendFetchAnswer(List<int> protobuf) => _sendFrame(153, protobuf);

  /// Sends a Notify (161) for the mailbox [ohId].
  void sendNotify(List<int> ohId) =>
      _sendFrame(161, (Notify()..ohId = ohId).writeToBuffer());

  /// False: no new connection is accepted.
  bool reachable = true;

  /// Sends a register answer with [protobuf] as its body.
  void sendRegisterAnswer(List<int> protobuf) => _sendFrame(151, protobuf);

  /// Runs when a registration arrives, before it is answered.
  void Function()? onRegistration;

  /// Sends a register answer of its own accord, e.g. a late one.
  void answerRegistration(Status status, {fixnum.Int64? expiresAtMs}) =>
      _sendFrame(
        151,
        (RegisterOhResponse()
              ..status = status
              ..expiresAtMs = expiresAtMs ?? fixnum.Int64.ZERO)
            .writeToBuffer(),
      );
  Status fetchStatus = Status.OK;

  /// Delivered with the next fetch.
  final List<MailItem> mailbox = [];

  final List<RegisterOhRequest> registrations = [];
  final List<FetchRequest> fetches = [];
  final List<SubscribeRequest> subscribes = [];

  /// Flaschenpost v2 packets (142).
  final List<Uint8List> garlic = [];

  /// Direct deposits (141).
  final List<Uint8List> directPuts = [];

  var _incoming = StreamController<Uint8List>();
  final List<int> _buffer = [];
  bool _helloAnswered = false;

  static const _framed = {8, 120, 121, 122, 130, 141, 142, 150, 152, 156, 159};

  /// Accepts a new connection after the last one was dropped ([destroy]).
  void _accept() {
    connections++;
    if (!_incoming.isClosed) return;
    _incoming = StreamController<Uint8List>();
    _buffer.clear();
    _helloAnswered = false;
  }

  void _send(List<int> data) {
    if (!_incoming.isClosed) _incoming.add(Uint8List.fromList(data));
  }

  void _sendFrame(int command, List<int> protobuf) {
    final length = ByteData(4)..setInt32(0, protobuf.length);
    _send([command, ...length.buffer.asUint8List(), ...protobuf]);
  }

  @override
  void add(List<int> data) {
    _buffer.addAll(data);
    if (!_helloAnswered) {
      if (_buffer.length < 30) return;
      _buffer.removeRange(0, 30);
      _helloAnswered = true;
      _send([...'k3gV'.codeUnits, 22, 0, ...Uint8List(24)]);
    }
    while (_buffer.isNotEmpty) {
      final command = _buffer.first;
      if (command == 1) {
        _buffer.removeAt(0);
        if (announcesKey) _send([2, ..._export]);
      } else if (command == 3) {
        if (_buffer.length < 33) return;
        _buffer.removeRange(0, 33);
      } else if (_framed.contains(command)) {
        if (_buffer.length < 5) return;
        final length = ByteData.sublistView(
          Uint8List.fromList(_buffer.sublist(1, 5)),
        ).getInt32(0);
        if (_buffer.length < 5 + length) return;
        final payload = Uint8List.fromList(_buffer.sublist(5, 5 + length));
        _buffer.removeRange(0, 5 + length);
        _handle(command, payload);
      } else {
        _buffer.removeAt(0);
      }
    }
  }

  void _handle(int command, Uint8List payload) {
    if (hold.contains(command)) {
      final connection = _incoming;
      if (command == 150) {
        registrations.add(RegisterOhRequest.fromBuffer(payload));
      }
      if (command == 152) fetches.add(FetchRequest.fromBuffer(payload));
      held.add(
        HeldRequest(command, payload, (protobuf) {
          if (!identical(connection, _incoming)) return;
          // The answer command is the request's plus one.
          _sendFrame(command + 1, protobuf);
        }),
      );
      return;
    }
    switch (command) {
      case 141:
        directPuts.add(payload);
      case 142:
        garlic.add(payload);
      case 150:
        final request = RegisterOhRequest.fromBuffer(payload);
        registrations.add(request);
        onRegistration?.call();
        if (!answersRegistration) return;
        answerRegistration(
          registerStatus,
          expiresAtMs: request.requestedExpiresAt,
        );
      case 152:
        final fetch = FetchRequest.fromBuffer(payload);
        fetches.add(fetch);
        if (!(answersFetchIf?.call(fetch) ?? answersFetch)) return;
        final response = FetchResponse()
          ..status = fetchStatus
          ..nextCursor = fixnum.Int64.ZERO;
        if (fetchStatus == Status.OK) {
          response.items.addAll(mailbox);
          mailbox.clear();
        }
        _sendFrame(153, response.writeToBuffer());
      case 156:
        _sendFrame(
          157,
          (AckFetchResponse()..status = Status.OK).writeToBuffer(),
        );
      case 159:
        subscribes.add(SubscribeRequest.fromBuffer(payload));
        _sendFrame(
          160,
          (SubscribeResponse()..status = Status.OK).writeToBuffer(),
        );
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

/// A client connected to [nodes], with further relay candidates (three by
/// default) that are known but never reachable.
class ScriptedNetwork {
  ScriptedNetwork._(
    this.client,
    this.nodes,
    this.relays,
    this.dialled,
    this.directory,
    this.answerTimeout,
  );

  final RedPandaLightClient client;

  /// The client's peer directory.
  final PeerRepository directory;
  final List<ScriptedNode> nodes;
  final List<TestHop> relays;

  /// Every address the client tried to dial.
  final List<String> dialled;

  /// How long the client waits for a node's answer to a registration,
  /// renewal or ack. A test that waits for such a timeout waits this long.
  final Duration answerTimeout;

  /// Added to the client clock.
  Duration clockOffset = Duration.zero;

  /// Added to the client's monotonic clock.
  Duration elapsedOffset = Duration.zero;

  static Future<ScriptedNetwork> start({
    int nodeCount = 1,
    // Real answers come at once from a scripted node, so a second is plenty
    // (the client's own default is 10 s).
    Duration fetchResponseTimeout = const Duration(seconds: 1),
    Duration ohResponseTimeout = const Duration(seconds: 1),
    Duration connectionCheckInterval = const Duration(seconds: 3),
    // Relay candidates in the peer directory.
    int relayCount = 3,
    bool announcesKey = true,
    // Fewer than [nodeCount] beyond the client's connection limit.
    int? connected,
    Future<List<InternetAddress>> Function(String host)? lookup,
    RendezvousTiming? rendezvousTiming,
  }) async {
    final nodes = [
      for (var i = 0; i < nodeCount; i++)
        await ScriptedNode.create('node$i:5000', 10 + i)
          ..announcesKey = announcesKey,
    ];
    final repo = InMemoryPeerRepository();
    final relays = <TestHop>[
      for (var i = 0; i < relayCount; i++) await TestHop.generate(i + 1),
    ];
    final keys = await KeyPair.generate();
    final dialled = <String>[];
    final watch = Stopwatch()..start();
    late final ScriptedNetwork network;
    final client = RedPandaLightClient(
      selfNodeId: NodeId.fromPublicKey(keys),
      selfKeys: keys,
      seeds: [for (final node in nodes) node.endpoint],
      peerRepository: repo,
      fetchResponseTimeout: fetchResponseTimeout,
      ohResponseTimeout: ohResponseTimeout,
      connectionCheckInterval: connectionCheckInterval,
      lookup: lookup,
      rendezvousTiming: rendezvousTiming,
      now: () => DateTime.now().add(network.clockOffset),
      elapsed: () => watch.elapsed + network.elapsedOffset,
      socketFactory: (host, port) async {
        dialled.add('$host:$port');
        for (final node in nodes) {
          if (node.endpoint == '$host:$port' && node.reachable) {
            return node.._accept();
          }
        }
        throw const SocketException('unreachable in this test');
      },
    );
    network = ScriptedNetwork._(
      client,
      nodes,
      relays,
      dialled,
      repo,
      ohResponseTimeout,
    );
    await client.connect();
    await waitFor(
      () => client.activePeerAddresses.length == (connected ?? nodeCount),
      timeout: const Duration(seconds: 15),
      description: 'all scripted nodes connected',
    );
    // The public keys arrive right after the magic.
    await waitFor(
      () => client.activePeerAddresses.every(
        (address) =>
            !announcesKey || repo.getPeer(address)?.encryptionPublicKey != null,
      ),
      timeout: const Duration(seconds: 15),
      description: 'the public keys of the scripted nodes',
    );
    // A node that announces no key leaves nothing to wait for.
    if (!announcesKey) {
      await Future.delayed(const Duration(milliseconds: 200));
    }
    // Only now the relays: the client dials at most five addresses per
    // connection check, so known earlier they would take dial slots from the
    // nodes, which would then wait for a later check.
    for (var i = 0; i < relayCount; i++) {
      repo.updatePeer(
        '10.7.0.$i:5000',
        nodeId: HEX.encode(relays[i].nodeId),
        encryptionPublicKey: HEX.encode(relays[i].keys.publicKey),
      );
    }
    return network;
  }

  int get registrationCount =>
      nodes.fold(0, (sum, node) => sum + node.registrations.length);

  // Tests ask again and again: each packet is peeled once.
  final _peeled = Expando<PeeledPacket>();

  /// Every garlic packet sent so far, peeled to its delivery.
  Future<List<PeeledPacket>> peeled() async {
    final keyring = [...relays, for (final node in nodes) node.hop];
    return [
      for (final node in nodes)
        for (final packet in List.of(node.garlic))
          _peeled[packet] ??= await peel(packet, keyring),
    ];
  }
}

/// The delivery inside a garlic packet: its command, target mailbox, the hops
/// it travelled, the ack tag it asks for and the deposited payload.
class PeeledPacket {
  PeeledPacket(
    this.cmd,
    this.ohId,
    this.route,
    this.ackTag,
    this.payload, {
    this.returnRoute = const [],
  });

  final int cmd;
  final Uint8List ohId;

  /// Node ids (hex) of the hops, in order.
  final List<String> route;
  final Uint8List? ackTag;
  final Uint8List payload;

  /// Node ids (hex) of the hops of the return path, in order.
  final List<String> returnRoute;
}

Future<PeeledPacket> peel(Uint8List packet, List<TestHop> keyring) async {
  final route = <String>[];
  while (true) {
    final parsed = ParsedPacket.parse(packet);
    final hop = keyring.firstWhere(
      (h) => HEX.encode(h.nodeId) == HEX.encode(parsed.nextHop),
      orElse: () => fail('next hop outside the keyring'),
    );
    route.add(HEX.encode(hop.nodeId));
    final plain = await parsed.decryptLayer(hop.keys.privateKey);
    final cmd = plain[0];
    if (cmd == GarlicBuilder.cmdForward) {
      packet = GarlicBuilder.buildPacket(
        plain.sublist(1, 21),
        plain.sublist(21),
      );
      continue;
    }
    if (cmd == GarlicBuilder.cmdRecordLookup ||
        cmd == GarlicBuilder.cmdRecordStore) {
      return PeeledPacket(cmd, Uint8List(0), route, null, Uint8List(0));
    }
    final ohId = Uint8List.fromList(plain.sublist(1, 21));
    Uint8List? ackTag;
    final returnRoute = <String>[];
    var offset = 21;
    if (cmd == GarlicBuilder.cmdDeliverTagged) {
      offset = 37;
    } else if (cmd == GarlicBuilder.cmdDeliverAcked) {
      final at = 22 + plain[21];
      ackTag = Uint8List.fromList(plain.sublist(at + 20, at + 36));
      for (var i = 0; i < plain[at + 36]; i++) {
        final start = at + 37 + i * 52;
        returnRoute.add(HEX.encode(plain.sublist(start, start + 20)));
      }
      offset = at + 37 + plain[at + 36] * 52;
    }
    final length = ByteData.sublistView(plain).getUint32(offset);
    return PeeledPacket(
      cmd,
      ohId,
      route,
      ackTag,
      Uint8List.fromList(plain.sublist(offset + 4, offset + 4 + length)),
      returnRoute: returnRoute,
    );
  }
}
