import 'dart:typed_data';

import 'package:fixnum/fixnum.dart' as fixnum;
import 'package:hex/hex.dart';
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/isolate_protocol.dart';
import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/client/worker_replay_state.dart';
import 'package:redpanda_light_client/src/crypto/channel_message.dart';
import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/ratchet.dart';
import 'package:redpanda_light_client/src/domain/garlic_session_update.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';
import 'package:redpanda_light_client/src/generated/outbound.pb.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';

import '../helpers/derived_registration.dart';
import '../helpers/scripted_node.dart';
import '../helpers/wait_for.dart';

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
      client.sendMessage(channelId, 'late'),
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
    client.addChannelKeys(
      channelId,
      key,
      isChannelCreator: true,
      sessionTags: {'aa' * 16: DateTime.now().millisecondsSinceEpoch},
    );
    await client.removeChannel(channelId);
    final other = List<int>.filled(32, 9);

    client.addChannelKeys(channelId, other, isChannelCreator: false);

    expect(client.channelEncryptionKeyOf(channelId), other);
    await client.registerOutboundHandle(channelId: channelId);
    expect(client.registeredOutboundHandles, hasLength(1));
    expect(states.whereType<GarlicSessionUpdate>(), isEmpty);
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
