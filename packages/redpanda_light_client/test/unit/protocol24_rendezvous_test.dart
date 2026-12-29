/// The channel rendezvous on protocol 24: the commands and answers of
/// `vectors/redpandaj/dht-record-v24.json`, the merge of both participants and
/// the client against the node of `helpers/node24.dart`.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart';
import 'package:hex/hex.dart';
import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/client/rendezvous_timing.dart';
import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/dht_record_v24.dart';
import 'package:redpanda_light_client/src/crypto/policy/policy_view.dart';
import 'package:redpanda_light_client/src/crypto/proto/proto.dart';
import 'package:redpanda_light_client/src/crypto/rendezvous_manager.dart';
import 'package:redpanda_light_client/src/crypto/rendezvous_record_format.dart';
import 'package:redpanda_light_client/src/crypto/suite/suite.dart';
import 'package:redpanda_light_client/src/domain/counterpart_oh_update.dart';
import 'package:redpanda_light_client/src/domain/oh_descriptor.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';
import 'package:redpanda_light_client/src/garlic/garlic_builder.dart';
import 'package:redpanda_light_client/src/garlic/onion_open_v24.dart';
import 'package:redpanda_light_client/src/garlic/onion_packet_v24.dart';
import 'package:redpanda_light_client/src/garlic/return_path24.dart';
import 'package:redpanda_light_client/src/generated/commands.pb.dart';
import 'package:redpanda_light_client/src/generated/outbound.pb.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import 'package:redpanda_light_client/src/network/v24/frame_type.dart';
import 'package:redpanda_light_client/src/peer_repository.dart';
import 'package:test/test.dart';

import '../helpers/derived_registration.dart';
import '../helpers/fake_time.dart';
import '../helpers/memory_crypto_store.dart';
import '../helpers/node24.dart';
import '../helpers/policy_vectors.dart';
import '../helpers/socket24.dart';
import '../helpers/wait_for.dart';

/// Takes every suite.
class _AnyPolicy implements PolicyView {
  @override
  bool accepts(SuiteId id) => true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _node = '10.0.0.1:1';
const _channel = 'channel';
const _day = Duration.millisecondsPerDay;
const _minute = Duration.millisecondsPerMinute;
const _v24 = RendezvousRecordFormat24();
final _secret = List.filled(32, 2);

/// Ten minutes after a midnight UTC, within the validity of the bundles.
const _nowMs = (node24Now * 1000 ~/ _day + 1) * _day + 10 * _minute;

Uint8List _unhex(Object? text) =>
    Uint8List.fromList(HEX.decode(text as String));

/// The mailboxes of the participants, by number.
final Map<int, OHDescriptor> _mailboxes = {};

OHDescriptor _mailbox(int n) => _mailboxes[n]!;

RendezvousManager _side({
  required bool isCreator,
  required int mailbox,
  RendezvousRecordFormat format = _v24,
}) => RendezvousManager(format)
  ..register(
    _channel,
    channelSecret: _secret,
    isCreator: isCreator,
    ownName: isCreator ? 'creator' : 'joiner',
  )
  ..setOwnOhs(_channel, [_mailbox(mailbox)]);

final _vectors =
    jsonDecode(
          File(
            'test/crypto_core/vectors/redpandaj/dht-record-v24.json',
          ).readAsStringSync(),
        )
        as Map<String, dynamic>;

Map<String, dynamic> get _vector => (_vectors['records'] as List)
    .cast<Map<String, dynamic>>()
    .singleWhere((r) => r['kind'] == DhtRecordKind.channel.code);

/// Opens a packet of one hop, whichever of the two identities it is.
Future<Uint8List> _open(List<int> packet) async {
  final file =
      jsonDecode(
            File(
              'test/crypto_core/vectors/redpandaj/key-bundle.json',
            ).readAsStringSync(),
          )
          as Map<String, dynamic>;
  for (final bundle in (file['bundles'] as List).reversed) {
    final key = PrivateKey(
      const AlgId(0x0181),
      _unhex((bundle as Map)['kemKeys'][0]['seed']),
    );
    try {
      return await openOnionLayerV24(packet, key, crypto.registry.findOnion);
    } on OnionRejected {
      continue;
    }
  }
  throw StateError('no hop opens the packet');
}

typedef _Lookup = ({Uint8List location, Uint8List signerId, ReturnPath24 back});

_Lookup _lookup(Uint8List inner) => (
  location: inner.sublist(1, 21),
  signerId: inner.sublist(21, 53),
  back: ReturnPath24.deserialize(inner.sublist(53), crypto.registry.findOnion),
);

/// A connected client on protocol 24 that knows a relay, with one channel and
/// one mailbox. The node collects the lookups and stores and delivers answers.
class _World {
  final FakeTime time = FakeTime(DateTime.fromMillisecondsSinceEpoch(_nowMs));
  final List<StateUpdate> updates = [];
  late final RedPandaLightClient client;
  late final Socket24 socket;
  final List<MailItem> _mail = [];
  int _cursor = 0;

  static Future<_World> connect({required bool isCreator}) async {
    final world = _World();
    final start = world.time.now;
    final node = Node24(
      await Node24Identity.load(),
      epoch: 1,
      signedPolicy: vectorPolicy('baseline'),
    );
    node.responder = (type, body) async {
      if (type != Command24.outboundFetchReq.byte) return null;
      final response = FetchResponse()
        ..status = Status.OK
        ..nextCursor = Int64(world._cursor += 1)
        ..items.addAll(world._mail);
      world._mail.clear();
      return (
        type: Command24.outboundFetchRes.byte,
        body: response.writeToBuffer(),
      );
    };
    world.socket = Socket24(node);
    final keys = await KeyPair.generate();
    var dialled = false;
    final client = world.client = RedPandaLightClient(
      selfNodeId: NodeId.fromPublicKey(keys),
      selfKeys: keys,
      seeds: [_node],
      protocol24: true,
      testRootJson: testnetRootJson,
      peerRepository: InMemoryPeerRepository(),
      socketFactory: (host, port) async {
        if ('$host:$port' != _node || dialled) {
          throw const SocketException('unreachable in this test');
        }
        dialled = true;
        return world.socket;
      },
      now: world.time.clock,
      elapsed: () => world.time.now.difference(start),
      createTimer: world.time.create,
      rendezvousTiming: RendezvousTiming(
        prePublishHoldMax: const Duration(milliseconds: 200),
        yesterdayOffsetMin: const Duration(milliseconds: 1),
        yesterdayOffsetMax: const Duration(milliseconds: 2),
      ),
    );
    addTearDown(client.disconnect);
    final sub = client.stateUpdates.listen(world.updates.add);
    addTearDown(sub.cancel);
    await useMemoryCryptoStore(client);
    await waitFor(() => client.peerForTesting(_node)?.canSendCommands == true);
    // the relay, known from its bundle
    await client.bundleVerifier!.verify(
      (await Node24Identity.load(1)).signedBundle,
    );
    client.addChannelKeys(
      _channel,
      List.filled(32, 1),
      isChannelCreator: isCreator,
      channelSecret: _secret,
    );
    await client.restoreOutboundHandle(
      await derivedRegistration(
        protocol24: true,
        channelId: _channel,
        serverEndpoint: _node,
        lifetime: const Duration(days: 90),
      ),
    );
    return world;
  }

  /// The innermost layers of [command] the node has got, oldest first.
  Future<List<Uint8List>> commands(int command) async => [
    for (final frame in [...socket.node.received])
      if (frame.type == Command24.flaschenpostV2.byte)
        if (await _open(frame.body) case final inner when inner[0] == command)
          inner,
  ];

  /// Waits until the node has got [count] layers of [command].
  Future<List<Uint8List>> awaited(int command, int count) async {
    final elapsed = Stopwatch()..start();
    while (true) {
      final found = await commands(command);
      if (found.length >= count) return found;
      if (elapsed.elapsed > const Duration(seconds: 15)) {
        fail('not $count packets of command $command');
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  Future<List<_Lookup>> lookups(int count) async => [
    for (final inner in await awaited(GarlicBuilder.cmdRecordLookup, count))
      _lookup(inner),
  ];

  /// Delivers [payload] as the answer to [lookup].
  Future<void> answer(_Lookup lookup, List<int> payload) async {
    _mail.add(
      MailItem()
        ..payload = payload
        ..sessionTag = lookup.back.ackSessionTag,
    );
    final mailbox = client.registeredOutboundHandles.single;
    await client.fetchMessages(mailbox);
  }

  Future<Uint8List> stored() async =>
      (await awaited(GarlicBuilder.cmdRecordStore, 1)).first.sublist(5);
}

void main() {
  setUpAll(() async {
    for (final n in [1, 2, 7]) {
      _mailboxes[n] = await contact24(n, endpoint: _node);
    }
  });

  group('the vectors of the node', () {
    final record = _vector;
    final secret = _unhex(record['secret']);
    final timestamp = record['timestampMs'] as int;

    test('an address is the location and the signer of the day', () async {
      final address = await _v24.address(secret, timestamp);
      expect(HEX.encode(address.recordKey), record['location']);
      expect(HEX.encode(address.signerId), record['signerId']);
    });

    test('the store and lookup commands are built byte for byte', () async {
      final suite = crypto.registry.findOnion(StandardSuites.onionC1)!;
      final policy = _AnyPolicy();
      final pair = await suite.dh.generateKeyPair();
      final hops = [
        GarlicHop(
          nodeId: Uint8List(20),
          encryptionPublicKey: pair.publicKey.bytes,
        ),
      ];
      Future<String> inner(Uint8List packet) async => HEX.encode(
        await openOnionLayerV24(
          packet,
          pair.privateKey,
          crypto.registry.findOnion,
        ),
      );
      final store = (await _v24.open(
        secret,
        _unhex(record['foundAnswer']).sublist(1),
        askedAtMs: timestamp,
        nowMs: _vectors['now'] as int,
      ));
      // the content of the vector is not a channel's: found, not readable
      expect(store, isNull);
      expect(
        await inner(
          await OnionPacketV24.recordStore(
            policy: policy,
            suite: suite,
            hops: hops,
            kademliaStore: _unhex(record['foundAnswer']).sublist(1),
          ),
        ),
        record['recordStoreCommand'],
      );
      expect(
        await inner(
          await OnionPacketV24.recordLookup(
            policy: policy,
            suite: suite,
            hops: hops,
            recordKey: _unhex(record['location']),
            signerId: _unhex(record['signerId']),
            returnPath: ReturnPath24.deserialize(
              _unhex(_vectors['returnPath']),
              crypto.registry.findOnion,
            ),
          ),
        ),
        record['recordLookupCommand'],
      );
      final found = KademliaStore.fromBuffer(
        _unhex(record['foundAnswer']).sublist(1),
      );
      expect(
        await DhtRecordV24.find(
          crypto.registry,
          found.record.writeToBuffer(),
          kind: DhtRecordKind.channel,
          secret: secret,
          day: record['day'] as int,
          nowMs: _vectors['now'] as int,
        ),
        isNotNull,
      );
      expect(record['notFoundAnswer'], '00');
    });

    test('a lookup fits a cell over every path', () {
      for (final id in crypto.registry.shipped(Layer.onion)) {
        final suite = crypto.registry.findOnion(id)!;
        for (var back = 0; back <= ReturnPath24.maxHops; back++) {
          final length =
              1 + 20 + 32 + ReturnPath24.serializedLength(suite, back);
          for (var hops = 1; hops <= ReturnPath24.maxHops; hops++) {
            expect(
              length,
              lessThanOrEqualTo(OnionPacketV24.maxPlaintextLength(suite, hops)),
            );
          }
        }
        // ignore: avoid_print
        print(
          '$id: lookup ${53 + ReturnPath24.serializedLength(suite, 4)} of '
          '${OnionPacketV24.maxPlaintextLength(suite, 4)} bytes',
        );
      }
    });
  });

  group('two participants', () {
    for (final format in [const RendezvousRecordFormat23(), _v24]) {
      test('keep both entries with ${format.runtimeType}', () async {
        final creator = _side(isCreator: true, mailbox: 1, format: format);
        final joiner = _side(isCreator: false, mailbox: 2, format: format);
        Future<ResolvedRecord?> read(RendezvousManager by, Uint8List store) =>
            by.applyStore(
              _channel,
              store,
              askedAtMs: _nowMs,
              nowMs: _nowMs + 2,
            );

        final first = (await creator.buildSignedStore(_channel, _nowMs))!;
        expect((await read(joiner, first))!.counterpartOhs, [_mailbox(1)]);
        final both = (await joiner.buildSignedStore(_channel, _nowMs + 1))!;
        expect((await read(creator, both))!.counterpartOhs, [_mailbox(2)]);
      });

      test('repair two blind writes with ${format.runtimeType}', () async {
        final creator = _side(isCreator: true, mailbox: 1, format: format);
        final joiner = _side(isCreator: false, mailbox: 2, format: format);
        await creator.buildSignedStore(_channel, _nowMs);
        final newer = (await joiner.buildSignedStore(_channel, _nowMs + 1))!;

        final read = await creator.applyStore(
          _channel,
          newer,
          askedAtMs: _nowMs,
          nowMs: _nowMs + 2,
        );
        expect(read!.needsRepair, isTrue);

        final opened = (await format.open(
          _secret,
          (await creator.buildSignedStore(_channel, _nowMs + 2))!,
          askedAtMs: _nowMs,
          nowMs: _nowMs + 3,
        ))!;
        expect(opened.timestampMs, greaterThan(_nowMs + 1));
        expect([
          for (final entry in opened.entries) ...entry.ohs,
        ], unorderedEquals([_mailbox(1), _mailbox(2)]));
      });

      test(
        'stay on the day of the record with ${format.runtimeType}',
        () async {
          const lastMs = (_nowMs ~/ _day + 1) * _day - 1;
          final creator = _side(isCreator: true, mailbox: 1, format: format);
          final joiner = _side(isCreator: false, mailbox: 2, format: format);
          final seen = (await creator.buildSignedStore(_channel, lastMs))!;
          await joiner.applyStore(
            _channel,
            seen,
            askedAtMs: lastMs,
            nowMs: lastMs,
          );

          final opened = await format.open(
            _secret,
            (await joiner.buildSignedStore(_channel, lastMs))!,
            askedAtMs: lastMs,
            nowMs: lastMs,
          );
          expect(opened?.timestampMs, lastMs);
        },
      );
    }

    test('a record of one protocol is nothing on the other', () async {
      const v23 = RendezvousRecordFormat23();
      for (final (writer, reader) in [(v23, _v24), (_v24, v23)]) {
        final store = await _side(
          isCreator: true,
          mailbox: 1,
          format: writer,
        ).buildSignedStore(_channel, _nowMs);
        final other = _side(isCreator: false, mailbox: 2, format: reader);
        expect(
          await other.applyStore(
            _channel,
            store!,
            askedAtMs: _nowMs,
            nowMs: _nowMs,
          ),
          isNull,
        );
        expect(other.knowsCounterpartEntry(_channel), isFalse);
      }
    });

    test('a record is nothing for another day, when changed or old', () async {
      final store = (await _side(
        isCreator: true,
        mailbox: 1,
      ).buildSignedStore(_channel, _nowMs))!;
      Future<Object?> read(List<int> bytes, {int asked = _nowMs, int? now}) =>
          _v24.open(_secret, bytes, askedAtMs: asked, nowMs: now ?? _nowMs);

      expect(await read(store), isNotNull);
      expect(await read(store, asked: _nowMs - _day), isNull);
      expect(await read(store, now: _nowMs + 50 * 3600000 + 1), isNull);
      final changed = Uint8List.fromList(store)..[store.length - 1] ^= 1;
      expect(await read(changed), isNull);
    });

    test('a record of another signer at the location is nothing', () async {
      final foreign = (_vectors['negative'] as List)
          .cast<Map<String, dynamic>>()
          .singleWhere((c) => c['name'] == 'channel-anotherSigner');
      final record = _unhex(foreign['record']);
      // KademliaStore { DhtRecord record = 6; }
      final store = encodeFieldEntries(6, [record]);
      expect(KademliaStore.fromBuffer(store).hasRecord(), isTrue);
      final day = foreign['day'] as int;
      expect(
        await _v24.open(
          _unhex(foreign['secret']),
          store,
          askedAtMs: day * _day,
          nowMs: _vectors['now'] as int,
        ),
        isNull,
      );
    });
  });

  group('the client', () {
    for (final isCreator in [true, false]) {
      final role = isCreator ? 'creator' : 'joiner';
      test('as $role reads, merges and publishes', () async {
        final other = _side(isCreator: !isCreator, mailbox: 7);
        final theirs = (await other.buildSignedStore(_channel, _nowMs))!;
        final world = await _World.connect(isCreator: isCreator);
        await world.time.advance(const Duration(seconds: 3));

        final today = await _v24.address(_secret, _nowMs);
        final lookup = (await world.lookups(1)).firstWhere(
          (l) => HEX.encode(l.location) == HEX.encode(today.recordKey),
        );
        expect(lookup.signerId, today.signerId);
        await world.answer(lookup, [1, ...theirs]);

        final mine = await world.stored();
        final read = await other.applyStore(
          _channel,
          mine,
          askedAtMs: _nowMs,
          nowMs: _nowMs + 5000,
        );
        expect(read!.counterpartOhs!.single.handleId, hasLength(20));
        final entries = (await _v24.open(
          _secret,
          mine,
          askedAtMs: _nowMs,
          nowMs: _nowMs + 5000,
        ))!.entries;
        expect([
          for (final entry in entries) ...entry.ohs,
        ], contains(_mailbox(7)));
        expect(entries, hasLength(2));
      });
    }

    test('finds the record of yesterday after midnight', () async {
      const before = _nowMs - 20 * _minute;
      final theirs = (await _side(
        isCreator: true,
        mailbox: 7,
      ).buildSignedStore(_channel, before))!;
      final world = await _World.connect(isCreator: false);
      await world.time.advance(const Duration(seconds: 3));

      final yesterday = await _v24.address(_secret, before);
      final today = await _v24.address(_secret, _nowMs);
      expect(today.recordKey, isNot(yesterday.recordKey));
      expect(today.signerId, isNot(yesterday.signerId));
      final sent = await world.lookups(2);
      final asked = sent.singleWhere(
        (l) => HEX.encode(l.location) == HEX.encode(yesterday.recordKey),
      );
      expect(asked.signerId, yesterday.signerId);
      await world.answer(asked, [1, ...theirs]);

      await waitFor(
        () => world.updates.whereType<CounterpartOhUpdate>().isNotEmpty,
        description: 'the mailbox of the creator',
      );
      expect(world.updates.whereType<CounterpartOhUpdate>().first.descriptors, [
        _mailbox(7),
      ]);
    });
  });
}
