import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:redpanda_light_client/src/client/isolate_client.dart';
import 'package:redpanda_light_client/src/client/isolate_protocol.dart';
import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/crypto/oh_keypair.dart';
import 'package:redpanda_light_client/src/diagnostics/rp_diag.dart';
import 'package:redpanda_light_client/src/domain/channel_doctor_report.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';
import 'package:redpanda_light_client/src/domain/loopback_result.dart';
import 'package:redpanda_light_client/src/domain/oh_descriptor.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:redpanda_light_client/src/domain/rendezvous_state_update.dart';
import 'package:redpanda_light_client/src/domain/state_update.dart';
import 'package:redpanda_light_client/src/garlic/node_scorer.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import 'package:redpanda_light_client/src/models/peer_stats.dart';
import 'package:test/test.dart';

/// One call the client inside the worker received. It travels back to the test
/// over the state channel.
class _Call extends StateUpdate {
  const _Call(this.method, this.positional, [this.named = const {}]);

  final String method;
  final List<Object?> positional;
  final Map<String, Object?> named;
}

/// Stands in for the client inside the worker and reports every call.
class _RecordingClient implements RedPandaLightClient {
  final _updates = StreamController<StateUpdate>();

  void record(
    String method, [
    List<Object?> positional = const [],
    Map<String, Object?> named = const {},
  ]) => _updates.add(_Call(method, positional, named));

  @override
  Stream<StateUpdate> get stateUpdates => _updates.stream;
  @override
  Stream<Never> get connectionStatus => const Stream.empty();
  @override
  Stream<Never> get peerCountStream => const Stream.empty();
  @override
  Stream<Never> get incomingMessages => const Stream.empty();
  @override
  List<PeerStats> getDebugPeerStats() => const [];
  @override
  Set<String> get activePeerAddresses => const {};
  @override
  Set<String> get connectingPeerAddresses => const {};

  static String _name(Symbol symbol) => '$symbol'.split('"')[1];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final method = _name(invocation.memberName);
    final positional = invocation.positionalArguments;
    record(method, positional.toList(), {
      for (final entry in invocation.namedArguments.entries)
        _name(entry.key): entry.value,
    });
    switch (method) {
      case 'ensureOhRedundancy':
        // Two channel ids steer the respawn at the end of the test.
        if (positional.first == 'publish-rendezvous') {
          _updates.add(
            const RendezvousStateUpdate(
              channelId: 'chan-rendezvous',
              mergeStateJson: '[{"pid":"partner"}]',
            ),
          );
        } else if (positional.first == 'exit') {
          Isolate.exit();
        }
        return Future<void>.value();
      case 'sendMessage':
        return Future<String>.value('sent-direct');
      case 'sendGroupMessage':
        return Future<String>.value('sent-group');
      case 'runLoopbackTest':
        return Future<LoopbackResult>.value(
          const LoopbackResult.ok(roundtripMs: 42, hopCount: 2),
        );
      case 'runChannelDoctor':
        return Future<ChannelDoctorReport>.value(
          const ChannelDoctorReport([
            DoctorStage(
              name: 'stage',
              status: DoctorStatus.ok,
              durationMs: 7,
              detail: 'answer',
            ),
          ]),
        );
      case 'registerOutboundHandle':
        return OHKeypair.generate().then(
          (keypair) => OHRegistration(
            ohId: const [9, 9],
            keypair: keypair,
            expiresAtMs: 99,
          ),
        );
      case 'connect':
      case 'disconnect':
      case 'addPeer':
      case 'restoreOutboundHandle':
      case 'rotateGroupKey':
      case 'retryPendingRotations':
      case 'sendGroupHandshake':
      case 'sendGroupInfoUpdate':
        return Future<void>.value();
    }
    return null;
  }
}

/// The real worker command loop around a recording client.
void _recordingWorker(SendPort mainSendPort) {
  runWorker(
    mainSendPort,
    createClient:
        ({
          required selfNodeId,
          required selfKeys,
          List<String> seeds = const [],
        }) {
          final client = _RecordingClient()
            ..record('new', const [], {
              'nodeId': selfNodeId,
              'keyPair': selfKeys,
              'seeds': seeds,
            });
          RpDiag.addListener(
            (enabled) =>
                client.record('diagnostics', const [], {'enabled': enabled}),
          );
          return client;
        },
  );
}

List<Object> _keys(KeyPair keys) => [
  keys.signing.privateKey.bytes,
  keys.encryption.privateKey.bytes,
];

Map<String, Object?> _registrationFields(GroupRegistration r) => {
  'groupId': r.groupId,
  'label': r.label,
  'isAdmin': r.isAdmin,
  'myMemberIdHex': r.myMemberIdHex,
  'mySignSeed': r.mySignSeed,
  'myX25519Priv': r.myX25519Priv,
  'keyEpoch': r.keyEpoch,
  'members': r.members,
  'cryptoStateJson': r.cryptoStateJson,
  'pendingItems': r.pendingItems,
  'pendingRotations': r.pendingRotations,
};

List<Object> _scoreFields(Object? scores) => [
  for (final s in scores as List<NodeScore>)
    [
      s.nodeIdHex,
      s.successCount,
      s.failureCount,
      s.avgLatencyMs,
      s.lastUpdatedMs,
    ],
];

/// The fields of every command class, read from the protocol source (the test
/// runner has no reflection).
Map<String, Set<String>> _declaredCommandFields() {
  final source = File(
    'lib/src/client/isolate_protocol.dart',
  ).readAsStringSync();
  final classes = RegExp(
    r'^class (\w+) extends IsolateCommand \{$(.*?)^\}',
    multiLine: true,
    dotAll: true,
  ).allMatches(source).toList();
  // A class the pattern above cannot read must not go unnoticed.
  expect(
    classes,
    hasLength('extends IsolateCommand'.allMatches(source).length),
  );
  final field = RegExp(
    r'^  (?:late )?final [^=;]*?(\w+)\s*(?:=[^;]*)?;',
    multiLine: true,
  );
  return {
    for (final c in classes)
      c.group(1)!: {for (final f in field.allMatches(c.group(2)!)) f.group(1)!},
  };
}

void main() {
  test(
    'every field of every command reaches the client in the worker',
    () async {
      final keys = await KeyPair.generate();
      final nodeId = NodeId.random();
      final client = RedPandaIsolateClient(
        selfNodeId: nodeId,
        selfKeys: keys,
        seeds: const ['seed-a:1', 'seed-b:2'],
        workerEntryPoint: _recordingWorker,
      );
      addTearDown(client.dispose);
      addTearDown(() => RpDiag.setEnabled(false));

      final calls = <_Call>[];
      client.stateUpdates.listen((update) {
        if (update is _Call) calls.add(update);
      });

      Future<_Call> next(String method) async {
        final waited = Stopwatch()..start();
        while (true) {
          final i = calls.indexWhere((c) => c.method == method);
          if (i >= 0) return calls.removeAt(i);
          if (waited.elapsed > const Duration(seconds: 5)) {
            fail('no $method call reached the client');
          }
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
      }

      // Command class -> the fields that have been compared.
      final checked = <String, Set<String>>{};
      void check<C extends IsolateCommand>(
        Map<String, Object?> sent,
        Map<String, Object?> received,
      ) {
        expect(received, sent, reason: '$C');
        (checked['$C'] ??= {}).addAll(sent.keys);
      }

      /// Compares the arguments of the next [method] call with [sent];
      /// [positional] names the positional ones.
      Future<void> reaches<C extends IsolateCommand>(
        String method,
        Map<String, Object?> sent, [
        List<String> positional = const [],
      ]) async {
        final call = await next(method);
        expect(call.positional, hasLength(positional.length), reason: '$C');
        final arguments = {
          ...Map.fromIterables(positional, call.positional),
          ...call.named,
        };
        // The client has parameters of its own that no command carries.
        check<C>(sent, {
          for (final field in sent.keys) field: arguments[field],
        });
      }

      /// The answer only reaches its caller if the request id came through.
      Future<void> answers<C extends IsolateCommand>(
        Future<Object?> answer,
        Object expected,
      ) async {
        check<C>(
          {'requestId': expected},
          {'requestId': await answer.timeout(const Duration(seconds: 5))},
        );
      }

      final created = await next('new');
      check<CmdInit>(
        {
          'nodeId': nodeId,
          'keyPair': _keys(keys),
          'seeds': ['seed-a:1', 'seed-b:2'],
        },
        {
          ...created.named,
          'keyPair': _keys(created.named['keyPair'] as KeyPair),
        },
      );
      // Drop what the worker-ready path sent on its own.
      await next('completeStateRestore');
      calls.clear();

      client.beginStateRestore();
      await reaches<CmdBeginStateRestore>('beginStateRestore', {});
      client.completeStateRestore();
      await reaches<CmdCompleteStateRestore>('completeStateRestore', {});

      await client.connect();
      await reaches<CmdConnect>('connect', {});
      await client.disconnect();
      await reaches<CmdDisconnect>('disconnect', {});
      await client.addPeer('peer-host:1234');
      await reaches<CmdAddPeer>(
        'addPeer',
        {'address': 'peer-host:1234'},
        ['address'],
      );
      client.onPause();
      await reaches<CmdLifecyclePause>('onPause', {});
      client.onResume();
      await reaches<CmdLifecycleResume>('onResume', {});

      for (final enabled in [true, false]) {
        RpDiag.setEnabled(enabled);
        await reaches<CmdSetDiagnostics>('diagnostics', {'enabled': enabled});
      }

      await answers<CmdSendMessage>(
        client.sendMessage('chan-send', 'text-send', messageId: 'id-send'),
        'sent-direct',
      );
      await reaches<CmdSendMessage>(
        'sendMessage',
        {
          'channelId': 'chan-send',
          'content': 'text-send',
          'messageId': 'id-send',
        },
        ['channelId', 'content'],
      );

      await answers<CmdRunLoopbackTest>(
        client.runLoopbackTest('chan-loop').then((r) => r.roundtripMs),
        42,
      );
      // The client's own `timeout` parameter is no part of the command.
      final loopback = await next('runLoopbackTest');
      check<CmdRunLoopbackTest>(
        {'channelId': 'chan-loop'},
        {'channelId': loopback.positional.single},
      );

      await answers<CmdRunChannelDoctor>(
        client.runChannelDoctor('chan-doc').then((r) => r.stages.single.detail),
        'answer',
      );
      await reaches<CmdRunChannelDoctor>(
        'runChannelDoctor',
        {'channelId': 'chan-doc'},
        ['channelId'],
      );

      await answers<CmdRegisterOutboundHandle>(
        client
            .registerOutboundHandle(channelId: 'chan-register')
            .then((r) => r.expiresAtMs),
        99,
      );
      await reaches<CmdRegisterOutboundHandle>('registerOutboundHandle', {
        'channelId': 'chan-register',
      });

      const descriptors = [
        OHDescriptor(
          serverEndpoint: 'host-a:1',
          handleId: [11],
          authPublicKey: [12],
        ),
        OHDescriptor(
          serverEndpoint: 'host-b:2',
          handleId: [13],
          authPublicKey: [14],
        ),
      ];
      for (final isChannelCreator in [true, false]) {
        client.addChannelKeys(
          'chan-keys',
          [1],
          channelSecret: [2],
          ownDisplayName: 'own name',
          counterpartOhId: [3],
          counterpartOhEndpoint: 'counterpart:3',
          counterpartOhSet: descriptors,
          isChannelCreator: isChannelCreator,
          ratchetState: 'ratchet',
          sessionTags: {'aa': 4},
          pendingRgbHex: 'bb',
        );
        await reaches<CmdAddChannelKeys>(
          'addChannelKeys',
          {
            'channelId': 'chan-keys',
            'encryptionKey': [1],
            'channelSecret': [2],
            'ownDisplayName': 'own name',
            'counterpartOhId': [3],
            'counterpartOhEndpoint': 'counterpart:3',
            'counterpartOhSet': descriptors,
            'isChannelCreator': isChannelCreator,
            'ratchetState': 'ratchet',
            'sessionTags': {'aa': 4},
            'pendingRgbHex': 'bb',
          },
          ['channelId', 'encryptionKey'],
        );
      }

      await client.ensureOhRedundancy('chan-redundancy');
      await reaches<CmdEnsureOhRedundancy>(
        'ensureOhRedundancy',
        {'channelId': 'chan-redundancy'},
        ['channelId'],
      );

      final ohKeys = await OHKeypair.generate();
      await client.restoreOutboundHandle(
        OHRegistration(
          ohId: [21],
          keypair: ohKeys,
          expiresAtMs: 22,
          channelId: 'chan-restore',
          serverEndpoint: 'host-restore:23',
          lastCursor: 24,
        ),
      );
      final restore = await next('restoreOutboundHandle');
      final restored = restore.positional.single as OHRegistration;
      check<CmdRestoreOutboundHandle>(
        {
          'ohId': [21],
          'privateKeyBytes': ohKeys.privateKeyBytes,
          'expiresAtMs': 22,
          'channelId': 'chan-restore',
          'serverEndpoint': 'host-restore:23',
          'lastCursor': 24,
        },
        {
          'ohId': restored.ohId,
          'privateKeyBytes': restored.keypair.privateKeyBytes,
          'expiresAtMs': restored.expiresAtMs,
          'channelId': restored.channelId,
          'serverEndpoint': restored.serverEndpoint,
          'lastCursor': restored.lastCursor,
        },
      );

      client.restoreNodeScores(const [
        NodeScore(
          nodeIdHex: 'ab',
          successCount: 1,
          failureCount: 2,
          avgLatencyMs: 3,
          lastUpdatedMs: 4,
        ),
      ]);
      final scores = await next('restoreNodeScores');
      check<CmdRestoreNodeScores>(
        {
          'scores': [
            ['ab', 1, 2, 3, 4],
          ],
        },
        {'scores': _scoreFields(scores.positional.single)},
      );

      const members = [
        GroupMemberInfo(
          memberIdHex: 'member',
          displayName: 'name',
          ohId: [31],
          ohEndpoint: 'host-member:32',
          x25519PubHex: 'pub',
          role: GroupMemberInfo.roleMember,
        ),
      ];
      const registration = GroupRegistration(
        groupId: 'group-reg',
        label: 'label-reg',
        isAdmin: true,
        myMemberIdHex: 'me',
        mySignSeed: [33],
        myX25519Priv: [34],
        keyEpoch: 35,
        members: members,
        cryptoStateJson: 'state',
        pendingItems: [
          [36],
        ],
        pendingRotations: {
          'member': [37],
        },
      );
      client.registerGroup(registration);
      final registered = await next('registerGroup');
      check<CmdRegisterGroup>(
        {'registration': _registrationFields(registration)},
        {
          'registration': _registrationFields(
            registered.positional.single as GroupRegistration,
          ),
        },
      );

      await answers<CmdSendGroupMessage>(
        client.sendGroupMessage(
          'group-send',
          'text-group',
          messageId: 'id-group',
        ),
        'sent-group',
      );
      await reaches<CmdSendGroupMessage>(
        'sendGroupMessage',
        {
          'groupId': 'group-send',
          'content': 'text-group',
          'messageId': 'id-group',
        },
        ['groupId', 'content'],
      );

      for (final (rotate, deliver) in [
        (client.rotateGroupKey, true),
        (client.rotateGroupKeyDeferred, false),
      ]) {
        await answers<CmdRotateGroupKey>(
          rotate(
            'group-rotate',
            members: members,
            label: 'label-rotate',
          ).then((_) => true),
          true,
        );
        await reaches<CmdRotateGroupKey>(
          'rotateGroupKey',
          {
            'groupId': 'group-rotate',
            'members': members,
            'label': 'label-rotate',
            'deliver': deliver,
          },
          ['groupId'],
        );
      }

      await answers<CmdRetryPendingRotations>(
        client
            .retryPendingRotations('group-retry', storedEpoch: 41)
            .then((_) => true),
        true,
      );
      await reaches<CmdRetryPendingRotations>(
        'retryPendingRotations',
        {'groupId': 'group-retry', 'storedEpoch': 41},
        ['groupId'],
      );

      await answers<CmdSendGroupHandshake>(
        client.sendGroupHandshake('chan-shake', [51]).then((_) => true),
        true,
      );
      await reaches<CmdSendGroupHandshake>(
        'sendGroupHandshake',
        {
          'channelId': 'chan-shake',
          'handshake': [51],
        },
        ['channelId', 'handshake'],
      );

      await answers<CmdSendGroupInfoUpdate>(
        client
            .sendGroupInfoUpdate('group-info', 'label-info')
            .then((_) => true),
        true,
      );
      await reaches<CmdSendGroupInfoUpdate>(
        'sendGroupInfoUpdate',
        {'groupId': 'group-info', 'label': 'label-info'},
        ['groupId', 'label'],
      );

      // No facade method sends a rendezvous restore: a respawned worker gets it.
      final published = client.stateUpdates.of<RendezvousStateUpdate>().first;
      await client.ensureOhRedundancy('publish-rendezvous');
      await published.timeout(const Duration(seconds: 5));
      await client.ensureOhRedundancy('exit');
      await reaches<CmdRestoreRendezvousState>(
        'restoreRendezvousMergeState',
        {
          'channelId': 'chan-rendezvous',
          'mergeStateJson': '[{"pid":"partner"}]',
        },
        ['channelId', 'mergeStateJson'],
      );

      expect(
        checked,
        _declaredCommandFields(),
        reason:
            'a command or a field in isolate_protocol.dart has no check above '
            '(or a check names a field that no longer exists)',
      );
    },
  );
}
