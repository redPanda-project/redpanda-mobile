import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart' as fixnum;
import 'package:hex/hex.dart';
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/crypto/channel_message.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/domain/counterpart_oh_update.dart';
import 'package:redpanda_light_client/src/domain/oh_mailbox_update.dart';
import 'package:redpanda_light_client/src/crypto/oh_keypair.dart';
import 'package:redpanda_light_client/src/crypto/ratchet.dart';
import 'package:redpanda_light_client/src/domain/channel.dart';
import 'package:redpanda_light_client/src/domain/oh_descriptor.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:redpanda_light_client/src/domain/routing_ack.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';
import 'package:redpanda_light_client/src/garlic/garlic_builder.dart';
import 'package:redpanda_light_client/src/generated/outbound.pb.dart'
    hide RoutingAck;
import 'package:redpanda_light_client/src/logging/logger.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';

import '../helpers/scripted_node.dart';
import '../helpers/wait_for.dart';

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

bool holds(RedPandaLightClient client, OHRegistration oh) => client
    .registeredOutboundHandles
    .any((h) => HEX.encode(h.ohId) == HEX.encode(oh.ohId));

void main() {
  setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
  tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

  Future<ScriptedNetwork> network({int nodes = 1}) async {
    final net = await ScriptedNetwork.start(nodeCount: nodes);
    addTearDown(net.client.disconnect);
    return net;
  }

  group('registration', () {
    test('derives the mailbox id and signs the owner statement', () async {
      final net = await network();
      final registration = await net.client.registerOutboundHandle(
        channelId: 'chan',
      );
      final request = net.nodes.single.registrations.single;

      expect(registration.ohId, derivedId(registration.keypair.publicKeyBytes));
      expect(request.ohId, registration.ohId);
      final expiry = ByteData(8)
        ..setInt64(0, request.requestedExpiresAt.toInt());
      expect(request.ownerSignature, hasLength(64));
      expect(
        await registration.keypair.verify(
          Uint8List.fromList([
            ...utf8.encode('redpanda.oh.owner.v1'),
            ...registration.ohId,
            ...net.nodes.single.hop.nodeId,
            ...expiry.buffer.asUint8List(),
          ]),
          Uint8List.fromList(request.ownerSignature),
        ),
        isTrue,
      );
    });

    test('a renewal carries a new owner statement', () async {
      final net = await network();
      final oh = await mailbox(derived: true);
      expect(await net.client.renewOutboundHandle(oh), isTrue);
      expect(net.nodes.single.registrations.single.ownerSignature, isNotEmpty);
    });

    for (final status in [
      Status.OH_ID_MISMATCH,
      Status.INVALID_SIGNATURE,
      Status.BAD_REQUEST,
    ]) {
      test('a $status answer throws and leaves no mailbox behind', () async {
        final net = await network();
        net.nodes.single.registerStatus = status;
        await expectLater(
          net.client.registerOutboundHandle(channelId: 'chan'),
          throwsA(anything),
        );
        expect(net.client.registeredOutboundHandles, isEmpty);
        expect(net.registrationCount, 1);
      });
    }
  });

  group('a mailbox of an earlier app version', () {
    test('is fetched but neither renewed nor re-registered', () async {
      final net = await network();
      final old = await mailbox(
        derived: false,
        lifetime: const Duration(hours: 1),
      );
      await net.client.restoreOutboundHandle(old);
      await net.client.fetchMessages(old);
      await net.client.checkAndRenewExpiringHandles();
      expect(await net.client.renewOutboundHandle(old), isFalse);

      expect(net.nodes.single.fetches, isNotEmpty);
      expect(net.registrationCount, 0);
      expect(holds(net.client, old), isTrue);
    });

    for (final status in [Status.NOT_FOUND, Status.INVALID_SIGNATURE]) {
      test('is removed when the node answers $status', () async {
        final net = await network();
        net.nodes.single.fetchStatus = status;
        final old = await mailbox(derived: false);
        await net.client.restoreOutboundHandle(old);
        for (var i = 0; i < 3; i++) {
          await net.client.fetchMessages(old);
        }

        await waitFor(() => !holds(net.client, old), description: 'removal');
        expect(net.registrationCount, 0);
      });
    }

    test('stays until the same refusal came three times in a row', () async {
      final net = await network();
      final node = net.nodes.single;
      final old = await mailbox(derived: false);
      await net.client.restoreOutboundHandle(old);
      Future<void> fetch(Status status) async {
        node.fetchStatus = status;
        await net.client.fetchMessages(old);
      }

      await fetch(Status.NOT_FOUND);
      expect(holds(net.client, old), isTrue);
      await fetch(Status.NOT_FOUND);
      await fetch(Status.OK); // starts over
      await fetch(Status.NOT_FOUND);
      await fetch(Status.NOT_FOUND);
      expect(holds(net.client, old), isTrue);
      await fetch(Status.INVALID_SIGNATURE); // another answer starts over
      await fetch(Status.INVALID_SIGNATURE);
      expect(holds(net.client, old), isTrue);
      await fetch(Status.INVALID_SIGNATURE);
      expect(holds(net.client, old), isFalse);
      expect(net.registrationCount, 0);
    });

    /// An expired one on [endpoint], after a fetch and a sweep.
    Future<(ScriptedNetwork, OHRegistration)> expiredOld(
      String endpoint, {
      Status status = Status.OK,
    }) async {
      final net = await network();
      net.nodes.single.fetchStatus = status;
      final old = await mailbox(
        derived: false,
        channelId: 'other',
        endpoint: endpoint,
        lifetime: const Duration(seconds: -1),
      );
      await net.client.restoreOutboundHandle(old);
      // Another node's statement about the clock.
      await net.client.fetchMessages(
        await mailbox(derived: true, channelId: 'x'),
      );
      await net.client.fetchMessages(old);
      await net.client.sweepOhRedundancy();
      return (net, old);
    }

    Future<void> later(ScriptedNetwork net, Duration after) async {
      net.clockOffset += after;
      net.elapsedOffset += after;
      await net.client.sweepOhRedundancy();
    }

    test('expired goes once its host was gone for a day', () async {
      final (net, old) = await expiredOld('gone:1');
      expect(holds(net.client, old), isTrue);
      await later(net, const Duration(hours: 23));
      expect(holds(net.client, old), isTrue);
      await later(net, const Duration(hours: 2));
      expect(holds(net.client, old), isFalse);
      expect(net.registrationCount, 0);
    });

    test(
      'expired stays while the clock is refused, gone host or not',
      () async {
        final (net, old) = await expiredOld(
          'gone:1',
          status: Status.INVALID_TIMESTAMP,
        );
        await later(net, const Duration(hours: 25));
        expect(holds(net.client, old), isTrue);
      },
    );

    test('expired by a clock that runs ahead stays, and is emptied once the '
        'clock is right', () async {
      final (net, old) = await expiredOld(
        'node0:5000',
        status: Status.INVALID_TIMESTAMP,
      );
      await later(net, const Duration(hours: 25));
      expect(holds(net.client, old), isTrue);

      net.nodes.single
        ..fetchStatus = Status.OK
        ..mailbox.add(MailItem()..receivedAtMs = fixnum.Int64(1));
      await net.client.fetchMessages(old);
      expect(net.nodes.single.mailbox, isEmpty);
      expect(holds(net.client, old), isTrue);
    });

    for (final status in [Status.OK, Status.RATE_LIMIT]) {
      test('expired stays while its host answers $status again after a '
          'silence', () async {
        final net = await network(nodes: 2);
        final host = net.nodes.first..answersFetch = false;
        final old = await mailbox(
          derived: false,
          channelId: 'other',
          lifetime: const Duration(seconds: -1),
        );
        await net.client.restoreOutboundHandle(old);
        await net.client.fetchMessages(old);
        host
          ..answersFetch = true
          ..fetchStatus = status;
        await redialed(net);
        for (final after in [12, 13]) {
          await net.client.fetchMessages(old);
          net.clockOffset += Duration(hours: after);
          net.elapsedOffset += Duration(hours: after);
        }
        await net.client.fetchMessages(old);
        await net.client.sweepOhRedundancy();
        expect(holds(net.client, old), isTrue);
      });
    }

    test('never triggers a failover, so it is not dropped with its '
        'content', () async {
      final net = await network();
      final old = await mailbox(derived: false, endpoint: 'gone:1');
      net.client.addChannelKeys(
        'chan',
        channelKey,
        counterpartOhSet: [await counterpart(derived: true)],
        isChannelCreator: true,
      );
      await net.client.restoreOutboundHandle(old);
      for (var i = 0; i < 5; i++) {
        await net.client.fetchMessages(old);
      }
      await Future.delayed(const Duration(milliseconds: 300));
      expect(holds(net.client, old), isTrue);
      expect(net.registrationCount, 0);
    });
  });

  group('the redundancy sweep', () {
    test('moves a channel to new mailboxes, keeps the old ones in the own set '
        'and announces only the new ones', () async {
      final net = await network(nodes: 3);
      final old = await mailbox(derived: false);
      net.client.addChannelKeys(
        'chan',
        channelKey,
        counterpartOhSet: [await counterpart(derived: true)],
        isChannelCreator: true,
      );
      await net.client.restoreOutboundHandle(old);
      final sets = <OwnOhSetUpdate>[];
      final sub = net.client.stateUpdates.of<OwnOhSetUpdate>().listen(sets.add);
      addTearDown(sub.cancel);

      await net.client.sweepOhRedundancy();

      expect(net.registrationCount, 3);
      // One own set per new mailbox, each holding everything so far.
      expect(sets.map((s) => s.handles.length), [2, 3, 4]);
      expect(
        sets.last.handles.map((h) => HEX.encode(h.ohId)),
        contains(HEX.encode(old.ohId)),
      );
      final announced = <String>[];
      final partner = await RatchetSession.create(
        channelKey: channelKey,
        isChannelCreator: false,
      );
      var packets = <PeeledPacket>[];
      await waitFor(
        () => net.nodes.any((n) => n.garlic.isNotEmpty),
        description: 'announce',
      );
      packets = await net.peeled();
      final message = await partner.decrypt(
        packets.firstWhere((p) => p.payload.isNotEmpty).payload,
        'chan',
      );
      for (final entry in jsonDecode(utf8.decode(message.ohUpdate!)) as List) {
        final d = OHDescriptor.fromJsonMap(entry as Map<String, dynamic>);
        expect(d.handleId, derivedId(d.authPublicKey));
        announced.add(HEX.encode(d.handleId));
      }
      expect(announced, hasLength(3));
    });

    test(
      'a channel without any mailbox gets one on the second sweep',
      () async {
        final net = await network();
        net.client.addChannelKeys('chan', channelKey, isChannelCreator: true);

        await net.client.sweepOhRedundancy();
        expect(net.registrationCount, 0);

        net.clockOffset = const Duration(minutes: 2);
        await net.client.sweepOhRedundancy();
        expect(net.registrationCount, 1);
      },
    );

    test('a node that refuses every registration is asked once per '
        'sweep', () async {
      final net = await network();
      net.nodes.single.registerStatus = Status.OH_ID_MISMATCH;
      net.client.addChannelKeys('chan', channelKey, isChannelCreator: true);
      await net.client.restoreOutboundHandle(await mailbox(derived: false));

      for (var minute = 0; minute < 4; minute++) {
        net.clockOffset = Duration(minutes: 2 * minute);
        await net.client.sweepOhRedundancy();
        await net.client.sweepOhRedundancy(); // throttled
      }
      expect(net.registrationCount, 4);
      expect(net.client.registeredOutboundHandles, hasLength(1));
    });

    test('addChannelKeys alone starts the poll loop', () async {
      final previous = RpLog.sink;
      addTearDown(() => RpLog.sink = previous);
      final logs = <String>[];
      RpLog.sink = (message, level) => logs.add(message);
      final net = await network();
      net.client.addChannelKeys('chan', channelKey, isChannelCreator: true);
      await waitFor(
        () => logs.any((l) => l.contains('poll cycle fetched')),
        timeout: const Duration(seconds: 10),
        description: 'first poll cycle',
      );
    });
  });

  group('a derived mailbox the node refuses', () {
    Future<List<OHRegistration>> channels(
      ScriptedNetwork net,
      int count,
    ) async {
      final out = <OHRegistration>[];
      for (var i = 0; i < count; i++) {
        net.client.addChannelKeys(
          'chan$i',
          channelKey,
          counterpartOhSet: [await counterpart(derived: true)],
          isChannelCreator: true,
        );
        final oh = await mailbox(derived: true, channelId: 'chan$i');
        await net.client.restoreOutboundHandle(oh);
        out.add(oh);
      }
      return out;
    }

    test('moves after three refusals', () async {
      final net = await network(nodes: 2);
      final oh = (await channels(net, 1)).single;
      net.nodes.first.fetchStatus = Status.INVALID_SIGNATURE;
      await net.client.fetchMessages(oh);
      await net.client.fetchMessages(oh);
      expect(net.registrationCount, 0);
      await net.client.fetchMessages(oh);
      await waitFor(
        () => !holds(net.client, oh),
        description: 'mailbox replaced',
      );
      expect(net.nodes.last.registrations, hasLength(1));
    });

    test('at most one such move per minute and device, even when every node '
        'refuses everything', () async {
      final net = await network(nodes: 2);
      final ohs = await channels(net, 3);
      for (final node in net.nodes) {
        node.fetchStatus = Status.INVALID_SIGNATURE;
        node.registerStatus = Status.INVALID_SIGNATURE;
      }
      Future<void> fetchAll() async {
        for (var i = 0; i < 4; i++) {
          for (final oh in ohs) {
            await net.client.fetchMessages(oh);
          }
        }
        await Future.delayed(const Duration(milliseconds: 300));
      }

      await fetchAll();
      expect(net.registrationCount, 1);
      net.clockOffset = const Duration(minutes: 2);
      await fetchAll();
      expect(net.registrationCount, 2);
    });
  });

  group('the way to the counterpart', () {
    Future<PeeledPacket> sendTo(
      ScriptedNetwork net,
      OHDescriptor target,
    ) async {
      net.client.addChannelKeys(
        'chan',
        channelKey,
        counterpartOhSet: [target],
        isChannelCreator: true,
      );
      await net.client.sendMessage('chan', 'hello');
      await waitFor(
        () => net.nodes.any((n) => n.garlic.isNotEmpty),
        description: 'garlic packet',
      );
      return (await net.peeled()).single;
    }

    test(
      'to a mailbox of an earlier app version ends at its host, in place of the '
      'last relay',
      () async {
        final net = await network(nodes: 2);
        final target = await counterpart(
          derived: false,
          endpoint: 'node1:5000',
        );
        final packet = await sendTo(net, target);
        expect(packet.route, hasLength(3));
        expect(packet.route.last, HEX.encode(net.nodes.last.hop.nodeId));
        expect(net.client.lastSendHopCount, 3);
      },
    );

    test('to a derived mailbox keeps its host out of the route', () async {
      final net = await network(nodes: 2);
      final target = await counterpart(derived: true, endpoint: 'node1:5000');
      final packet = await sendTo(net, target);
      expect(
        packet.route,
        isNot(contains(HEX.encode(net.nodes.last.hop.nodeId))),
      );
    });

    test('a group handshake ends at the host of such a mailbox too', () async {
      final net = await network(nodes: 2);
      net.client.addChannelKeys(
        'chan',
        channelKey,
        counterpartOhSet: [
          await counterpart(derived: false, endpoint: 'node1:5000'),
        ],
        isChannelCreator: true,
      );
      await net.client.sendGroupHandshake('chan', [1, 2, 3]);
      await waitFor(
        () => net.nodes.any((n) => n.garlic.isNotEmpty),
        description: 'garlic packet',
      );
      final packet = (await net.peeled()).single;
      expect(packet.route.last, HEX.encode(net.nodes.last.hop.nodeId));
    });

    test('without a connection to the host asks for one and spends no announce '
        'budget', () async {
      final net = await network();
      net.directory.updatePeer('elsewhere:1');
      net.client.addChannelKeys(
        'chan',
        channelKey,
        counterpartOhSet: [
          await counterpart(derived: false, endpoint: 'elsewhere:1'),
        ],
        isChannelCreator: true,
      );
      await net.client.restoreOutboundHandle(await mailbox(derived: true));
      net.client.queueOwnOhAnnounceForTesting('chan');
      await net.client.flushPendingOhAnnounceForTesting('chan');

      expect(net.client.pendingOhAnnounceSendsLeftForTesting('chan'), 3);
      await waitFor(
        () => net.dialled.contains('elsewhere:1'),
        description: 'a connection to the host is requested',
      );
    });

    test('does not dial a host the peer directory does not know', () async {
      final net = await network();
      net.client.addChannelKeys(
        'chan',
        channelKey,
        counterpartOhSet: [
          await counterpart(derived: false, endpoint: 'elsewhere:1'),
        ],
        isChannelCreator: true,
      );
      await net.client.restoreOutboundHandle(await mailbox(derived: true));
      net.client.queueOwnOhAnnounceForTesting('chan');
      await net.client.flushPendingOhAnnounceForTesting('chan');
      await Future<void>.delayed(const Duration(milliseconds: 200));

      expect(net.dialled, isNot(contains('elsewhere:1')));
      expect(net.directory.knownAddresses, isNot(contains('elsewhere:1')));
    });

    test('an expired own mailbox is renewed, not replaced', () async {
      final net = await network(nodes: 3);
      net.client.addChannelKeys('chan', channelKey, isChannelCreator: true);
      for (var i = 0; i < 3; i++) {
        await net.client.restoreOutboundHandle(
          await mailbox(
            derived: true,
            endpoint: 'node$i:5000',
            lifetime: const Duration(hours: -1),
          ),
        );
      }
      await net.client.ensureOhRedundancy('chan');
      expect(net.registrationCount, 0);

      await net.client.checkAndRenewExpiringHandles();
      expect(net.registrationCount, 3);
      expect(net.client.registeredOutboundHandles, hasLength(3));
    });
  });

  group('an expired derived mailbox', () {
    Future<(ScriptedNetwork, List<OHRegistration>)> expired(
      List<String> endpoints, {
      int nodes = 3,
      bool coupled = false,
      // Expired already when restored; else it expires while the client runs.
      bool atRestore = false,
    }) async {
      final net = await network(nodes: nodes);
      net.client.addChannelKeys(
        'chan',
        channelKey,
        counterpartOhSet: coupled ? [await counterpart(derived: true)] : null,
        isChannelCreator: true,
      );
      final handles = [
        for (final endpoint in endpoints)
          await mailbox(
            derived: true,
            endpoint: endpoint,
            lifetime: Duration(hours: atRestore ? -1 : 1),
          ),
      ];
      for (final oh in handles) {
        await net.client.restoreOutboundHandle(oh);
        oh.expiresAtMs = DateTime.now()
            .subtract(const Duration(hours: 1))
            .millisecondsSinceEpoch;
      }
      return (net, handles);
    }

    Set<String> ids(Iterable<List<int>> all) => {
      for (final id in all) HEX.encode(id),
    };

    /// One sweep, [after] the previous one.
    Future<void> sweep(
      ScriptedNetwork net, {
      Duration after = const Duration(minutes: 2),
    }) async {
      net.clockOffset += after;
      net.elapsedOffset += after;
      await net.client.sweepOhRedundancy();
      await pumpEventQueue();
    }

    const beyondGrace = Duration(minutes: 11);

    List<String> removals(ScriptedNetwork net) {
      final removed = <String>[];
      net.client.stateUpdates.listen((update) {
        if (update is OwnOhRemovedUpdate) {
          removed.add(HEX.encode(update.ohId));
        }
      });
      return removed;
    }

    test('on a dead host is removed and replaced', () async {
      final (net, handles) = await expired([
        'gone:1',
        'node0:5000',
        'node1:5000',
      ]);
      final removed = removals(net);
      await sweep(net);
      expect(removed, isEmpty);
      await sweep(net, after: beyondGrace);

      expect(removed, [HEX.encode(handles.first.ohId)]);
      final own = net.client.registeredOutboundHandles;
      expect(own.map((oh) => oh.serverEndpoint).toSet(), {
        'node0:5000',
        'node1:5000',
        'node2:5000',
      });
      expect(own, hasLength(3));
      expect(holds(net.client, handles.first), isFalse);
      expect(net.registrationCount, 3); // two renewals, one replacement
    });

    test('alone on a dead host is replaced in the same pass', () async {
      final (net, handles) = await expired(['gone:1']);
      await sweep(net);
      await sweep(net, after: beyondGrace);
      expect(holds(net.client, handles.single), isFalse);
      expect(net.client.registeredOutboundHandles, hasLength(3));
    });

    test('on a live host is renewed, and none is added', () async {
      final (net, handles) = await expired([
        'node0:5000',
        'node1:5000',
        'node2:5000',
      ]);
      await net.client.sweepOhRedundancy();

      expect(
        ids(net.client.registeredOutboundHandles.map((oh) => oh.ohId)),
        ids(handles.map((oh) => oh.ohId)),
      );
      expect(net.registrationCount, 3);
      for (final oh in net.client.registeredOutboundHandles) {
        expect(
          oh.expiresAtMs,
          greaterThan(DateTime.now().millisecondsSinceEpoch),
        );
      }
    });

    test('renewed by another path during the sweep is kept', () async {
      final (net, handles) = await expired(['node0:5000'], nodes: 1);
      final node = net.nodes.single;
      node.answersRegistration = false;
      node.onRegistration = () {
        if (node.registrations.length < 2) return;
        node.answerRegistration(
          Status.OK,
          expiresAtMs: node.registrations.first.requestedExpiresAt,
        );
        node.answerRegistration(Status.RATE_LIMIT);
      };
      final removed = removals(net);
      final renewal = net.client.renewOutboundHandle(handles.single);
      await sweep(net);
      expect(await renewal, isTrue);
      expect(removed, isEmpty);
      expect(holds(net.client, handles.single), isTrue);
    });

    for (final status in [Status.INVALID_TIMESTAMP, Status.RATE_LIMIT]) {
      test('stays while its host answers $status', () async {
        final (net, handles) = await expired([
          'node0:5000',
          'node1:5000',
          'node2:5000',
        ]);
        for (final node in net.nodes) {
          node.registerStatus = status;
        }
        final removed = removals(net);
        await sweep(net);
        await sweep(net, after: beyondGrace);
        expect(removed, isEmpty);
        expect(net.client.registeredOutboundHandles, hasLength(handles.length));
      });
    }

    test('an answer of the host starts the grace period anew', () async {
      final (net, handles) = await expired(['node0:5000'], nodes: 2);
      final host = net.nodes.first..answersRegistration = false;
      await sweep(net);
      host
        ..answersRegistration = true
        ..registerStatus = Status.RATE_LIMIT;
      await sweep(net);
      host.answersRegistration = false;
      await sweep(net, after: beyondGrace);
      expect(holds(net.client, handles.single), isTrue);
    });

    test('stays while its host is out of reach for less than the grace '
        'period', () async {
      final (net, handles) = await expired(['gone:1']);
      final removed = removals(net);
      await sweep(net);
      await sweep(net, after: const Duration(minutes: 8));
      expect(removed, isEmpty);
      expect(holds(net.client, handles.single), isTrue);
    });

    test('expired already at restore, on a dead host, is replaced after a '
        'minute', () async {
      final (net, handles) = await expired(['gone:1'], atRestore: true);
      final removed = removals(net);
      await sweep(net);
      expect(removed, isEmpty);
      await sweep(net);
      expect(removed, [HEX.encode(handles.single.ohId)]);
    });

    test('expired again after a renewal gets the full grace period', () async {
      // Four nodes: one stays free for a replacement.
      final (net, handles) = await expired(
        ['node0:5000'],
        nodes: 4,
        atRestore: true,
      );
      final removed = removals(net);
      await sweep(net); // renewed
      handles.single.expiresAtMs = DateTime.now()
          .subtract(const Duration(hours: 1))
          .millisecondsSinceEpoch;
      net.nodes.first
        ..reachable = false
        ..destroy();
      await waitFor(() => net.client.activePeerAddresses.length == 3);
      await sweep(net);
      await sweep(net);
      expect(removed, isEmpty);
      expect(holds(net.client, handles.single), isTrue);
    });

    test('valid again after an expired restore gets the full grace '
        'period', () async {
      final (net, handles) = await expired(
        ['gone:1'],
        nodes: 4,
        atRestore: true,
      );
      final removed = removals(net);
      handles.single.expiresAtMs = DateTime.now()
          .add(const Duration(days: 1))
          .millisecondsSinceEpoch;
      await sweep(net);
      handles.single.expiresAtMs = DateTime.now()
          .subtract(const Duration(hours: 1))
          .millisecondsSinceEpoch;
      await sweep(net);
      await sweep(net);
      expect(removed, isEmpty);
      expect(holds(net.client, handles.single), isTrue);
    });

    test('stays while no other node can take over', () async {
      final (net, handles) = await expired(['node0:5000'], nodes: 1);
      net.nodes.single.answersRegistration = false;
      final removed = removals(net);
      await sweep(net);
      await sweep(net, after: beyondGrace);
      expect(removed, isEmpty);
      expect(holds(net.client, handles.single), isTrue);
    });

    test('a silent host is asked once per sweep, and its mailboxes move to '
        'other nodes', () async {
      final (net, handles) = await expired([
        'node0:5000',
        'node0:5000',
      ], nodes: 4);
      final host = net.nodes.first
        ..answersRegistration = false
        ..answersFetch = false;
      await sweep(net);
      expect(host.registrations, hasLength(1));
      // The dropped connection is redialed.
      await waitFor(
        () => net.client.activePeerAddresses.contains(host.endpoint),
        description: 'host back',
      );
      await sweep(net, after: beyondGrace);
      expect(host.registrations, hasLength(2));
      for (final oh in handles) {
        expect(holds(net.client, oh), isFalse);
      }
      expect(
        net.client.registeredOutboundHandles.map((oh) => oh.serverEndpoint),
        unorderedEquals(['node1:5000', 'node2:5000', 'node3:5000']),
      );
    });

    for (final silent in [false, true]) {
      test('on a dead host stays while every other node '
          '${silent ? 'does not answer' : 'refuses the time'}', () async {
        final (net, handles) = await expired(['gone:1'], nodes: 2);
        for (final node in net.nodes) {
          node.registerStatus = Status.INVALID_TIMESTAMP;
        }
        final removed = removals(net);
        await sweep(net);
        for (final node in net.nodes) {
          node.answersRegistration = !silent;
        }
        await sweep(net, after: beyondGrace);

        expect(removed, isEmpty);
        expect(net.client.registeredOutboundHandles, [handles.single]);
        // Each node was asked once.
        expect(net.nodes.map((n) => n.registrations.length), [1, 1]);
        for (final node in net.nodes) {
          node
            ..registerStatus = Status.OK
            ..answersRegistration = true;
        }
        await redialed(net);
        await sweep(net);
        expect(removed, [HEX.encode(handles.single.ohId)]);
        expect(net.client.registeredOutboundHandles, hasLength(2));
      });
    }

    test(
      'refused for an hour stays once the top-up used the free node',
      () async {
        final (net, handles) = await expired(['node0:5000'], nodes: 2);
        net.nodes.first.registerStatus = Status.RATE_LIMIT;
        net.nodes.last.registerStatus = Status.RATE_LIMIT;
        final removed = removals(net);
        await sweep(net);
        net.nodes.last.registerStatus = Status.OK;
        await sweep(net, after: const Duration(minutes: 59));
        // The top-up took the free node meanwhile.
        expect(removed, isEmpty);
        expect(net.client.registeredOutboundHandles, hasLength(2));
      },
    );

    test('refused for an hour gives way to one on a free node', () async {
      final (net, handles) = await expired(['node0:5000'], nodes: 2);
      for (final node in net.nodes) {
        node.registerStatus = Status.RATE_LIMIT;
      }
      final removed = removals(net);
      await sweep(net);
      await sweep(net, after: const Duration(minutes: 57));
      net.nodes.last.registerStatus = Status.OK;
      expect(removed, isEmpty);
      await sweep(net, after: const Duration(minutes: 4));
      await sweep(net);

      expect(removed, [HEX.encode(handles.single.ohId)]);
      expect(
        net.client.registeredOutboundHandles.single.serverEndpoint,
        'node1:5000',
      );
    });

    test('refused for an hour stays when the others refuse too', () async {
      final (net, handles) = await expired(['node0:5000'], nodes: 2);
      for (final node in net.nodes) {
        node.registerStatus = Status.INVALID_TIMESTAMP;
      }
      await sweep(net);
      await sweep(net, after: const Duration(minutes: 61));
      expect(net.client.registeredOutboundHandles, [handles.single]);
    });

    test('whose host answers fetches but no renewal is replaced once, after an '
        'hour', () async {
      final (net, handles) = await expired(['node0:5000'], nodes: 4);
      final host = net.nodes.first..answersRegistration = false;
      final others = net.nodes.skip(1);
      int elsewhere() =>
          others.fold(0, (sum, node) => sum + node.registrations.length);
      final removed = removals(net);
      for (final after in [2, 59]) {
        await redialed(net);
        await net.client.fetchMessages(handles.single);
        await sweep(net, after: Duration(minutes: after));
      }
      expect(removed, isEmpty);
      // The top-up to three, no replacement.
      expect(elsewhere(), 2);

      await redialed(net);
      await net.client.fetchMessages(handles.single);
      await sweep(net);
      expect(removed, [HEX.encode(handles.single.ohId)]);
      expect(elsewhere(), 3);
      expect(net.client.registeredOutboundHandles, hasLength(3));
      expect(host.fetches, isNotEmpty);
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('is taken by the next node when the first one asked for its '
        'replacement answers unreadably', () async {
      final (net, handles) = await expired(['gone:1'], nodes: 2);
      ScriptedNode? front;
      for (final node in net.nodes) {
        node.onRegistration = () {
          front ??= node;
          node.answersRegistration = node != front;
          if (node == front) node.sendRegisterAnswer([0xff, 0xff, 0xff]);
        };
      }
      final removed = removals(net);
      await sweep(net);
      await sweep(net, after: beyondGrace);
      expect(removed, [HEX.encode(handles.single.ohId)]);
      expect(net.nodes.map((n) => n.registrations.length), [1, 1]);
      expect(
        net.client.registeredOutboundHandles.single.serverEndpoint,
        net.nodes.firstWhere((n) => n != front).endpoint,
      );
    });

    test(
      'gets a new hour for its renewal after an outage of our own',
      () async {
        final (net, handles) = await expired(['node0:5000'], nodes: 2);
        final host = net.nodes.first..answersRegistration = false;
        final other = net.nodes.last..registerStatus = Status.RATE_LIMIT;
        final removed = removals(net);
        await sweep(net);
        for (final node in net.nodes) {
          node
            ..reachable = false
            ..destroy();
        }
        await waitFor(() => net.client.activePeerAddresses.isEmpty);
        await sweep(net);
        other
          ..reachable = true
          ..registerStatus = Status.OK;
        await waitFor(
          () => net.client.activePeerAddresses.isNotEmpty,
          timeout: const Duration(seconds: 60),
        );
        await Future<void>.delayed(const Duration(milliseconds: 200));
        await sweep(net, after: const Duration(hours: 1));

        expect(host.reachable, isFalse);
        expect(removed, isEmpty);
        expect(net.client.registeredOutboundHandles, contains(handles.single));
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test('gets a new hour for its renewal when it expires again', () async {
      final (net, handles) = await expired(['node0:5000'], nodes: 2);
      for (final node in net.nodes) {
        node.registerStatus = Status.RATE_LIMIT;
      }
      final removed = removals(net);
      await sweep(net);
      // Valid again without an OK: the clock was set right.
      final oh = handles.single;
      oh.expiresAtMs = DateTime.now()
          .add(const Duration(days: 1))
          .millisecondsSinceEpoch;
      await sweep(net);
      // Days later it expires while its host is away for a moment.
      oh.expiresAtMs = DateTime.now()
          .subtract(const Duration(hours: 1))
          .millisecondsSinceEpoch;
      net.nodes.first
        ..reachable = false
        ..destroy();
      net.nodes.last.registerStatus = Status.OK;
      await waitFor(() => net.client.activePeerAddresses.length == 1);
      await sweep(net, after: const Duration(days: 2));

      expect(removed, isEmpty);
      expect(net.client.registeredOutboundHandles, contains(oh));
    });

    test('that is renewed starts from the first item again', () async {
      final (net, handles) = await expired(['node0:5000'], nodes: 1);
      handles.single.lastCursor = 2;
      final cursors = <int>[];
      net.client.stateUpdates.listen((u) {
        if (u is OhMailboxUpdate) cursors.add(u.lastCursor);
      });
      await sweep(net);
      expect(handles.single.lastCursor, 0);
      expect(cursors, contains(0));
    });

    test('time without any other node does not count', () async {
      final (net, handles) = await expired(['gone:1'], nodes: 1);
      final node = net.nodes.single..answersRegistration = false;
      await sweep(net);
      node
        ..reachable = false
        ..destroy();
      await waitFor(() => net.client.activePeerAddresses.isEmpty);
      await sweep(net);
      node
        ..reachable = true
        ..answersRegistration = true;
      await waitFor(
        () => net.client.activePeerAddresses.isNotEmpty,
        timeout: const Duration(seconds: 60),
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await sweep(net, after: const Duration(hours: 1));
      expect(net.client.registeredOutboundHandles, contains(handles.single));
    });

    test('an unreadable answer does not end the sweep', () async {
      final (net, handles) = await expired(['node0:5000'], nodes: 2);
      final host = net.nodes.first;
      host.onRegistration = () {
        final broken =
            HEX.encode(host.registrations.last.ohId) ==
            HEX.encode(handles.single.ohId);
        host.answersRegistration = !broken;
        if (broken) host.sendRegisterAnswer([0xff, 0xff, 0xff]);
      };
      net.client.addChannelKeys('other', channelKey, isChannelCreator: true);
      await sweep(net);
      await sweep(net);
      expect(
        net.client.registeredOutboundHandles.where(
          (oh) => oh.channelId == 'other',
        ),
        isNotEmpty,
      );
    });

    test('a sweep made while the clock ran ahead does not hold up the '
        'next ones', () async {
      final net = await network();
      net.client.addChannelKeys('chan', channelKey, isChannelCreator: true);
      net.clockOffset = const Duration(days: 8);
      await net.client.sweepOhRedundancy();
      net.clockOffset = Duration.zero;
      await net.client.sweepOhRedundancy();
      expect(net.registrationCount, 1);
    });

    /// A sweep that is about to replace a mailbox of node0 on node1;
    /// [meanwhile] runs before node1 answers.
    Future<(ScriptedNetwork, OHRegistration, List<String>)> interrupted(
      Future<void> Function(ScriptedNetwork net, OHRegistration oh) meanwhile, {
      bool coupled = false,
    }) async {
      final (net, handles) = await expired(
        ['node0:5000'],
        nodes: 2,
        coupled: coupled,
      );
      final host = net.nodes.first..registerStatus = Status.RATE_LIMIT;
      final other = net.nodes.last..registerStatus = Status.RATE_LIMIT;
      final removed = removals(net);
      await sweep(net);
      other
        ..registerStatus = Status.OK
        ..answersRegistration = false;
      var asked = false;
      other.onRegistration = () {
        if (asked) return;
        asked = true;
        host.registerStatus = Status.OK;
        final expiry = other.registrations.last.requestedExpiresAt;
        meanwhile(
          net,
          handles.single,
        ).then((_) => other.answerRegistration(Status.OK, expiresAtMs: expiry));
      };
      await sweep(net, after: const Duration(minutes: 61));
      expect(asked, isTrue);
      return (net, handles.single, removed);
    }

    test('renewed while its replacement is asked for stays alone', () async {
      final (net, oh, removed) = await interrupted(
        (net, oh) => net.client.renewOutboundHandle(oh),
      );
      expect(removed, isEmpty);
      expect(net.client.registeredOutboundHandles, [oh]);
    });

    test('is left to a failover that started while its replacement was asked '
        'for', () async {
      final (net, oh, removed) = await interrupted((net, oh) async {
        net.nodes.first.fetchStatus = Status.INVALID_SIGNATURE;
        for (var i = 0; i < 3; i++) {
          await net.client.fetchMessages(oh);
        }
      }, coupled: true);
      expect(removed, isEmpty);
      expect(net.client.registeredOutboundHandles, [oh]);
    });
  });

  group('a lifetime in the answer that is not in the future', () {
    Future<ScriptedNetwork> answering() async {
      final net = await network();
      final node = net.nodes.single;
      node.answersRegistration = false;
      node.onRegistration = () =>
          node.answerRegistration(Status.OK, expiresAtMs: fixnum.Int64(1));
      return net;
    }

    int inSixDays() =>
        DateTime.now().add(const Duration(days: 6)).millisecondsSinceEpoch;

    test('leaves a new mailbox the requested one', () async {
      final net = await answering();
      final oh = await net.client.registerOutboundHandle(channelId: 'chan');
      expect(oh.expiresAtMs, greaterThan(inSixDays()));
    });

    test('leaves a renewed mailbox the requested one', () async {
      final net = await answering();
      final oh = await mailbox(derived: true, lifetime: Duration.zero);
      expect(await net.client.renewOutboundHandle(oh), isTrue);
      expect(oh.expiresAtMs, greaterThan(inSixDays()));
    });
  });

  test('a HANDLE_EXPIRED receipt looks the counterpart up again', () async {
    final net = await network();
    final node = net.nodes.single;
    final channel = await Channel.generate('lookup');
    net.client.addChannelKeys(
      channel.id,
      channel.encryptionKey,
      channelSecret: channel.channelSecret,
      counterpartOhSet: [await counterpart(derived: true, endpoint: 'gone:1')],
      isChannelCreator: true,
    );
    final own = await mailbox(derived: true, channelId: channel.id);
    await net.client.restoreOutboundHandle(own);
    await net.client.sendMessage(channel.id, 'hello');
    await waitFor(() => node.garlic.isNotEmpty, description: 'deposit');
    final deposit = (await net.peeled()).single;

    Future<int> lookups() async => (await net.peeled())
        .where((p) => p.cmd == GarlicBuilder.cmdRecordLookup)
        .length;
    expect(await lookups(), 0);
    node.mailbox.add(
      MailItem()
        ..sessionTag = deposit.ackTag!
        ..payload = const RoutingAck(timestampMs: 1, status: 2).encode()
        ..receivedAtMs = fixnum.Int64(DateTime.now().millisecondsSinceEpoch),
    );
    await net.client.fetchMessages(own);
    await Future.delayed(const Duration(milliseconds: 500));
    expect(await lookups(), greaterThan(0));
  });

  test('after a HANDLE_EXPIRED receipt the way to the counterpart ends at the '
      'host, until its mailbox set changes', () async {
    final net = await network();
    final node = net.nodes.single;
    final host = HEX.encode(node.hop.nodeId);
    final theirs = await counterpart(derived: true);
    net.client.addChannelKeys(
      'chan',
      channelKey,
      counterpartOhSet: [theirs],
      isChannelCreator: true,
    );
    final own = await mailbox(derived: true);
    await net.client.restoreOutboundHandle(own);
    final partner = await RatchetSession.create(
      channelKey: channelKey,
      isChannelCreator: false,
    );

    /// The route of one message to the counterpart.
    Future<PeeledPacket> send() async {
      node.garlic.clear();
      await net.client.sendMessage('chan', 'hello');
      await waitFor(() => node.garlic.isNotEmpty, description: 'deposit');
      return (await net.peeled()).first;
    }

    final before = await send();
    expect(before.route, isNot(contains(host)));
    node.mailbox.add(
      MailItem()
        ..sessionTag = before.ackTag!
        ..payload = const RoutingAck(timestampMs: 1, status: 2).encode()
        ..receivedAtMs = fixnum.Int64(1),
    );
    await net.client.fetchMessages(own);
    await Future<void>.delayed(const Duration(milliseconds: 200));

    for (var i = 0; i < 2; i++) {
      final after = await send();
      expect(after.route.last, host);
      expect(after.route, hasLength(before.route.length));
    }

    final moved = await counterpart(derived: true, fill: 5);
    node.mailbox.add(
      MailItem()
        ..payload = await partner.encrypt(
          ChannelMessage(
            messageId: Uint8List.fromList(List<int>.filled(16, 1)),
            timestampMs: 1,
            content: '',
            ohUpdate: Uint8List.fromList(
              utf8.encode(jsonEncode([moved.toJsonMap()])),
            ),
          ),
          'chan',
        )
        ..receivedAtMs = fixnum.Int64(2),
    );
    await net.client.fetchMessages(own);
    await waitFor(
      () =>
          HEX.encode(net.client.counterpartOhIds('chan').single) ==
          HEX.encode(moved.handleId),
      description: 'new set',
    );
    expect((await send()).route, isNot(contains(host)));
  });

  group('the mark of a HANDLE_EXPIRED receipt', () {
    late ScriptedNetwork net;
    late ScriptedNode node;
    late OHRegistration own;
    var received = 0;

    setUp(() async {
      net = await network();
      node = net.nodes.single;
      net.client.addChannelKeys(
        'chan',
        channelKey,
        counterpartOhSet: [await counterpart(derived: true)],
        isChannelCreator: true,
      );
      own = await mailbox(derived: true);
      await net.client.restoreOutboundHandle(own);
    });

    /// One message to the counterpart, as it left.
    Future<PeeledPacket> send() async {
      node.garlic.clear();
      await net.client.sendMessage('chan', 'hello');
      await waitFor(() => node.garlic.isNotEmpty, description: 'deposit');
      return (await net.peeled()).first;
    }

    Future<bool> endsAtHost() async =>
        (await send()).route.last == HEX.encode(node.hop.nodeId);

    Future<void> deliver(MailItem item) async {
      node.mailbox.add(item..receivedAtMs = fixnum.Int64(++received));
      await net.client.fetchMessages(own);
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }

    Future<void> expired(PeeledPacket sent) => deliver(
      MailItem()
        ..sessionTag = sent.ackTag!
        ..payload = const RoutingAck(timestampMs: 1, status: 2).encode(),
    );

    test('lasts ten minutes, from the last receipt', () async {
      await expired(await send());
      net.elapsedOffset += const Duration(minutes: 9);
      final again = await send();
      expect(again.route.last, HEX.encode(node.hop.nodeId));

      await expired(again);
      net.elapsedOffset += const Duration(minutes: 9);
      expect(await endsAtHost(), isTrue);
      net.elapsedOffset += const Duration(minutes: 1);
      expect(await endsAtHost(), isFalse);
    });

    test('is not set by a late receipt for a mailbox that is gone', () async {
      final before = await send();
      final partner = await RatchetSession.create(
        channelKey: channelKey,
        isChannelCreator: false,
      );
      final moved = await counterpart(derived: true, fill: 5);
      await deliver(
        MailItem()
          ..payload = await partner.encrypt(
            ChannelMessage(
              messageId: Uint8List.fromList(List<int>.filled(16, 1)),
              timestampMs: 1,
              content: '',
              ohUpdate: Uint8List.fromList(
                utf8.encode(jsonEncode([moved.toJsonMap()])),
              ),
            ),
            'chan',
          ),
      );
      expect(net.client.counterpartOhIds('chan').single, moved.handleId);

      await expired(before);
      expect(await endsAtHost(), isFalse);
    });
  });

  group('a register answer that did not arrive in time', () {
    test('is given up after a while, so the next one is read', () async {
      final net = await network();
      final node = net.nodes.single;
      final oh = await mailbox(derived: true);
      node.answersRegistration = false;
      expect(await net.client.renewOutboundHandle(oh), isFalse);

      net.elapsedOffset += const Duration(seconds: 31);
      node.answersRegistration = true;
      await redialed(net);
      expect(await net.client.renewOutboundHandle(oh), isTrue);
    });

    test('does not count for a later request when it arrives late', () async {
      final net = await network();
      final node = net.nodes.single;
      final oh = await mailbox(derived: true);
      node.hold.add(150);
      expect(await net.client.renewOutboundHandle(oh), isFalse);
      await redialed(net);

      net.elapsedOffset += const Duration(seconds: 15);
      final next = net.client.renewOutboundHandle(oh);
      await waitFor(
        () => node.registrations.length == 2,
        description: 'second request',
      );
      // The late one.
      node.held[0].answer(
        (RegisterOhResponse()..status = Status.OK).writeToBuffer(),
      );
      node.held[1].answer(
        (RegisterOhResponse()..status = Status.BAD_REQUEST).writeToBuffer(),
      );
      expect(await next, isFalse);
    });
  });

  group('a node that refuses a registration', () {
    test('is not asked again in the same pass when the clock steps '
        'back', () async {
      final net = await network();
      final node = net.nodes.single..registerStatus = Status.OH_ID_MISMATCH;
      node.onRegistration = () {
        net.clockOffset -= const Duration(hours: 1);
        // Ends a loop that would not end by itself.
        if (node.registrations.length > 3) node.registerStatus = Status.OK;
      };
      net.client.addChannelKeys('chan', channelKey, isChannelCreator: true);
      await net.client.restoreOutboundHandle(
        await mailbox(derived: true, channelId: 'other'),
      );
      await net.client.sweepOhRedundancy();
      net.clockOffset = const Duration(minutes: 2);
      await net.client.sweepOhRedundancy();

      // One for 'chan'; 'other' has no channel here.
      expect(node.registrations, hasLength(1));
    });

    void channels(ScriptedNetwork net, int count) {
      for (var i = 0; i < count; i++) {
        net.client.addChannelKeys('chan$i', channelKey, isChannelCreator: true);
      }
    }

    Future<void> previousMailboxes(ScriptedNetwork net, int count) async {
      for (var i = 0; i < count; i++) {
        await net.client.restoreOutboundHandle(
          await mailbox(derived: false, channelId: 'chan$i', fill: i + 1),
        );
      }
    }

    int derived(ScriptedNetwork net, String channelId) => net
        .client
        .registeredOutboundHandles
        .where((oh) => oh.channelId == channelId && oh.isDerived)
        .length;

    for (final status in [Status.RATE_LIMIT, Status.INVALID_TIMESTAMP]) {
      test('with $status is passed over, in every channel of the sweep, and '
          'asked again on the next', () async {
        final net = await network(nodes: 3);
        net.nodes.first.registerStatus = status;
        channels(net, 4);
        await previousMailboxes(net, 4);

        await net.client.sweepOhRedundancy();

        expect(net.nodes.first.registrations, hasLength(1));
        for (var i = 0; i < 4; i++) {
          expect(derived(net, 'chan$i'), 2, reason: 'chan$i');
        }

        net.clockOffset = const Duration(minutes: 2);
        await net.client.sweepOhRedundancy();
        expect(net.nodes.first.registrations, hasLength(2));

        net.nodes.first.registerStatus = Status.OK;
        net.clockOffset = const Duration(minutes: 4);
        await net.client.sweepOhRedundancy();
        expect(derived(net, 'chan3'), 3);
      });
    }

    test('everywhere: one registration per node and sweep, however many '
        'channels', () async {
      final net = await network(nodes: 2);
      for (final node in net.nodes) {
        node.registerStatus = Status.RATE_LIMIT;
      }
      channels(net, 20);
      await previousMailboxes(net, 20);

      await net.client.sweepOhRedundancy();
      expect(net.registrationCount, 2);
      net.clockOffset = const Duration(minutes: 2);
      await net.client.sweepOhRedundancy();
      expect(net.registrationCount, 4);
    });
  });

  group('failover', () {
    Future<OHRegistration> channel(
      ScriptedNetwork net, {
      String endpoint = 'node0:5000',
    }) async {
      net.client.addChannelKeys(
        'chan',
        channelKey,
        counterpartOhSet: [await counterpart(derived: true)],
        isChannelCreator: true,
      );
      final oh = await mailbox(derived: true, endpoint: endpoint);
      await net.client.restoreOutboundHandle(oh);
      return oh;
    }

    Future<void> fetch(
      ScriptedNetwork net,
      OHRegistration oh,
      int times,
    ) async {
      for (var i = 0; i < times; i++) {
        await net.client.fetchMessages(oh);
      }
      await Future.delayed(const Duration(milliseconds: 500));
    }

    test('passes over a refusing node to the next one', () async {
      final net = await network(nodes: 3);
      final oh = await channel(net);
      net.nodes[0].fetchStatus = Status.INVALID_SIGNATURE;
      net.nodes[1].registerStatus = Status.BAD_REQUEST;
      await fetch(net, oh, 3);

      await waitFor(() => !holds(net.client, oh), description: 'moved');
      expect(net.nodes[1].registrations, hasLength(1));
      expect(net.nodes[2].registrations, hasLength(1));
      expect(
        net.client.registeredOutboundHandles.single.serverEndpoint,
        'node2:5000',
      );
    });

    test('with an unreachable host and a refused replacement is tried once a '
        'minute, not with every fetch', () async {
      final net = await network();
      final oh = await channel(net, endpoint: 'gone:1');
      net.nodes.single.registerStatus = Status.BAD_REQUEST;

      await fetch(net, oh, 12);
      expect(net.registrationCount, 1);
      net.clockOffset = const Duration(minutes: 2);
      await fetch(net, oh, 12);
      expect(net.registrationCount, 2);
      expect(holds(net.client, oh), isTrue);
    });

    test('keeps the old mailbox until a new node confirms', () async {
      final net = await network();
      final oh = await channel(net, endpoint: 'gone:1');
      final node = net.nodes.single..answersRegistration = false;

      await fetch(net, oh, 3);
      expect(node.registrations, hasLength(1));
      // Longer than the client waits for the answer.
      await Future<void>.delayed(const Duration(seconds: 11));
      expect(holds(net.client, oh), isTrue);

      node.answersRegistration = true;
      net.clockOffset = const Duration(minutes: 2);
      // The connection no longer waits for the lost answer.
      net.elapsedOffset = const Duration(seconds: 31);
      await fetch(net, oh, 1);
      await waitFor(() => !holds(net.client, oh), description: 'moved');
    });

    test('passes over a silent node to the next one', () async {
      final net = await network(nodes: 2);
      final oh = await channel(net, endpoint: 'gone:1');
      ScriptedNode? front;
      for (final node in net.nodes) {
        node.onRegistration = () {
          front ??= node;
          node.answersRegistration = node != front;
        };
      }

      await fetch(net, oh, 3);
      await waitFor(
        () => !holds(net.client, oh),
        timeout: const Duration(seconds: 20),
        description: 'moved',
      );
      expect(net.nodes.map((n) => n.registrations.length), [1, 1]);
      expect(
        net.client.registeredOutboundHandles.single.serverEndpoint,
        net.nodes.firstWhere((n) => n != front).endpoint,
      );
    });

    /// A derived mailbox of 'chan' on each of [endpoints]; the first is on the
    /// host that goes away.
    Future<List<OHRegistration>> mailboxes(
      ScriptedNetwork net,
      List<String> endpoints,
    ) async {
      final first = await channel(net, endpoint: endpoints.first);
      final rest = [
        for (final endpoint in endpoints.skip(1))
          await mailbox(derived: true, endpoint: endpoint),
      ];
      for (final oh in rest) {
        await net.client.restoreOutboundHandle(oh);
      }
      return [first, ...rest];
    }

    String movedTo(ScriptedNetwork net, List<OHRegistration> before) => net
        .client
        .registeredOutboundHandles
        .singleWhere((oh) => !before.contains(oh))
        .serverEndpoint!;

    test('takes the node without a mailbox of the channel', () async {
      final net = await network(nodes: 3);
      final all = await mailboxes(net, ['gone:1', 'node0:5000', 'node1:5000']);
      await fetch(net, all.first, 3);

      await waitFor(() => !holds(net.client, all.first), description: 'moved');
      expect(movedTo(net, all), 'node2:5000');
      expect(net.registrationCount, 1);
    });

    test('takes an occupied node when no other one is left', () async {
      final net = await network(nodes: 2);
      final all = await mailboxes(net, ['gone:1', 'node0:5000', 'node1:5000']);
      await fetch(net, all.first, 3);

      await waitFor(() => !holds(net.client, all.first), description: 'moved');
      expect(net.registrationCount, 1);
    });

    // Three mailboxes a channel below: the sweep has none to add, so every
    // registration is a failover's.

    /// One minute later, a further failing fetch of each of [old].
    Future<void> later(ScriptedNetwork net, List<OHRegistration> old) async {
      net.clockOffset += const Duration(minutes: 2);
      net.elapsedOffset += const Duration(minutes: 2);
      for (final oh in old) {
        await net.client.fetchMessages(oh);
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }

    test('takes an occupied node when the free one keeps refusing', () async {
      final net = await network(nodes: 2);
      final all = await mailboxes(net, ['gone:1', 'node0:5000', 'node0:5000']);
      net.nodes.last.registerStatus = Status.BAD_REQUEST;
      await fetch(net, all.first, 3);
      for (var i = 0; i < 4; i++) {
        await later(net, [all.first]);
      }
      expect(holds(net.client, all.first), isTrue);
      expect(net.nodes.map((n) => n.registrations.length), [0, 5]);

      await later(net, [all.first]);
      await waitFor(() => !holds(net.client, all.first), description: 'moved');
      expect(movedTo(net, all), 'node0:5000');
      expect(net.nodes.map((n) => n.registrations.length), [1, 6]);
    });

    test('counts the refusals of the free node anew once the old mailbox '
        'answers a fetch', () async {
      final net = await network(nodes: 3);
      final host = net.nodes.first;
      final all = await mailboxes(net, [
        'node0:5000',
        'node1:5000',
        'node1:5000',
      ]);
      net.nodes.last.registerStatus = Status.BAD_REQUEST;
      Future<void> hostAway() async {
        host
          ..reachable = false
          ..destroy();
        await waitFor(() => net.client.activePeerAddresses.length == 2);
        await fetch(net, all.first, 3);
        await later(net, [all.first]);
        await later(net, [all.first]);
      }

      await hostAway();
      host.reachable = true;
      net.clockOffset += const Duration(minutes: 2);
      await net.client.addPeer(host.endpoint);
      await waitFor(() => net.client.activePeerAddresses.length == 3);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await net.client.fetchMessages(all.first);
      net.clockOffset += const Duration(minutes: 2);
      await hostAway();

      expect(net.nodes.last.registrations, hasLength(6));
      expect(net.client.registeredOutboundHandles, all);
    });

    test('waits for the free node that left a registration '
        'unanswered', () async {
      final net = await network(nodes: 2);
      final free = net.nodes.last..answersRegistration = false;
      final all = await mailboxes(net, ['gone:1', 'node0:5000', 'node0:5000']);
      await fetch(net, all.first, 3);
      // Longer than the client waits for the answer.
      await Future<void>.delayed(const Duration(seconds: 11));
      expect(holds(net.client, all.first), isTrue);

      free.answersRegistration = true;
      await later(net, [all.first]);
      await waitFor(() => !holds(net.client, all.first), description: 'moved');
      expect(movedTo(net, all), 'node1:5000');
      expect(net.nodes.map((n) => n.registrations.length), [0, 2]);
    });

    /// A further channel [id] with a mailbox on a host that is gone and two
    /// on node0; returns the former.
    Future<OHRegistration> furtherChannel(
      ScriptedNetwork net,
      String id,
    ) async {
      net.client.addChannelKeys(
        id,
        channelKey,
        counterpartOhSet: [await counterpart(derived: true)],
        isChannelCreator: true,
      );
      final all = [
        for (final endpoint in ['gone:1', 'node0:5000', 'node0:5000'])
          await mailbox(derived: true, channelId: id, endpoint: endpoint),
      ];
      for (final oh in all) {
        await net.client.restoreOutboundHandle(oh);
      }
      return all.first;
    }

    test('of several channels wait for the free node that drops the '
        'connection at a registration', () async {
      final net = await network(nodes: 2);
      final free = net.nodes.last;
      var dropped = false;
      free.onRegistration = () {
        if (!dropped) free.destroy();
        dropped = true;
      };
      final dead = [
        for (var i = 0; i < 4; i++) await furtherChannel(net, 'chan$i'),
      ];
      for (var i = 0; i < 3; i++) {
        for (final oh in dead) {
          await net.client.fetchMessages(oh);
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(dead.where((oh) => holds(net.client, oh)), hasLength(4));

      net.clockOffset += const Duration(minutes: 2);
      await net.client.addPeer(free.endpoint);
      await redialed(net);
      await later(net, dead);
      await waitFor(
        () => !dead.any((oh) => holds(net.client, oh)),
        description: 'moved',
      );
      expect(net.nodes.map((n) => n.registrations.length), [0, 5]);
    });

    test('is put off once by many failing fetches within a minute', () async {
      final net = await network(nodes: 2);
      net.nodes.last.registerStatus = Status.BAD_REQUEST;
      final first = await furtherChannel(net, 'chan0');
      final second = await furtherChannel(net, 'chan1');
      await fetch(net, first, 3);
      // The free node is pausing now, so it is not asked.
      for (var i = 0; i < 12; i++) {
        await net.client.fetchMessages(second);
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(holds(net.client, second), isTrue);
      expect(net.nodes.map((n) => n.registrations.length), [0, 1]);

      // Four more put-offs are left.
      for (var i = 0; i < 4; i++) {
        await later(net, [second]);
      }
      expect(holds(net.client, second), isTrue);
      await later(net, [second]);
      await waitFor(() => !holds(net.client, second), description: 'moved');
      expect(net.nodes.map((n) => n.registrations.length), [1, 6]);
    });

    test('waits for the free node again after a failover that moved the '
        'mailbox', () async {
      final net = await network(nodes: 3);
      final all = await mailboxes(net, ['gone:1', 'node0:5000', 'node0:5000']);
      final target = net.nodes[1];
      target.registerStatus = Status.BAD_REQUEST;
      net.nodes[2].registerStatus = Status.BAD_REQUEST;
      await fetch(net, all.first, 3);
      for (var i = 0; i < 4; i++) {
        await later(net, [all.first]);
      }
      target.registerStatus = Status.OK;
      await later(net, [all.first]);
      await waitFor(() => !holds(net.client, all.first), description: 'moved');
      expect(movedTo(net, all), target.endpoint);

      final replacement = net.client.registeredOutboundHandles.singleWhere(
        (oh) => !all.contains(oh),
      );
      target
        ..reachable = false
        ..destroy();
      await waitFor(() => net.client.activePeerAddresses.length == 2);
      net.clockOffset += const Duration(minutes: 2);
      await fetch(net, replacement, 3);
      expect(holds(net.client, replacement), isTrue);
      expect(net.nodes.first.registrations, isEmpty);
    });

    test('of more channels than the free node takes in a minute all end on '
        'it', () async {
      final net = await network(nodes: 2);
      final free = net.nodes.last;
      var inWindow = 0;
      free.onRegistration = () {
        free.registerStatus = ++inWindow > 5 ? Status.RATE_LIMIT : Status.OK;
      };
      final dead = <OHRegistration>[];
      for (var i = 0; i < 7; i++) {
        net.client.addChannelKeys(
          'chan$i',
          channelKey,
          counterpartOhSet: [await counterpart(derived: true)],
          isChannelCreator: true,
        );
        for (final endpoint in ['gone:1', 'node0:5000', 'node0:5000']) {
          final oh = await mailbox(
            derived: true,
            channelId: 'chan$i',
            endpoint: endpoint,
          );
          await net.client.restoreOutboundHandle(oh);
          if (endpoint == 'gone:1') dead.add(oh);
        }
      }
      for (final oh in dead) {
        await fetch(net, oh, 3);
      }
      expect(dead.where((oh) => holds(net.client, oh)), hasLength(2));

      inWindow = 0;
      await later(net, dead.where((oh) => holds(net.client, oh)).toList());
      await waitFor(
        () => !dead.any((oh) => holds(net.client, oh)),
        description: 'all moved',
      );
      expect(net.nodes.first.registrations, isEmpty);
    });

    test('does not count a mailbox of an earlier app version as '
        'occupying its node', () async {
      final net = await network(nodes: 2);
      final all = await mailboxes(net, ['gone:1', 'node0:5000', 'node0:5000']);
      all.add(await mailbox(derived: false, endpoint: 'node1:5000'));
      await net.client.restoreOutboundHandle(all.last);
      await fetch(net, all.first, 3);

      await waitFor(() => !holds(net.client, all.first), description: 'moved');
      expect(movedTo(net, all), 'node1:5000');
    });

    test('of several channels asks each silent node once', () async {
      final net = await network(nodes: 2);
      for (final node in net.nodes) {
        node.answersRegistration = false;
      }
      final all = <OHRegistration>[];
      for (var i = 0; i < 5; i++) {
        net.client.addChannelKeys(
          'chan$i',
          channelKey,
          counterpartOhSet: [await counterpart(derived: true)],
          isChannelCreator: true,
        );
        all.add(
          await mailbox(derived: true, channelId: 'chan$i', endpoint: 'gone:1'),
        );
        await net.client.restoreOutboundHandle(all.last);
      }
      for (final oh in all) {
        for (var i = 0; i < 3; i++) {
          await net.client.fetchMessages(oh);
        }
      }
      // Longer than the client waits for both answers, one after the other.
      await Future<void>.delayed(const Duration(seconds: 25));

      expect(net.nodes.map((n) => n.registrations.length), [1, 1]);
      expect(net.client.registeredOutboundHandles, all);
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('does not take over once the old mailbox answers a fetch '
        'again', () async {
      final net = await network(nodes: 2);
      final host = net.nodes.first;
      final other = net.nodes.last;
      final oh = await channel(net);
      host
        ..reachable = false
        ..destroy();
      await waitFor(() => net.client.activePeerAddresses.length == 1);
      var back = false;
      other.onRegistration = () {
        other.answersRegistration = false;
        final expiry = other.registrations.last.requestedExpiresAt;
        () async {
          host.reachable = true;
          net.clockOffset += const Duration(minutes: 2);
          await net.client.addPeer(host.endpoint);
          await waitFor(() => net.client.activePeerAddresses.length == 2);
          await Future<void>.delayed(const Duration(milliseconds: 200));
          await net.client.fetchMessages(oh);
          other.answerRegistration(Status.OK, expiresAtMs: expiry);
          back = true;
        }();
      };

      await fetch(net, oh, 3);
      await waitFor(() => back, description: 'the old host answered');
      await Future<void>.delayed(const Duration(milliseconds: 300));

      expect(host.fetches, isNotEmpty);
      expect(net.client.registeredOutboundHandles, [oh]);
    });

    test(
      'follows renewals that stay refused although fetching works',
      () async {
        final net = await network(nodes: 2);
        final oh = await channel(net);
        net.nodes.first.registerStatus = Status.INVALID_SIGNATURE;
        for (var i = 0; i < 3; i++) {
          expect(await net.client.renewOutboundHandle(oh), isFalse);
          await net.client.fetchMessages(oh);
        }

        await waitFor(() => !holds(net.client, oh), description: 'moved');
        expect(net.nodes.last.registrations, hasLength(1));
      },
    );
  });

  group('a derived mailbox the node does not have', () {
    test('is registered again at most once a minute when rate-limited, with '
        'the cursor reset once', () async {
      final net = await network();
      final node = net.nodes.single;
      node.fetchStatus = Status.NOT_FOUND;
      node.registerStatus = Status.RATE_LIMIT;
      final oh = await mailbox(derived: true);
      oh.lastCursor = 7;
      await net.client.restoreOutboundHandle(oh);
      final updates = <OhMailboxUpdate>[];
      final sub = net.client.stateUpdates.of<OhMailboxUpdate>().listen(
        updates.add,
      );
      addTearDown(sub.cancel);
      Future<void> fetchOften() async {
        for (var i = 0; i < 12; i++) {
          await net.client.fetchMessages(oh);
          await Future.delayed(const Duration(milliseconds: 20));
        }
      }

      await fetchOften();
      expect(net.registrationCount, 1);
      net.clockOffset = const Duration(minutes: 2);
      await fetchOften();
      expect(net.registrationCount, 2);
      expect(updates.map((u) => u.lastCursor), [0]);
    });

    test(
      'waits the minute after a registration without an answer too',
      () async {
        final net = await network();
        final node = net.nodes.single;
        node.fetchStatus = Status.NOT_FOUND;
        node.answersRegistration = false;
        final oh = await mailbox(derived: true);
        await net.client.restoreOutboundHandle(oh);

        await net.client.fetchMessages(oh);
        await Future.delayed(const Duration(seconds: 11));
        await net.client.fetchMessages(oh);
        await Future.delayed(const Duration(milliseconds: 500));
        expect(net.registrationCount, 1);
      },
    );
  });

  test('the own set reaches the app as soon as a mailbox of the sweep is '
      'registered', () async {
    final net = await network(nodes: 3);
    net.nodes[1].answersRegistration = false;
    net.client.addChannelKeys('chan', channelKey, isChannelCreator: true);
    await net.client.restoreOutboundHandle(await mailbox(derived: false));
    final sets = <OwnOhSetUpdate>[];
    final sub = net.client.stateUpdates.of<OwnOhSetUpdate>().listen(sets.add);
    addTearDown(sub.cancel);

    final sweep = net.client.sweepOhRedundancy();
    await waitFor(
      () => net.nodes[1].registrations.isNotEmpty,
      description: 'the second registration is under way',
    );
    expect(sets.single.handles.where((oh) => oh.isDerived), hasLength(1));
    await sweep;
  });

  test('a mailbox the sweep adds does not publish the record unread', () async {
    final net = await network();
    final channel = await Channel.generate('first');
    net.client.addChannelKeys(
      channel.id,
      channel.encryptionKey,
      channelSecret: channel.channelSecret,
      isChannelCreator: true,
    );
    await net.client.sweepOhRedundancy();
    net.clockOffset = const Duration(minutes: 2);
    await net.client.sweepOhRedundancy();
    await waitFor(
      () => net.nodes.single.garlic.isNotEmpty,
      description: 'rendezvous traffic',
    );
    await Future.delayed(const Duration(milliseconds: 500));

    final commands = (await net.peeled()).map((p) => p.cmd).toList();
    expect(commands.first, GarlicBuilder.cmdRecordLookup);
    expect(commands, isNot(contains(GarlicBuilder.cmdRecordStore)));
  });

  test('no mailbox is added or moved while the restore is running', () async {
    final net = await network(nodes: 3);
    final own = [
      for (var i = 0; i < 3; i++)
        await mailbox(derived: true, endpoint: 'node$i:5000'),
    ];
    net.client.beginStateRestore();
    net.client.addChannelKeys('chan', channelKey, isChannelCreator: true);
    await net.client.restoreOutboundHandle(own.first);
    await net.client.sweepOhRedundancy();
    await net.client.ensureOhRedundancy('chan');
    expect(net.registrationCount, 0);

    await net.client.restoreOutboundHandle(own[1]);
    net.client.completeStateRestore();
    // The held sweep did not use up its minute.
    await net.client.sweepOhRedundancy();
    expect(net.registrationCount, 1);
  });

  test('an announce naming another key for a known mailbox id is '
      'adopted', () async {
    final net = await network();
    final theirs = await counterpart(derived: false);
    net.client.addChannelKeys(
      'chan',
      channelKey,
      counterpartOhId: theirs.handleId,
      counterpartOhEndpoint: theirs.serverEndpoint,
      isChannelCreator: true,
    );
    final own = await mailbox(derived: true);
    await net.client.restoreOutboundHandle(own);
    final partner = await RatchetSession.create(
      channelKey: channelKey,
      isChannelCreator: false,
    );
    final payload = await partner.encrypt(
      ChannelMessage(
        messageId: Uint8List.fromList(List<int>.filled(16, 1)),
        timestampMs: 1,
        content: '',
        ohUpdate: Uint8List.fromList(
          utf8.encode(jsonEncode([theirs.toJsonMap()])),
        ),
      ),
      'chan',
    );
    net.nodes.single.mailbox.add(
      MailItem()
        ..payload = payload
        ..receivedAtMs = fixnum.Int64(1),
    );
    final updates = <CounterpartOhUpdate>[];
    final sub = net.client.stateUpdates.of<CounterpartOhUpdate>().listen(
      updates.add,
    );
    addTearDown(sub.cancel);

    await net.client.fetchMessages(own);
    await waitFor(() => updates.isNotEmpty, description: 'new set');

    expect(updates.single.descriptors.single.authPublicKey, isNotEmpty);
  });
}
