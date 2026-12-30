import 'dart:typed_data';

import 'package:redpanda_light_client/src/domain/message_body.dart';
import 'package:fixnum/fixnum.dart' as fixnum;
import 'package:hex/hex.dart';
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/isolate_protocol.dart';
import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/client/worker_replay_state.dart';
import 'package:redpanda_light_client/src/crypto/channel_message.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/ratchet.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:redpanda_light_client/src/domain/rendezvous_state_update.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';
import 'package:redpanda_light_client/src/generated/outbound.pb.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';

import '../helpers/derived_registration.dart';
import '../helpers/scripted_node.dart';
import '../helpers/wait_for.dart';
import 't160_t161_pairing_test.dart' as pairing;

/// A removed 1:1 channel is forgotten by the network client.
void main() {
  final channelId = 'cd' * 32;
  final key = List<int>.filled(32, 7);

  late ScriptedNetwork net;
  late ScriptedNode node;
  late RedPandaLightClient client;
  late List<StateUpdate> states;

  setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
  tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

  setUp(() async {
    net = await ScriptedNetwork.start();
    client = net.client;
    node = net.nodes.single;
    states = [];
    client.stateUpdates.listen(states.add);
    client.addChannelKeys(channelId, key, isChannelCreator: true);
  });

  tearDown(() => client.disconnect());

  Future<OHRegistration> mailbox() async {
    final oh = await derivedRegistration(
      channelId: channelId,
      serverEndpoint: node.endpoint,
    );
    await client.restoreOutboundHandle(oh);
    return oh;
  }

  int fetchesOf(OHRegistration oh) => node.fetches
      .where((f) => HEX.encode(f.ohId) == HEX.encode(oh.ohId))
      .length;

  test('nothing of it is fetched, renewed or registered any more', () async {
    final oh = await mailbox();
    await client.fetchMessages(oh);
    expect(fetchesOf(oh), 1);

    await client.removeChannel(channelId);

    expect(client.knowsChannel(channelId), isFalse);
    expect(client.channelEncryptionKeyOf(channelId), isNull);
    expect(client.registeredOutboundHandles, isEmpty);
    final registrations = node.registrations.length;
    await client.fetchMessages(oh);
    expect(await client.renewOutboundHandle(oh), isFalse);
    await client.ensureOhRedundancy(channelId);
    for (var i = 0; i < 2; i++) {
      net.clockOffset += const Duration(minutes: 2);
      await client.sweepOhRedundancy();
    }
    expect(fetchesOf(oh), 1);
    expect(node.registrations, hasLength(registrations));
    await expectLater(
      client.sendMessage(channelId, const MessageBody(text: 'late')),
      throwsA(isA<StateError>()),
    );
  });

  test('a fetch under way delivers and stores nothing', () async {
    final oh = await mailbox();
    final partner = await RatchetSession.create(
      channelKey: key,
      isChannelCreator: false,
    );
    final payload = await partner.encrypt(
      ChannelMessage(
        messageId: crypto.random.bytes(16),
        timestampMs: 1,
        content: 'late',
      ),
      channelId,
    );
    final answer = FetchResponse()
      ..status = Status.OK
      ..nextCursor = fixnum.Int64.ONE
      ..items.add(MailItem()..payload = payload);
    node.hold.add(152);
    final fetch = client.fetchMessages(oh);
    await waitFor(() => node.held.any((r) => r.command == 152));

    await client.removeChannel(channelId);
    states.clear();
    node.held
        .firstWhere((r) => r.command == 152)
        .answer(answer.writeToBuffer());

    expect(await fetch, isEmpty);
    await pumpEventQueue();
    expect(states, isEmpty);
  });

  test('a registration under way leaves no mailbox behind', () async {
    node.hold.add(150);
    final registration = client.registerOutboundHandle(channelId: channelId);
    await waitFor(() => node.held.any((r) => r.command == 150));

    await client.removeChannel(channelId);
    node.held
        .firstWhere((r) => r.command == 150)
        .answer((RegisterOhResponse()..status = Status.OK).writeToBuffer());

    expect((await registration).serverEndpoint, isNull);
    expect(client.registeredOutboundHandles, isEmpty);
  });

  test('the same id added again starts afresh', () async {
    final id = 'ef' * 32;
    client.addChannelKeys(
      id,
      key,
      isChannelCreator: true,
      sessionTags: {'aa' * 16: DateTime.now().millisecondsSinceEpoch},
    );
    expect(client.sessionTagsForTesting(id), hasLength(1));

    await client.removeChannel(id);
    expect(client.sessionTagsForTesting(id), isEmpty);
    final other = List<int>.filled(32, 9);
    client.addChannelKeys(id, other, isChannelCreator: false);

    expect(client.channelEncryptionKeyOf(id), other);
    expect(client.sessionTagsForTesting(id), isEmpty);
    await client.registerOutboundHandle(channelId: id);
    expect(client.registeredOutboundHandles, hasLength(1));
  });

  test('a send under way leaves no state behind', () async {
    final id = 'ef' * 32;
    client.addChannelKeys(
      id,
      key,
      isChannelCreator: true,
      counterpartOhId: List.filled(20, 3),
      counterpartOhEndpoint: 'partner:1',
    );
    await pumpEventQueue();
    states.clear();

    final send = client.sendMessage(id, const MessageBody(text: 'late'));
    final failed = expectLater(send, throwsStateError);
    await client.removeChannel(id);

    await failed;
    await pumpEventQueue();
    expect(states.whereType<RatchetStateUpdate>(), isEmpty);
  });

  test('a lookup which is out and the armed timers do nothing', () async {
    final (joiner, scripted, relays) = await pairing.connectedClient();
    addTearDown(joiner.disconnect);
    final seen = <StateUpdate>[];
    joiner.stateUpdates.listen(seen.add);
    joiner.addChannelKeys(
      pairing.chan,
      pairing.channelKey,
      channelSecret: pairing.channelSecret,
      isChannelCreator: false,
    );
    await joiner.registerOutboundHandle(channelId: pairing.chan);
    await pairing.pumpUntil(
      () async =>
          (await pairing.peelAll(scripted, relays)).any((s) => s.isLookup),
    );
    expect(joiner.pairingLookupsActive(pairing.chan), isTrue);

    await joiner.removeChannel(pairing.chan);
    final sent = scripted.garlic.length;
    seen.clear();
    // past the hold and every pairing step
    await Future<void>.delayed(pairing.testHold * 4);

    expect(scripted.garlic, hasLength(sent));
    expect(joiner.outstandingLookupsForTesting, 0);
    expect(joiner.pairingLookupsActive(pairing.chan), isFalse);
    expect(seen, isEmpty);
  });

  test('late updates do not bring it back into a restarted worker', () async {
    final replay = WorkerReplayState()
      ..recordChannelKeys(
        CmdAddChannelKeys(channelId, key, isChannelCreator: true),
      )
      ..forgetChannel(channelId);
    final oh = await derivedRegistration(
      channelId: channelId,
      serverEndpoint: 'node:1',
    );

    replay
      ..apply(OwnOhSetUpdate(channelId: channelId, handles: [oh]))
      ..apply(RatchetStateUpdate(channelId: channelId, stateJson: '{}'))
      ..apply(
        RendezvousStateUpdate(channelId: channelId, mergeStateJson: '[]'),
      );

    expect(replay.replayCommands(), isEmpty);
  });

  test('a restarted worker is told nothing of it', () {
    final replay = WorkerReplayState()
      ..recordChannelKeys(
        CmdAddChannelKeys(channelId, key, isChannelCreator: true),
      )
      ..recordOutboundHandle(
        CmdRestoreOutboundHandle(
          ohId: List.filled(20, 1),
          privateKeyBytes: Uint8List(32),
          expiresAtMs: 1,
          channelId: channelId,
          serverEndpoint: 'node:1',
        ),
      );

    replay.forgetChannel(channelId);

    expect(replay.replayCommands(), isEmpty);
    expect(replay.isForgotten(channelId), isTrue);
    replay.recordChannelKeys(
      CmdAddChannelKeys(channelId, key, isChannelCreator: true),
    );
    expect(replay.isForgotten(channelId), isFalse);
    expect(replay.replayCommands(), hasLength(1));
  });
}
