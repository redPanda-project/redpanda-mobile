import 'package:redpanda_light_client/src/domain/picture_reference.dart';
import 'package:redpanda_light_client/src/domain/sign.dart';

import 'dart:async';

import 'package:redpanda_light_client/src/domain/message_body.dart';

import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:redpanda_light_client/src/client/isolate_client.dart';
import 'package:redpanda_light_client/src/crypto/group_intents.dart';
import 'package:redpanda_light_client/src/client/isolate_protocol.dart';
import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/crypto/oh_keypair.dart';
import 'package:redpanda_light_client/src/diagnostics/rp_diag.dart';
import 'package:redpanda_light_client/src/domain/crypto_state_update.dart';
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

  @override
  String? get batchChannelId => null;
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
      case 'changeGroup':
        return Future<GroupChangeResult>.value(GroupChangeResult.done);
      case 'sendMessage':
        return Future<String>.value('sent-direct');
      case 'sendSign':
        return Future<String>.value('sent-sign');
      case 'sendPicturePiece':
      case 'sendPictureReport':
        return Future<void>.value();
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
      case 'restoreCryptoState':
      case 'connect':
      case 'disconnect':
      case 'addPeer':
      case 'restoreOutboundHandle':
      case 'rotateGroupKey':
      case 'retryPendingRotations':
      case 'removeChannel':
      case 'sendPairing':
      case 'sendGroupHandshake':
      case 'sendGroupInfoUpdate':
        return Future<void>.value();
    }
    return null;
  }
}

final String _pins = '10.0.0.1:1=${'11' * 32},10.0.0.2:2=${'22' * 32}';

/// The real worker command loop around a recording client.
void _recordingWorker(SendPort mainSendPort) {
  runWorker(
    mainSendPort,
    createClient:
        ({
          required selfNodeId,
          required selfKeys,
          List<String> seeds = const [],
          bool protocol24 = false,
          String? testRootJson,
          String seedPins = '',
        }) {
          final client = _RecordingClient()
            ..record('new', const [], {
              'nodeId': selfNodeId,
              'keyPair': selfKeys,
              'seeds': seeds,
              'protocol24': protocol24,
              'testRootJson': testRootJson,
              'seedPins': seedPins,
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

/// A source file without its comments (the test runner has no reflection).
String _source(String path) => File(
  path,
).readAsStringSync().replaceAll(RegExp(r'^\s*//.*$', multiLine: true), '');

/// The names of the fields a class body declares. Every member that is no
/// method, getter or static must be readable as one field, so no spelling of a
/// declaration goes unnoticed.
Set<String> _fields(String body) {
  final member = RegExp(r'^  (?![ @})\]])(.+)$', multiLine: true);
  final method = RegExp(r'^(?!(?:final|late|var) )(?:[^=;]* get |[^=;]*\()');
  final field = RegExp(
    r'^(late final |late |final )?[\w.]+(?:<.*>)?\??\s+(\w+)\s*(;|=)',
  );
  final names = <String>{};
  for (final m in member.allMatches(body)) {
    final line = m.group(1)!;
    if (line.startsWith('static ') || method.hasMatch(line)) continue;
    final f = field.firstMatch(line);
    if (f == null) fail('unreadable field declaration: $line');
    // Computed from other fields, so there is nothing to copy.
    if (f.group(1) == 'late final ' && f.group(3) == '=') continue;
    names.add(f.group(2)!);
  }
  return names;
}

/// The fields of every command class and of the types that are copied field by
/// field on the way into the worker.
Map<String, Set<String>> _declaredFields() {
  const protocol = 'lib/src/client/isolate_protocol.dart';
  final source = _source(protocol);
  final commands = RegExp(
    r'^class (\w+) (?:extends|implements) (?:IsolateCommand|Cmd\w+) \{$(.*?)^\}',
    multiLine: true,
    dotAll: true,
  ).allMatches(source).toList();
  // A class the pattern above cannot read must not go unnoticed.
  expect(
    commands,
    hasLength(
      RegExp(
        r'(?:extends|implements) (?:IsolateCommand\b|Cmd\w+)',
      ).allMatches(source).length,
    ),
  );
  Set<String> fieldsOf(String path, String name) => _fields(
    RegExp(
      '^class $name\\b[^{]*\\{\$(.*?)^\\}',
      multiLine: true,
      dotAll: true,
    ).firstMatch(_source(path))!.group(1)!,
  );
  return {
    for (final c in commands) c.group(1)!: _fields(c.group(2)!),
    'OhDescriptorData': fieldsOf(protocol, 'OhDescriptorData'),
    'OHDescriptor': fieldsOf(
      'lib/src/domain/oh_descriptor.dart',
      'OHDescriptor',
    ),
    'OHRegistration': fieldsOf(
      'lib/src/domain/oh_registration.dart',
      'OHRegistration',
    ),
  };
}

Map<String, Object?> _descriptorFields(OHDescriptor d) => {
  'serverEndpoint': d.serverEndpoint,
  'handleId': d.handleId,
  'authPublicKey': d.authPublicKey,
};

void main() {
  test(
    'every field of every command reaches the client in the worker',
    () async {
      final keys = await KeyPair.generate();
      final nodeId = NodeId.random();
      final client = RedPandaIsolateClient(
        selfNodeId: nodeId,
        selfKeys: keys,
        seeds: const ['10.0.0.1:1', '10.0.0.2:2'],
        protocol24: true,
        testRootJson: '{"root":1}',
        seedPins: _pins,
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

      Future<void> workerStarts() async {
        final created = await next('new');
        check<CmdInit>(
          {
            'nodeId': nodeId,
            'keyPair': _keys(keys),
            'seeds': ['10.0.0.1:1', '10.0.0.2:2'],
            'protocol24': true,
            'testRootJson': '{"root":1}',
            'seedPins': _pins,
          },
          {
            ...created.named,
            'keyPair': _keys(created.named['keyPair'] as KeyPair),
          },
        );
      }

      await workerStarts();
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

      // Optional arguments are sent once with a value and once without. The
      // first request id is 0, the second one tells a fixed id apart.
      for (final messageId in ['id-send', null]) {
        await answers<CmdSendMessage>(
          client.sendMessage(
            'chan-send',
            const MessageBody(text: 'text-send'),
            messageId: messageId,
            sentAtMs: messageId == null ? null : 7,
            onlyMemberIds: messageId == null ? null : {'member'},
          ),
          'sent-direct',
        );
        await reaches<CmdSendMessage>(
          'sendMessage',
          {
            'conversationId': 'chan-send',
            'body': const MessageBody(text: 'text-send'),
            'messageId': messageId,
            'sentAtMs': messageId == null ? null : 7,
            'onlyMemberIds': messageId == null ? null : {'member'},
          },
          ['conversationId', 'body'],
        );
      }

      const sign = Sign(presence: SignPresence.here, ask: true);
      final deadline = DateTime.fromMillisecondsSinceEpoch(12345);
      await answers<CmdSendSign>(
        client.sendSign(
          'chan-sign',
          sign,
          otherMailbox: true,
          deadline: deadline,
        ),
        'sent-sign',
      );
      final signCall = await next('sendSign');
      final sentSign = signCall.positional[1]! as Sign;
      check<CmdSendSign>(
        {
          'conversationId': 'chan-sign',
          'sign': (SignPresence.here, true),
          'otherMailbox': true,
          'deadlineMs': deadline,
        },
        {
          'conversationId': signCall.positional[0],
          'sign': (sentSign.presence, sentSign.ask),
          'otherMailbox': signCall.named['otherMailbox'],
          'deadlineMs': signCall.named['deadline'],
        },
      );

      final piece = Uint8List.fromList([0x07, 1, 2]);
      await answers<CmdSendPicturePiece>(
        client.sendPicturePiece('chan-piece', piece, turn: 3).then((_) => true),
        true,
      );
      final pieceCall = await next('sendPicturePiece');
      check<CmdSendPicturePiece>(
        {'conversationId': 'chan-piece', 'bytes': piece, 'turn': 3},
        {
          'conversationId': pieceCall.positional[0],
          'bytes': pieceCall.positional[1],
          'turn': pieceCall.named['turn'],
        },
      );

      final report = PictureReport([
        PictureStatus(id: Uint8List(16), standing: PictureStanding.complete),
      ]);
      await answers<CmdSendPictureReport>(
        client
            .sendPictureReport(
              'chan-report',
              report,
              turn: 5,
              deadline: deadline,
            )
            .then((_) => true),
        true,
      );
      final reportCall = await next('sendPictureReport');
      final sentReport = reportCall.positional[1]! as PictureReport;
      check<CmdSendPictureReport>(
        {
          'conversationId': 'chan-report',
          'report': PictureStanding.complete,
          'turn': 5,
          'deadlineMs': deadline,
        },
        {
          'conversationId': reportCall.positional[0],
          'report': sentReport.pictures.single.standing,
          'turn': reportCall.named['turn'],
          'deadlineMs': reportCall.named['deadline'],
        },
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

      for (final channelId in ['chan-register', null]) {
        await answers<CmdRegisterOutboundHandle>(
          client
              .registerOutboundHandle(channelId: channelId)
              .then((r) => r.expiresAtMs),
          99,
        );
        await reaches<CmdRegisterOutboundHandle>('registerOutboundHandle', {
          'channelId': channelId,
        });
      }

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
      for (final full in [true, false]) {
        final optional = <String, Object?>{
          'channelSecret': full ? [2] : null,
          'ownDisplayName': full ? 'own name' : null,
          'counterpartOhId': full ? [3] : null,
          'counterpartOhEndpoint': full ? 'counterpart:3' : null,
          'counterpartOhSet': full ? descriptors : null,
          'ratchetState': full ? 'ratchet' : null,
          'sessionTags': full ? {'aa': 4} : null,
          'pendingRgbHex': full ? 'bb' : null,
        };
        client.addChannelKeys(
          'chan-keys',
          [1],
          channelSecret: optional['channelSecret'] as List<int>?,
          ownDisplayName: optional['ownDisplayName'] as String?,
          counterpartOhId: optional['counterpartOhId'] as List<int>?,
          counterpartOhEndpoint: optional['counterpartOhEndpoint'] as String?,
          counterpartOhSet: optional['counterpartOhSet'] as List<OHDescriptor>?,
          isChannelCreator: full,
          ratchetState: optional['ratchetState'] as String?,
          sessionTags: optional['sessionTags'] as Map<String, int>?,
          pendingRgbHex: optional['pendingRgbHex'] as String?,
        );
        await reaches<CmdAddChannelKeys>(
          'addChannelKeys',
          {
            'channelId': 'chan-keys',
            'encryptionKey': [1],
            'isChannelCreator': full,
            ...optional,
          },
          ['channelId', 'encryptionKey'],
        );
      }
      // Equality of OHDescriptor only covers what its `props` list.
      checked['OHDescriptor'] = _descriptorFields(
        descriptors.first,
      ).keys.toSet();
      // OhDescriptorData carries the same values under its own names.
      checked['OhDescriptorData'] = {
        for (final field in checked['OHDescriptor']!)
          const {'serverEndpoint': 'endpoint', 'handleId': 'ohId'}[field] ??
              field,
      };

      await client.ensureOhRedundancy('chan-redundancy');
      await reaches<CmdEnsureOhRedundancy>(
        'ensureOhRedundancy',
        {'channelId': 'chan-redundancy'},
        ['channelId'],
      );

      final ohKeys = await OHKeypair.generate();
      for (final full in [true, false]) {
        await client.restoreOutboundHandle(
          OHRegistration(
            ohId: [21],
            keypair: ohKeys,
            expiresAtMs: 22,
            channelId: full ? 'chan-restore' : null,
            serverEndpoint: full ? 'host-restore:23' : null,
            lastCursor: full ? 24 : null,
          ),
        );
        final restore = await next('restoreOutboundHandle');
        final restored = restore.positional.single as OHRegistration;
        check<CmdRestoreOutboundHandle>(
          {
            'ohId': [21],
            'privateKeyBytes': ohKeys.privateKeyBytes,
            'expiresAtMs': 22,
            'channelId': full ? 'chan-restore' : null,
            'serverEndpoint': full ? 'host-restore:23' : null,
            'lastCursor': full ? 24 : 0,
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
      }

      await client.releaseOutboundHandle(
        OHRegistration(ohId: [25], keypair: ohKeys, expiresAtMs: 26),
      );
      final released = await next('releaseOwnHandle');
      check<CmdReleaseOutboundHandle>(
        {
          'ohId': [25],
        },
        {'ohId': released.positional.single},
      );
      // The command carries the key pair as its private key bytes.
      checked['OHRegistration'] = {
        for (final field in checked['CmdRestoreOutboundHandle']!)
          field == 'privateKeyBytes' ? 'keypair' : field,
      };

      client.setOwnName('own-name');
      await reaches<CmdSetOwnName>(
        'setOwnName',
        {'name': 'own-name'},
        ['name'],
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

      client.restoreCryptoState(
        StoredCryptoState(
          signedPolicy: Uint8List.fromList([41]),
          policyUnreadable: true,
          bundles: [
            StoredBundle(
              fingerprint: Uint8List.fromList([42]),
              seq: 43,
              bundleHash: Uint8List.fromList([44]),
              keepUntil: 45,
              signedBundle: Uint8List.fromList([46]),
            ),
          ],
        ),
      );
      final state =
          (await next('restoreCryptoState')).positional.single
              as StoredCryptoState;
      final bundle = state.bundles.single;
      check<CmdRestoreCryptoState>(
        {
          'state': [
            [41],
            true,
            [42],
            43,
            [44],
            45,
            [46],
          ],
        },
        {
          'state': [
            state.signedPolicy,
            state.policyUnreadable,
            bundle.fingerprint,
            bundle.seq,
            bundle.bundleHash,
            bundle.keepUntil,
            bundle.signedBundle,
          ],
        },
      );

      for (final stored in [true, false]) {
        client.confirmReceived('batch', stored: stored, notStored: {'message'});
        await reaches<CmdReceivedStored>(
          'confirmReceived',
          {
            'batchId': 'batch',
            'stored': stored,
            'notStored': ['message'],
          },
          ['batchId'],
        );
      }

      for (final stored in [true, false]) {
        client.confirmPolicyPersisted(Uint8List.fromList([47]), stored: stored);
        await reaches<CmdPolicyPersisted>(
          'confirmPolicyPersisted',
          {
            'signedPolicy': [47],
            'stored': stored,
          },
          ['signedPolicy'],
        );
      }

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

      client.unregisterGroup(registration.groupId);
      final unregistered = await next('unregisterGroup');
      check<CmdUnregisterGroup>(
        {'groupId': registration.groupId},
        {'groupId': unregistered.positional.single},
      );

      for (final (rotate, deliver) in [
        (client.rotateGroupKey, true),
        (client.rotateGroupKeyDeferred, false),
      ]) {
        for (final label in ['label-rotate', null]) {
          await answers<CmdRotateGroupKey>(
            rotate(
              'group-rotate',
              members: members,
              label: label,
            ).then((_) => true),
            true,
          );
          await reaches<CmdRotateGroupKey>(
            'rotateGroupKey',
            {
              'groupId': 'group-rotate',
              'members': members,
              'label': label,
              'deliver': deliver,
            },
            ['groupId'],
          );
        }
      }

      for (final storedEpoch in [41, null]) {
        await answers<CmdRetryPendingRotations>(
          client
              .retryPendingRotations(
                'group-retry',
                storedEpoch: storedEpoch,
                storedRevision: storedEpoch,
              )
              .then((_) => true),
          true,
        );
        await reaches<CmdRetryPendingRotations>(
          'retryPendingRotations',
          {
            'groupId': 'group-retry',
            'storedEpoch': storedEpoch,
            'storedRevision': storedEpoch,
          },
          ['groupId'],
        );
      }

      const intent = GroupIntent.rename('new name');
      await answers<CmdChangeGroup>(
        client.changeGroup('group-change', intent).then((r) => r.name),
        GroupChangeResult.done.name,
      );
      final changed = await next('changeGroup');
      check<CmdChangeGroup>(
        {'groupId': 'group-change', 'intent': intent.toJson()},
        {
          'groupId': changed.positional.first,
          'intent': (changed.positional.last as GroupIntent).toJson(),
        },
      );

      check<CmdRemoveChannel>(
        {'removalId': true},
        {
          'removalId': await client
              .removeChannel('chan-remove')
              .then((_) => true)
              .timeout(const Duration(seconds: 5)),
        },
      );
      await reaches<CmdRemoveChannel>(
        'removeChannel',
        {'channelId': 'chan-remove'},
        ['channelId'],
      );

      await answers<CmdSendPairing>(
        client
            .sendPairing('chan-pair', commit: [61], nonce: [62])
            .then((_) => true),
        true,
      );
      await reaches<CmdSendPairing>(
        'sendPairing',
        {
          'channelId': 'chan-pair',
          'commit': [61],
          'nonce': [62],
        },
        ['channelId'],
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
      // The respawned worker gets the same identity and seeds.
      await workerStarts();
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
        _declaredFields(),
        reason:
            'a command or a field has no check above (or a check names a field '
            'that no longer exists)',
      );
    },
  );
}
