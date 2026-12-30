/// A 1:1 chat after a restart with the other protocol and the same database:
/// two clients against the node of `helpers/node24.dart`, which keeps the
/// records and hands deposits to the other one.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart';
import 'package:hex/hex.dart';
import 'package:redpanda_light_client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/client/rendezvous_timing.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';
import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/rendezvous_manager.dart';
import 'package:redpanda_light_client/src/crypto/rendezvous_record_format.dart';
import 'package:redpanda_light_client/src/garlic/onion_open_v24.dart';
import 'package:redpanda_light_client/src/garlic/return_path24.dart';
import 'package:redpanda_light_client/src/network/v24/frame_type.dart';
import 'package:test/test.dart';

import '../helpers/derived_registration.dart';
import '../helpers/fake_time.dart';
import '../helpers/garlic_test_utils.dart';
import '../helpers/memory_crypto_store.dart';
import '../helpers/node24.dart';
import '../helpers/policy_vectors.dart';
import '../helpers/socket24.dart';
import '../helpers/wait_for.dart';
import 't160_t161_pairing_test.dart' as v23;

const _node = '10.0.0.1:1';
const _channel = 'channel';
const _day = Duration.millisecondsPerDay;
const _minute = Duration.millisecondsPerMinute;
final _secret = List.filled(32, 2);

/// Ten minutes after a midnight UTC, within the validity of the bundles.
const _nowMs = (node24Now * 1000 ~/ _day + 1) * _day + 10 * _minute;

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
      Uint8List.fromList(
        HEX.decode((bundle as Map)['kemKeys'][0]['seed'] as String),
      ),
    );
    try {
      return await openOnionLayerV24(packet, key, crypto.registry.findOnion);
    } on OnionRejected {
      continue;
    }
  }
  throw StateError('no hop opens the packet');
}

int _uint32(List<int> bytes, int at) =>
    ByteData.sublistView(Uint8List.fromList(bytes), at, at + 4).getUint32(0);

/// The records and the mailboxes both clients share.
class _Net {
  final Map<String, Uint8List> records = {};
  final List<_Side> sides = [];

  /// Lets time pass on both sides until [done].
  Future<void> until(bool Function() done, String what) async {
    for (var round = 0; round < 200; round++) {
      for (final side in sides) {
        await side.time.advance(const Duration(seconds: 1));
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await side.pump();
        // the poll cycle paces itself by the real clock
        await side.client.sweepOhRedundancy();
        for (final mailbox in side.client.registeredOutboundHandles) {
          if (mailbox.form == MailboxForm.v24) {
            final fetched = await side.client.fetchMessages(mailbox);
            side.received.addAll(fetched.map((m) => m.body.text));
          }
        }
      }
      if (done()) return;
    }
    fail('not reached: $what');
  }
}

/// A connected client on protocol 23 with a node and relays of its own.
class _Side23 {
  late final RedPandaLightClient client;
  late final v23.ScriptedNode node;
  late final List<TestHop> relays;
  late final OHRegistration mailbox;
  final List<String> received = [];
  int _seen = 0;

  static Future<_Side23> start({
    required bool isCreator,
    required List<OHRegistration> own,
    required OHRegistration contact,
  }) async {
    final side = _Side23();
    final (client, node, relays) = await v23.connectedClient(
      // short slow steps behind the dense ones, which are left out
      timing: RendezvousTiming(
        prePublishHoldMax: v23.testHold,
        pairingLookupDelays: List.filled(20, const Duration(milliseconds: 300)),
        jitter: 0,
        firstRetryFloor: Duration.zero,
        yesterdayOffsetMin: const Duration(milliseconds: 40),
        yesterdayOffsetMax: const Duration(milliseconds: 40),
      ),
    );
    side
      ..client = client
      ..node = node
      ..relays = relays
      ..mailbox = own.last;
    addTearDown(client.disconnect);
    addTearDown(
      client.incomingMessages
          .listen((m) => side.received.add(m.body.text))
          .cancel,
    );
    client.addChannelKeys(
      v23.chan,
      v23.channelKey,
      isChannelCreator: isCreator,
      channelSecret: v23.channelSecret,
      counterpartOhId: contact.ohId,
      counterpartOhSet: [_descriptor(contact)],
    );
    for (final handle in own) {
      await client.restoreOutboundHandle(handle);
    }
    return side;
  }

  bool knows(_Side23 other) => client
      .counterpartOhIds(v23.chan)
      .any((id) => HEX.encode(id) == HEX.encode(other.mailbox.ohId));

  /// Carries out what the node has got since the last call.
  Future<void> pump(List<_Side23> sides, Map<String, Uint8List> records) async {
    final submitted = await v23.peelAll(node, relays);
    for (; _seen < submitted.length; _seen++) {
      final s = submitted[_seen];
      if (s.isStore) {
        final key =
            (await RendezvousManager()
                    .also(
                      (m) => m.register(
                        v23.chan,
                        channelSecret: v23.channelSecret,
                        isCreator: true,
                        ownName: '',
                      ),
                    )
                    .lookupKeys(
                      v23.chan,
                      DateTime.now().millisecondsSinceEpoch,
                    ))
                .first;
        records[HEX.encode(key)] = s.inner.sublist(5);
      } else if (s.isLookup) {
        final record = records[s.lookupKeyHex];
        node.mailbox.add(
          v23.answerItem(s.lookupAckTag, record == null ? [0] : [1, ...record]),
        );
      } else {
        final ohId = HEX.encode(s.inner.sublist(1, 21));
        for (final side in sides) {
          if (HEX.encode(side.mailbox.ohId) == ohId) {
            side.node.mailbox.add(_deposit(s.inner));
          }
        }
      }
    }
    received.addAll(
      (await client.fetchMessages(mailbox)).map((m) => m.body.text),
    );
  }
}

/// The mailbox item a delivering layer leaves.
MailItem _deposit(Uint8List inner) {
  final item = MailItem();
  var at = 21;
  if (inner[0] == GarlicBuilder.cmdDeliverTagged) {
    item.sessionTag = inner.sublist(at, at += 16);
  } else if (inner[0] == GarlicBuilder.cmdDeliverAcked) {
    final tag = inner[at++];
    item.sessionTag = inner.sublist(at, at += tag);
    // past the return path: the payload is what its length ends the packet
    while (_uint32(inner, at) != inner.length - at - 4) {
      at++;
    }
  }
  item.payload = inner.sublist(at + 4, at + 4 + _uint32(inner, at));
  return item;
}

/// A connected client on protocol 24, restarted with the database of
/// protocol 23: its own mailbox and the contact's are of 23.
class _Side {
  _Side(this.net, int startMs)
    : time = FakeTime(DateTime.fromMillisecondsSinceEpoch(startMs));

  final _Net net;
  final FakeTime time;
  final List<StateUpdate> updates = [];
  final List<String> received = [];

  /// The record commands sent, in order.
  final List<int> recordCommands = [];
  final List<MailItem> mail = [];
  late final RedPandaLightClient client;
  late final Socket24 socket;
  int _seen = 0;
  int _cursor = 0;

  static Future<_Side> start(
    _Net net, {
    required bool isCreator,
    required OHRegistration own,
    required OHRegistration theirs,
    int startMs = _nowMs,
  }) async {
    final side = _Side(net, startMs);
    net.sides.add(side);
    final started = side.time.now;
    final node = Node24(
      await Node24Identity.load(),
      epoch: 1,
      signedPolicy: vectorPolicy('baseline'),
    );
    node.responder = (type, body) async {
      if (type == Command24.outboundRegisterOhReq.byte) {
        return (
          type: Command24.outboundRegisterOhRes.byte,
          body:
              (RegisterOhResponse()
                    ..status = Status.OK
                    ..expiresAtMs = Int64(startMs + 30 * _day))
                  .writeToBuffer(),
        );
      }
      if (type == Command24.outboundAckFetchReq.byte) {
        return (
          type: Command24.outboundAckFetchRes.byte,
          body: (AckFetchResponse()..status = Status.OK).writeToBuffer(),
        );
      }
      if (type != Command24.outboundFetchReq.byte) return null;
      final response = FetchResponse()
        ..status = Status.OK
        ..nextCursor = Int64(side._cursor += 1)
        ..items.addAll(side.mail);
      side.mail.clear();
      return (
        type: Command24.outboundFetchRes.byte,
        body: response.writeToBuffer(),
      );
    };
    side.socket = Socket24(node);
    final keys = await KeyPair.generate();
    var dialled = false;
    final client = side.client = RedPandaLightClient(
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
        return side.socket;
      },
      now: side.time.clock,
      elapsed: () => side.time.now.difference(started),
      createTimer: side.time.create,
      rendezvousTiming: RendezvousTiming(
        prePublishHoldMax: const Duration(milliseconds: 100),
        yesterdayOffsetMin: const Duration(milliseconds: 1),
        yesterdayOffsetMax: const Duration(milliseconds: 2),
      ),
    );
    addTearDown(client.disconnect);
    addTearDown(client.stateUpdates.listen(side.updates.add).cancel);
    addTearDown(
      client.incomingMessages
          .listen((m) => side.received.add(m.body.text))
          .cancel,
    );
    await useMemoryCryptoStore(client);
    await waitFor(() => client.peerForTesting(_node)?.canSendCommands == true);
    await client.bundleVerifier!.verify(
      (await Node24Identity.load(1)).signedBundle,
    );
    final contact = OHDescriptor(
      serverEndpoint: _node,
      handleId: theirs.ohId,
      authPublicKey: theirs.keypair.publicKeyBytes,
    );
    client.addChannelKeys(
      _channel,
      List.filled(32, 1),
      isChannelCreator: isCreator,
      channelSecret: _secret,
      counterpartOhId: contact.handleId,
      counterpartOhEndpoint: _node,
      counterpartOhSet: [contact],
    );
    await client.restoreOutboundHandle(own);
    return side;
  }

  /// Carries out what the node has got since the last call.
  Future<void> pump() async {
    while (_seen < socket.node.received.length) {
      final frame = socket.node.received[_seen++];
      if (frame.type != Command24.flaschenpostV2.byte) continue;
      var inner = await _open(frame.body);
      while (inner[0] == GarlicBuilder.cmdForward) {
        inner = await _open(inner.sublist(21));
      }
      switch (inner[0]) {
        case GarlicBuilder.cmdRecordStore:
          recordCommands.add(inner[0]);
          final address = await const RendezvousRecordFormat24().address(
            _secret,
            time.now.millisecondsSinceEpoch,
          );
          net.records[HEX.encode(address.recordKey)] = inner.sublist(5);
        case GarlicBuilder.cmdRecordLookup:
          recordCommands.add(inner[0]);
          final record = net.records[HEX.encode(inner.sublist(1, 21))];
          final back = ReturnPath24.deserialize(
            inner.sublist(53),
            crypto.registry.findOnion,
          );
          mail.add(
            MailItem()
              ..payload = record == null ? [0] : [1, ...record]
              ..sessionTag = back.ackSessionTag,
          );
        case GarlicBuilder.cmdDeliver ||
            GarlicBuilder.cmdDeliverTagged ||
            GarlicBuilder.cmdDeliverAcked:
          _deliver(inner);
      }
    }
  }

  void _deliver(Uint8List inner) {
    final ohId = HEX.encode(inner.sublist(1, 21));
    final item = _deposit(inner);
    for (final side in net.sides) {
      for (final mailbox in side.client.registeredOutboundHandles) {
        if (HEX.encode(mailbox.ohId) == ohId) side.mail.add(item);
      }
    }
  }

  bool knows(_Side other) => client
      .counterpartOhIds(_channel)
      .any(
        (id) => other.client.registeredOutboundHandles.any(
          (mailbox) => HEX.encode(mailbox.ohId) == HEX.encode(id),
        ),
      );
}

Future<OHRegistration> _mailbox({bool protocol24 = false}) =>
    derivedRegistration(
      protocol24: protocol24,
      channelId: _channel,
      serverEndpoint: _node,
      lifetime: const Duration(days: 90),
    );

OHDescriptor _descriptor(OHRegistration oh) => OHDescriptor(
  serverEndpoint: _node,
  handleId: oh.ohId,
  authPublicKey: oh.keypair.publicKeyBytes,
);

/// Ten chats whose stored contact is of 24, on protocol 23.
class _Chats {
  late final RedPandaLightClient client;
  late final v23.ScriptedNode node;
  late final List<TestHop> relays;
  final FakeTime time = FakeTime(DateTime.now());
  final List<OHRegistration> own = [];

  /// Today's record key of each chat.
  final Map<String, String> _keys = {};

  static List<int> secretOf(String chat) =>
      List.filled(32, chat == 'new' ? 100 : 10 + int.parse(chat.substring(4)));

  /// With the default [hold] nothing is published: only lookups go out.
  static Future<_Chats> start({
    Duration hold = const Duration(minutes: 1),
  }) async {
    final chats = _Chats();
    final (client, node, relays) = await v23.connectedClient(
      createTimer: chats.time.create,
      timing: RendezvousTiming(
        prePublishHoldMax: hold,
        jitter: 0,
        yesterdayOffsetMin: const Duration(milliseconds: 1),
        yesterdayOffsetMax: const Duration(milliseconds: 1),
      ),
    );
    chats
      ..client = client
      ..node = node
      ..relays = relays;
    addTearDown(client.disconnect);
    final lost = await _mailbox(protocol24: true);
    for (var i = 0; i < 10; i++) {
      await chats.add('chat$i', contact: [_descriptor(lost)]);
    }
    return chats;
  }

  Future<void> add(
    String chat, {
    bool isCreator = true,
    List<OHDescriptor>? contact,
  }) async {
    final address = await RendezvousManager()
        .also(
          (m) => m
            ..register(
              chat,
              channelSecret: secretOf(chat),
              isCreator: true,
              ownName: '',
            ),
        )
        .lookupAddresses(chat, DateTime.now().millisecondsSinceEpoch);
    _keys[HEX.encode(address.first.recordKey)] = chat;
    client.addChannelKeys(
      chat,
      List.filled(32, 1),
      isChannelCreator: isCreator,
      channelSecret: secretOf(chat),
      counterpartOhSet: contact,
    );
    if (contact == null) return;
    final mailbox = await derivedRegistration(
      channelId: chat,
      serverEndpoint: v23.nodeEndpoint,
    );
    own.add(mailbox);
    await client.restoreOutboundHandle(mailbox);
  }

  Future<List<v23.Submitted>> lookups() async => [
    for (final s in await v23.peelAll(node, relays))
      if (s.isLookup) s,
  ];

  /// The chats whose record of today was looked up.
  Future<Set<String>> lookedUp() async => {
    for (final s in await lookups()) ?_keys[s.lookupKeyHex],
  };
}

extension _Also<T> on T {
  T also(void Function(T) change) {
    change(this);
    return this;
  }
}

void main() {
  group('many chats lost their contact', () {
    setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
    tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

    test('three search at a time, without the dense steps', () async {
      final chats = await _Chats.start();
      final client = chats.client;
      await client.sweepOhRedundancy();
      // today and yesterday of three chats
      await v23.pumpUntil(() async => (await chats.lookups()).length >= 6);
      await chats.time.advance(const Duration(milliseconds: 9999));
      expect(await chats.lookups(), hasLength(6));
      expect(client.contactSearches, hasLength(3));
      // the first slow step
      await chats.time.advance(const Duration(milliseconds: 1));
      await v23.pumpUntil(() async => (await chats.lookups()).length == 9);

      // a new chat pairs as ever
      await chats.add('new', isCreator: false);
      await client.registerOutboundHandle(channelId: 'new');
      await v23.pumpUntil(() async => (await chats.lookedUp()).contains('new'));
      expect(client.contactSearches, hasLength(3));
      await v23.pumpUntil(() => client.pairingLookupsActive('new'));
      expect(chats.time.pending, contains(const Duration(milliseconds: 2500)));

      // every chat gets its turn
      await v23.pumpUntil(() async {
        await chats.time.advance(const Duration(seconds: 10));
        expect(client.contactSearches.length, lessThanOrEqualTo(3));
        return (await chats.lookedUp()).length == 11;
      }, timeout: const Duration(seconds: 60));
      await v23.pumpUntil(() async {
        await chats.time.advance(const Duration(seconds: 10));
        return client.contactSearches.isEmpty;
      }, timeout: const Duration(seconds: 60));
    });

    test('silent contacts hold nobody up: all are read and published '
        'before the first slow step', () async {
      final chats = await _Chats.start(hold: v23.testHold);
      await chats.client.sweepOhRedundancy();
      await v23.pumpUntil(() async {
        expect(chats.client.contactSearches.length, lessThanOrEqualTo(3));
        final sent = await v23.peelAll(chats.node, chats.relays);
        return sent.where((s) => s.isStore).length >= 10;
      }, timeout: const Duration(seconds: 60));
      expect(await chats.lookedUp(), hasLength(10));
      await v23.pumpUntil(() => chats.client.contactSearches.isEmpty);
      expect(chats.client.pairingLookupsActive('chat9'), isTrue);
    });

    test('a quick answer without the contact does not start all at '
        'once', () async {
      final chats = await _Chats.start();
      final client = chats.client;
      await client.sweepOhRedundancy();
      await v23.pumpUntil(() async => (await chats.lookups()).length >= 6);
      final first = client.contactSearches.toList();
      final before = await chats.lookedUp();
      for (final chat in first) {
        // the own record of before the restart
        final mine = chats.own.firstWhere((oh) => oh.channelId == chat);
        final self = RendezvousManager()
          ..register(
            chat,
            channelSecret: _Chats.secretOf(chat),
            isCreator: true,
            ownName: '',
          )
          ..setOwnOhs(chat, [_descriptor(mine)]);
        final store = await self.buildSignedStore(
          chat,
          DateTime.now().millisecondsSinceEpoch,
        );
        final lookup = (await chats.lookups()).firstWhere(
          (s) => chats._keys[s.lookupKeyHex] == chat,
        );
        await v23.deliver(
          client,
          chats.node,
          mine,
          v23.answerItem(lookup.lookupAckTag, [1, ...store!]),
        );
      }
      bool pausing() =>
          chats.time.pending
              .where((d) => d == RedPandaLightClient.searchPlacePause)
              .length ==
          3;
      await v23.pumpUntil(pausing);
      expect(client.contactSearches, unorderedEquals(first));
      expect(await chats.lookedUp(), before);
      await chats.time.advance(RedPandaLightClient.searchPlacePause);
      await v23.pumpUntil(() async => (await chats.lookedUp()).length == 6);
      expect(client.contactSearches, hasLength(3));
      expect(
        client.contactSearches.toSet().intersection(first.toSet()),
        isEmpty,
      );
    });

    test('a contact found frees the place, for a chat written to', () async {
      final chats = await _Chats.start();
      final client = chats.client;
      await client.sweepOhRedundancy();
      await v23.pumpUntil(() async => (await chats.lookups()).length >= 6);
      final searching = client.contactSearches.toList();
      final written = 'chat9';
      expect(searching, isNot(contains(written)));
      await expectLater(
        client.sendMessage(written, const MessageBody(text: 'hello')),
        throwsA(isA<UnknownCounterpartException>()),
      );

      final found = searching.first;
      final theirs = await _mailbox();
      final contact = RendezvousManager()
        ..register(
          found,
          channelSecret: _Chats.secretOf(found),
          isCreator: false,
          ownName: '',
        )
        ..setOwnOhs(found, [_descriptor(theirs)]);
      final store = await contact.buildSignedStore(
        found,
        DateTime.now().millisecondsSinceEpoch,
      );
      final lookup = (await chats.lookups()).firstWhere(
        (s) => chats._keys[s.lookupKeyHex] == found,
      );
      await v23.deliver(
        client,
        chats.node,
        chats.own.firstWhere((oh) => oh.channelId == found),
        v23.answerItem(lookup.lookupAckTag, [1, ...store!]),
      );
      await v23.pumpUntil(() => client.contactSearches.contains(written));
      expect(client.contactSearches, hasLength(3));
      expect(client.contactSearches, isNot(contains(found)));
    });
  });

  group('back on 23', () {
    setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
    tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

    test('a send without a known contact leaves the ratchet alone', () async {
      final (client, _, _) = await v23.connectedClient();
      addTearDown(client.disconnect);
      final updates = <StateUpdate>[];
      addTearDown(client.stateUpdates.listen(updates.add).cancel);
      client.addChannelKeys(
        _channel,
        List.filled(32, 1),
        isChannelCreator: true,
        counterpartOhSet: [_descriptor(await _mailbox(protocol24: true))],
      );
      await expectLater(
        client.sendMessage(_channel, const MessageBody(text: 'waits')),
        throwsA(isA<UnknownCounterpartException>()),
      );
      await pumpEventQueue();
      expect(updates.whereType<RatchetStateUpdate>(), isEmpty);
    });

    test('a reply block still sends without a known contact', () async {
      final (client, node, relays) = await v23.connectedClient();
      addTearDown(client.disconnect);
      final block = ReverseGarlicBlock(
        expiryTs: DateTime.now()
            .add(const Duration(hours: 1))
            .millisecondsSinceEpoch,
        sessionTag: List.filled(16, 7),
        ohId: (await _mailbox()).ohId,
        hops: [for (final relay in relays.take(3)) relay.asGarlicHop],
      );
      client.addChannelKeys(
        _channel,
        List.filled(32, 1),
        isChannelCreator: false,
        pendingRgbHex: HEX.encode(block.serialize()),
      );
      await client.sendMessage(_channel, const MessageBody(text: 'reply'));
      await v23.pumpUntil(() => node.garlic.isNotEmpty);
      expect(client.lastSendViaRgb, isTrue);
    });

    test('the chat of the same database works again', () async {
      final records = <String, Uint8List>{};
      final sides = <_Side23>[];
      Future<OHRegistration> at(bool protocol24) => derivedRegistration(
        protocol24: protocol24,
        channelId: v23.chan,
        serverEndpoint: v23.nodeEndpoint,
      );
      final mailboxes23 = [await at(false), await at(false)];
      final mailboxes24 = [await at(true), await at(true)];
      // as protocol 24 left it: each holds the other's mailbox of 24
      for (final i in [0, 1]) {
        sides.add(
          await _Side23.start(
            isCreator: i == 0,
            own: [mailboxes24[i], mailboxes23[i]],
            contact: mailboxes24[1 - i],
          ),
        );
        expect(sides[i].client.counterpartOhIds(v23.chan), isEmpty);
      }
      Future<void> until(bool Function() done) => v23.pumpUntil(() async {
        for (final side in sides) {
          await side.pump(sides, records);
        }
        return done();
      }, timeout: const Duration(seconds: 60));

      await until(() => sides[0].knows(sides[1]) && sides[1].knows(sides[0]));
      await sides[0].client.sendMessage(
        v23.chan,
        const MessageBody(text: 'back'),
      );
      await sides[1].client.sendMessage(
        v23.chan,
        const MessageBody(text: 'again'),
      );
      await until(
        () =>
            sides[1].received.contains('back') &&
            sides[0].received.contains('again'),
      );
    }, timeout: const Timeout(Duration(minutes: 2)));
  });

  group('both have switched to 24', () {
    for (final (name, creatorFirst, firstMs) in [
      ('the creator first', true, _nowMs),
      ('the joiner first', false, _nowMs),
      ('across midnight', true, _nowMs - 20 * _minute),
    ]) {
      test(name, () async {
        final net = _Net();
        final ofCreator = await _mailbox();
        final ofJoiner = await _mailbox();
        Future<_Side> side(bool isCreator, int startMs) => _Side.start(
          net,
          isCreator: isCreator,
          own: isCreator ? ofCreator : ofJoiner,
          theirs: isCreator ? ofJoiner : ofCreator,
          startMs: startMs,
        );
        final first = await side(creatorFirst, firstMs);
        expect(first.client.counterpartOhIds(_channel), isEmpty);
        await expectLater(
          first.client.sendMessage(
            _channel,
            const MessageBody(text: 'waited'),
            messageId: '01' * 16,
          ),
          throwsA(isA<UnknownCounterpartException>()),
        );
        await pumpEventQueue();
        expect(first.updates.whereType<RatchetStateUpdate>(), isEmpty);
        // alone for a while: it reads before it writes
        await net.until(
          () => first.recordCommands.contains(GarlicBuilder.cmdRecordStore),
          'the record of the first',
        );
        expect(first.recordCommands.first, GarlicBuilder.cmdRecordLookup);
        // whatever its role, it keeps looking
        expect(first.client.pairingLookupsActive(_channel), isTrue);

        final second = await side(!creatorFirst, _nowMs);
        await net.until(
          () => first.knows(second) && second.knows(first),
          'each knows the other',
        );
        await first.client.sendMessage(
          _channel,
          const MessageBody(text: 'waited'),
          messageId: '01' * 16,
        );
        await second.client.sendMessage(
          _channel,
          const MessageBody(text: 'answer'),
        );
        await net.until(
          () =>
              second.received.contains('waited') &&
              first.received.contains('answer'),
          'the messages',
        );
      }, timeout: const Timeout(Duration(minutes: 2)));
    }
  });

  test('a mailbox the app registers is not written blind', () async {
    final net = _Net();
    final side = await _Side.start(
      net,
      isCreator: true,
      // of another channel: none of this one is there yet
      own: await derivedRegistration(
        channelId: 'other',
        serverEndpoint: _node,
        lifetime: const Duration(days: 90),
      ),
      theirs: await _mailbox(),
    );
    await side.client.registerOutboundHandle(channelId: _channel);
    await net.until(
      () => side.recordCommands.contains(GarlicBuilder.cmdRecordStore),
      'the record',
    );
    expect(side.recordCommands.first, GarlicBuilder.cmdRecordLookup);
  });

  test('a record with mailboxes of 23 is not taken over', () async {
    final net = _Net();
    final theirs = await _mailbox();
    final other = RendezvousManager(const RendezvousRecordFormat24())
      ..register(
        _channel,
        channelSecret: _secret,
        isCreator: false,
        ownName: 'joiner',
      )
      ..setOwnOhs(_channel, [_descriptor(theirs)]);
    final address = await const RendezvousRecordFormat24().address(
      _secret,
      _nowMs,
    );
    net.records[HEX.encode(address.recordKey)] = (await other.buildSignedStore(
      _channel,
      _nowMs,
    ))!;
    final side = await _Side.start(
      net,
      isCreator: true,
      own: await _mailbox(),
      theirs: theirs,
    );
    await net.until(
      () => side.recordCommands.contains(GarlicBuilder.cmdRecordStore),
      'the record',
    );
    expect(side.client.counterpartOhIds(_channel), isEmpty);
    expect(side.updates.whereType<CounterpartOhUpdate>(), isEmpty);
  });

  group('the stored contact', () {
    late KeyPair keys;
    setUpAll(() async => keys = await KeyPair.generate());

    RedPandaLightClient client({required bool protocol24}) {
      return RedPandaLightClient(
        selfNodeId: NodeId.fromPublicKey(keys),
        selfKeys: keys,
        seeds: const [],
        protocol24: protocol24,
        testRootJson: protocol24 ? testnetRootJson : null,
      );
    }

    void register(
      RedPandaLightClient client, {
      List<int>? id,
      List<OHDescriptor>? set,
    }) => client.addChannelKeys(
      _channel,
      List.filled(32, 1),
      isChannelCreator: true,
      counterpartOhId: id,
      counterpartOhEndpoint: _node,
      counterpartOhSet: set,
    );

    test('counts as far as it is of the running protocol', () async {
      final of23 = await _mailbox();
      final of24 = await _mailbox(protocol24: true);
      final both = [_descriptor(of23), _descriptor(of24)];
      for (final protocol24 in [false, true]) {
        final mine = protocol24 ? of24 : of23;
        final other = protocol24 ? of23 : of24;

        final mixed = client(protocol24: protocol24);
        register(mixed, id: other.ohId, set: both);
        expect(mixed.counterpartOhIds(_channel), [mine.ohId]);

        final lost = client(protocol24: protocol24);
        register(lost, id: other.ohId, set: [_descriptor(other)]);
        expect(lost.counterpartOhIds(_channel), isEmpty);
      }
      final bare23 = client(protocol24: false);
      register(bare23, id: of23.ohId);
      expect(bare23.counterpartOhIds(_channel), [of23.ohId]);
      final bare24 = client(protocol24: true);
      register(bare24, id: of23.ohId);
      expect(bare24.counterpartOhIds(_channel), isEmpty);
    });

    test('back on 23 the mailboxes in use are announced again', () async {
      final back = client(protocol24: false);
      register(back, set: [_descriptor(await _mailbox(protocol24: true))]);
      await back.restoreOutboundHandle(await _mailbox(protocol24: true));
      await back.restoreOutboundHandle(await _mailbox());
      expect(back.counterpartOhIds(_channel), isEmpty);
      expect(back.hasPendingOhAnnounce(_channel), isFalse);

      await back.ensureOhRedundancy(_channel);
      expect(back.hasPendingOhAnnounce(_channel), isTrue);
    });
  });
}
