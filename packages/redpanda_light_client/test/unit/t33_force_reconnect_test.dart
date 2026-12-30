import 'dart:async';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart' as fixnum;
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/client/redpanda_light_client.dart';
import 'package:redpanda_light_client/src/crypto/oh_keypair.dart';
import 'package:redpanda_light_client/src/domain/oh_registration.dart';
import 'package:redpanda_light_client/src/generated/outbound.pb.dart';
import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:redpanda_light_client/src/models/node_id.dart';
import 'package:redpanda_light_client/src/network/active_peer.dart';

import '../helpers/scripted_socket.dart';

/// Answers registrations, subscribes and, unless told otherwise, fetches.
class _AnsweringSocket extends ScriptedSocket {
  _AnsweringSocket({required this.answersFetch}) : super(acksSubscribe: true);

  /// Whether fetch requests (152) are answered — false simulates the
  /// half-open connection: writes succeed, the node never responds.
  bool answersFetch;

  bool destroyed = false;

  @override
  void onFrame(int command, Uint8List payload) {
    if (command == 150) {
      replyCommand(
        151,
        (RegisterOhResponse()
              ..status = Status.OK
              ..expiresAtMs = fixnum.Int64(
                DateTime.now()
                    .add(const Duration(days: 7))
                    .millisecondsSinceEpoch,
              ))
            .writeToBuffer(),
      );
    } else if (command == 152 && answersFetch) {
      replyCommand(153, (FetchResponse()..status = Status.OK).writeToBuffer());
    } else {
      super.onFrame(command, payload);
    }
  }

  @override
  void destroy() {
    destroyed = true;
    super.destroy();
  }
}

const liveEndpoint = 'scripted:1';

Future<void> pumpUntil(
  bool Function() predicate, {
  Duration timeout = const Duration(seconds: 10),
  String? reason,
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!predicate()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('pumpUntil timed out${reason != null ? ': $reason' : ''}');
    }
    await Future.delayed(const Duration(milliseconds: 10));
  }
}

/// Runs [body] with every timer of a second or more put off for an hour. The
/// periodic checks then never redial, so a new connection can only be the
/// redial at once. Not measured in time, which depends on the machine.
Future<void> withoutLongTimers(Future<void> Function() body) {
  Duration putOff(Duration d) =>
      d < const Duration(seconds: 1) ? d : const Duration(hours: 1);
  return runZoned(
    body,
    zoneSpecification: ZoneSpecification(
      createTimer: (self, parent, zone, duration, f) =>
          parent.createTimer(zone, putOff(duration), f),
      createPeriodicTimer: (self, parent, zone, period, f) =>
          parent.createPeriodicTimer(zone, putOff(period), f),
    ),
  );
}

Future<OHRegistration> hostRegistration() async {
  return OHRegistration(
    ohId: List.generate(20, (i) => i),
    keypair: await OHKeypair.generate(),
    expiresAtMs: DateTime.now()
        .add(const Duration(days: 7))
        .millisecondsSinceEpoch,
    channelId: 'chan',
    serverEndpoint: liveEndpoint,
  );
}

/// T33 force-reconnect unit tests: a fetch that times out drops the
/// connection (half-open socket, or an answer still to come on it) and
/// redials at once.
///
/// A scripted in-memory Socket plays the node; `answersFetch` controls
/// whether a fetch (152) gets its response (153) or times out. The exchange
/// stays plaintext because the encryption handshake is never completed —
/// command framing is identical.
void main() {
  // Plaintext scripted-socket suite: the key exchange never completes, so
  // let commands flow right after the magic (T156 test seam).
  setUpAll(() => ActivePeer.plaintextTransportForTesting = true);
  tearDownAll(() => ActivePeer.plaintextTransportForTesting = false);

  late List<_AnsweringSocket> sockets;
  late RedPandaLightClient client;

  /// Added to the client's monotonic clock.
  var elapsedOffset = Duration.zero;

  /// Client whose socket factory hands out a FRESH scripted socket per dial
  /// (a reconnect must get a new connection, like a real redial would).
  Future<void> connectClient({required bool answersFetch}) async {
    sockets = [];
    final keys = await KeyPair.generate();
    final watch = Stopwatch()..start();
    client = RedPandaLightClient(
      selfNodeId: NodeId.fromPublicKey(keys),
      selfKeys: keys,
      seeds: [liveEndpoint],
      fetchResponseTimeout: const Duration(milliseconds: 300),
      elapsed: () => watch.elapsed + elapsedOffset,
      // No real name lookup: it may take up to two seconds per dial.
      lookup: (_) async => const [],
      socketFactory: (h, p) async {
        final socket = _AnsweringSocket(answersFetch: answersFetch);
        sockets.add(socket);
        return socket;
      },
    );
    await client.connect();
    await pumpUntil(
      () => client.activePeerAddresses.isNotEmpty,
      reason: 'peer never became handshake-verified',
    );
  }

  Future<OHRegistration> restored() async {
    addTearDown(() => client.disconnect());
    final oh = await hostRegistration();
    await client.restoreOutboundHandle(oh);
    return oh;
  }

  /// Waits for a connection beyond the [before] ones. There can be more than
  /// one: the client fetches again by itself, which times out as well.
  Future<void> redialed({required int before}) async {
    await pumpUntil(() => sockets.length > before, reason: 'no redial');
    await pumpUntil(
      () => client.activePeerAddresses.isNotEmpty,
      reason: 'redialed connection never became handshake-verified',
    );
  }

  test(
    'a fetch timeout drops the connection and redials at once',
    () => withoutLongTimers(() async {
      await connectClient(answersFetch: false);
      final oh = await restored();

      expect(await client.fetchMessages(oh), isEmpty);
      expect(sockets.first.destroyed, isTrue);
      await redialed(before: 1);
    }),
  );

  test(
    'further timeouts redial at once as well',
    () => withoutLongTimers(() async {
      await connectClient(answersFetch: false);
      final oh = await restored();

      for (var round = 0; round < 3; round++) {
        // Past any pause after unanswered fetches.
        elapsedOffset += const Duration(hours: 1);
        final before = sockets.length;
        await client.fetchMessages(oh);
        await redialed(before: before);
      }
    }),
  );
}
