import 'dart:async';
import 'package:redpanda_light_client/src/domain/message_body.dart';
import 'dart:isolate';

import 'package:redpanda_light_client/src/client/isolate_client.dart';
import 'package:redpanda_light_client/src/domain/group_state.dart';
import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/domain/send_exceptions.dart';
import 'package:redpanda_light_client/src/models/peer_stats.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import 'package:test/test.dart';

/// Cannot cross an isolate boundary.
class _PortException implements Exception {
  final port = ReceivePort()..close();

  @override
  String toString() => 'holds a port';
}

/// What the client in the worker throws; the test picks it by the first
/// argument of the call.
Object _thrown(String name) => switch (name) {
  'unknown' => UnknownCounterpartException('chan'),
  'deposit' => DepositException(DepositStatus.badRequest),
  'timeout' => TimeoutException('slow', const Duration(seconds: 3)),
  'state' => StateError('No active peer'),
  'groupSend' => GroupSendException(['aa', 'bb'], 'partly', 'cafe'),
  'noGroup' => GroupNotRegisteredException('group', 'not registered'),
  'tooLarge' => GroupTooLargeException(12),
  'pairing' => PairingSendException('chan', 'no peer', encrypted: true),
  'rateLimit' => RateLimitException(),
  'rejected' => RegistrationRejectedException('INVALID_SIGNATURE'),
  _ => _PortException(),
};

class _ThrowingClient implements RedPandaLightClient {
  @override
  Stream<Never> get stateUpdates => const Stream.empty();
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

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName;
    if (name == #registerOutboundHandle) {
      final channelId = invocation.namedArguments[#channelId] as String;
      return Future<Never>(() => throw _thrown(channelId));
    }
    if (name == #sendMessage ||
        name == #sendPairing ||
        name == #rotateGroupKey) {
      final first = invocation.positionalArguments.first as String;
      return Future<Never>(() => throw _thrown(first));
    }
    if (name == #completeStateRestore || name == #beginStateRestore) {
      return null;
    }
    return Future<void>.value();
  }
}

void _throwingWorker(SendPort mainSendPort) {
  runWorker(
    mainSendPort,
    createClient:
        ({
          required NodeId selfNodeId,
          required selfKeys,
          List<String> seeds = const [],
          bool protocol24 = false,
          String? testRootJson,
          String seedPins = '',
        }) => _ThrowingClient(),
  );
}

/// The type and every field of an error.
List<Object?> _fields(Object e) => [
  e.runtimeType,
  ...switch (e) {
    UnknownCounterpartException() => [e.channelId],
    DepositException() => [e.statusName],
    TimeoutException() => [e.message, e.duration],
    GroupSendException() => [e.failedMemberIds, e.message, e.messageIdHex],
    GroupNotRegisteredException() => [e.groupId, e.message],
    StateError() => [e.message],
    GroupTooLargeException() => [e.memberCount],
    PairingSendException() => [e.channelId, e.message, e.encrypted],
    RateLimitException() => const <Object?>[],
    RegistrationRejectedException() => [e.statusName],
    _ => [e.toString()],
  },
];

void main() {
  late RedPandaIsolateClient client;
  setUp(() {
    client = RedPandaIsolateClient(workerEntryPoint: _throwingWorker);
  });
  tearDown(() => client.dispose());

  final requests = <String, Future<Object?> Function(String name)>{
    'a send': (name) =>
        client.sendMessage(name, const MessageBody(text: 'text')),
    'a group operation': (name) =>
        client.rotateGroupKey(name, members: const []),
    'a pairing message': (name) => client.sendPairing(name),
    'a registration': (name) => client.registerOutboundHandle(channelId: name),
  };
  const thrown = {
    'a send': [
      'unknown',
      'deposit',
      'timeout',
      'state',
      'groupSend',
      'noGroup',
    ],
    'a group operation': [
      'groupSend',
      'noGroup',
      'deposit',
      'tooLarge',
      'unknown',
      'state',
    ],
    'a pairing message': ['pairing', 'timeout'],
    'a registration': ['rateLimit', 'rejected', 'timeout', 'state'],
  };

  test('a send to a group is given longer than one to a chat', () async {
    Future<Duration> limit(String id) async {
      final limits = <Duration>[];
      final send = runZoned(
        () => client.sendMessage(id, const MessageBody(text: 'text')),
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) {
            limits.add(duration);
            return parent.createTimer(zone, duration, callback);
          },
        ),
      );
      await expectLater(send, throwsA(anything));
      return limits.where((d) => d >= const Duration(seconds: 1)).single;
    }

    client.registerGroup(
      const GroupRegistration(
        groupId: 'state',
        label: 'g',
        isAdmin: true,
        myMemberIdHex: 'aa',
        mySignSeed: <int>[],
        myX25519Priv: <int>[],
        keyEpoch: 1,
        members: <GroupMemberInfo>[],
      ),
    );
    expect(await limit('state'), const Duration(seconds: 60));
    expect(await limit('unknown'), const Duration(seconds: 15));
  });

  /// What [request] fails with, well before its own time limit.
  Future<Object> failure(Future<Object?> request) => request
      .then<Object>(
        (_) => fail('the request succeeded'),
        onError: (Object e) => e,
      )
      .timeout(const Duration(seconds: 5));

  for (final MapEntry(key: kind, value: send) in requests.entries) {
    test('$kind fails with what the worker threw', () async {
      for (final name in thrown[kind]!) {
        final error = await failure(send(name));
        expect(_fields(error), _fields(_thrown(name)), reason: name);
      }
    });

    test('$kind ends although its error cannot cross', () async {
      final error = await failure(send('port'));
      expect(error, isA<StateError>());
      expect((error as StateError).message, 'holds a port');
    });
  }
}
