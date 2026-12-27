/// The policy distribution of one protocol-24 connection, without a
/// connection: what goes out, when, and what closes it.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/policy/policy.dart';
import 'package:redpanda_light_client/src/crypto/proto/proto.dart';
import 'package:redpanda_light_client/src/network/v24/frame_type.dart';
import 'package:redpanda_light_client/src/network/v24/policy_exchange.dart';
import 'package:test/test.dart';

import '../crypto_core/support/policy_fixtures.dart';
import '../helpers/fake_time.dart';

late TestPolicies _signer;
late Map<int, Uint8List> _signed;

typedef _Sent = ({Command24 command, Uint8List body});

/// One connection's exchange over a policy service of its own.
class _Side {
  _Side._(this.time, this.service, this.store);

  final FakeTime time;
  final PolicyService service;
  final MemoryPolicyStore store;
  late final PolicyExchange exchange;
  final List<_Sent> sent = [];
  int penalties = 0;
  int judged = 0;

  /// Instead of the judgement of the service.
  PolicyResult? verdict;

  /// The judgement fails.
  bool fail = false;

  /// While set, a judgement waits for it.
  Completer<void>? hold;

  static Future<_Side> start({
    int own = 1,
    int? ownHello,
    int peerHello = 1,
  }) async {
    final store = MemoryPolicyStore(own == 1 ? null : _signed[own]);
    final service = await PolicyService.create(
      _signer.registry,
      await _signer.root(),
      store,
    );
    final side = _Side._(FakeTime(DateTime(2027)), service, store);
    side.exchange = side._newExchange(ownHello ?? own, peerHello);
    side.exchange.connected();
    return side;
  }

  /// A second connection of the same client.
  _Side another({required int peerHello}) {
    final side = _Side._(time, service, store);
    side.exchange = side._newExchange(1, peerHello);
    side.exchange.connected();
    return side;
  }

  PolicyExchange _newExchange(int ownHello, int peerHello) => PolicyExchange(
    ownHelloEpoch: ownHello,
    peerHelloEpoch: peerHello,
    current: () => service.current,
    judge: (bytes) async {
      judged++;
      await hold?.future;
      if (fail) throw StateError('cannot judge');
      return verdict ?? await service.accept(bytes);
    },
    send: (command, body) =>
        sent.add((command: command, body: Uint8List.fromList(body))),
    penalize: () {
      penalties++;
      exchange.close();
    },
    now: time.clock,
    createTimer: time.create,
  );

  int count(Command24 command) =>
      sent.where((s) => s.command == command).length;

  List<int> get announced => [
    for (final s in sent)
      if (s.command == Command24.policyAnnounce)
        WirePolicyAnnounce.parse(s.body).epoch,
  ];

  Uint8List get lastAnswer => WirePolicyAnswer.parse(
    sent.lastWhere((s) => s.command == Command24.policyAnswer).body,
  ).signedPolicy;

  Future<void> announce(int epoch) async {
    exchange.receive(
      Command24.policyAnnounce,
      WirePolicyAnnounce(epoch).encode(),
    );
    await pumpEventQueue();
  }

  Future<void> answer(List<int> signedPolicy) async {
    exchange.receive(
      Command24.policyAnswer,
      WirePolicyAnswer(signedPolicy).encode(),
    );
    await pumpEventQueue();
  }

  Future<void> request() async {
    exchange.receive(Command24.policyRequest, Uint8List(0));
    await pumpEventQueue();
  }
}

void main() {
  setUpAll(() async {
    _signer = await TestPolicies.create();
    _signed = {
      for (var epoch = 2; epoch <= 6; epoch++)
        epoch: await _signer.signed(epoch),
    };
  });

  group('when the connection stands', () {
    test('with both epochs equal nothing is sent', () async {
      final side = await _Side.start(own: 2, peerHello: 2);
      expect(side.sent, isEmpty);
      await side.time.advance(const Duration(minutes: 5));
      expect(side.sent, isEmpty);
    });

    test('a node ahead is asked, also after an older offer', () async {
      final side = await _Side.start(own: 2, ownHello: 1, peerHello: 3);
      expect(side.count(Command24.policyRequest), 1);
      expect(side.announced, [2]);
    });

    test('a node behind hears the own epoch', () async {
      final side = await _Side.start(own: 3, peerHello: 2);
      expect(side.announced, [3]);
      expect(side.count(Command24.policyRequest), 0);
    });
  });

  group('a change of the own policy', () {
    test('is announced once per epoch, also to who named it', () async {
      final side = await _Side.start();
      await side.announce(2);
      await side.answer(_signed[2]!);
      expect(side.service.current.epoch, 2);
      side.exchange.policyChanged();
      side.exchange.policyChanged();
      expect(side.announced, [2]);
      await side.service.accept(_signed[3]!);
      side.exchange.policyChanged();
      expect(side.announced, [2, 3]);
    });
  });

  group('asking', () {
    test('one request is open however often the node announces', () async {
      final side = await _Side.start();
      for (var epoch = 2; epoch < 1000; epoch++) {
        await side.announce(epoch);
      }
      expect(side.count(Command24.policyRequest), 1);
    });

    test('an epoch that is not above is not asked for', () async {
      final side = await _Side.start(own: 3, peerHello: 3);
      await side.announce(3);
      await side.announce(2);
      await side.announce(-1);
      side.exchange.receive(
        Command24.policyAnnounce,
        Uint8List.fromList([0xff]),
      );
      expect(side.sent, isEmpty);
    });

    test('an answer nobody asked for is skipped', () async {
      final side = await _Side.start();
      await side.answer(_signed[2]!);
      await side.answer([1, 2, 3]);
      expect(side.judged, 0);
      expect(side.penalties, 0);
      expect(side.service.current.epoch, 1);
    });

    test('a second answer while one is judged is skipped', () async {
      final side = await _Side.start(peerHello: 2);
      side.hold = Completer();
      await side.answer(_signed[2]!);
      await side.answer([1]);
      expect(side.judged, 1);
      side.hold!.complete();
      await pumpEventQueue();
      expect(side.service.current.epoch, 2);
      expect(side.penalties, 0);
    });

    test('a request is open for 15 s, then 65 s pass', () async {
      final side = await _Side.start(peerHello: 2);
      await side.time.advance(const Duration(seconds: 79));
      expect(side.count(Command24.policyRequest), 1);
      await side.time.advance(const Duration(seconds: 1));
      expect(side.count(Command24.policyRequest), 2);
    });

    test('an answer just in time is taken, a late one skipped', () async {
      final inTime = await _Side.start(peerHello: 2);
      await inTime.time.advance(const Duration(milliseconds: 14999));
      await inTime.answer(_signed[2]!);
      expect(inTime.service.current.epoch, 2);

      final late = await _Side.start(peerHello: 2);
      await late.time.advance(const Duration(seconds: 15));
      await late.answer(_signed[2]!);
      expect(late.judged, 0);
    });

    test('a judgement that takes long keeps the request open', () async {
      final side = await _Side.start(peerHello: 2);
      side.hold = Completer();
      await side.answer(_signed[2]!);
      await side.time.advance(const Duration(minutes: 3));
      expect(side.count(Command24.policyRequest), 1);
      side.hold!.complete();
      await pumpEventQueue();
      expect(side.service.current.epoch, 2);
    });

    test('what was announced meanwhile is asked for at once', () async {
      final side = await _Side.start(peerHello: 2);
      await side.announce(3);
      await side.answer(_signed[2]!);
      expect(side.count(Command24.policyRequest), 2);
      expect(side.penalties, 0);
    });

    test(
      'an answer that changes nothing pauses, unless more was named',
      () async {
        // as for a stored policy of a higher epoch this build cannot use
        final side = await _Side.start(peerHello: 2);
        side.verdict = const PolicyResult(PolicyDecision.superseded, 2);
        await side.answer(_signed[2]!);
        await side.time.advance(const Duration(seconds: 64));
        expect(side.count(Command24.policyRequest), 1);
        await side.time.advance(const Duration(seconds: 1));
        expect(side.count(Command24.policyRequest), 2);
        await side.announce(3);
        await side.answer(_signed[2]!);
        expect(side.count(Command24.policyRequest), 3);
        expect(side.penalties, 0);
      },
    );

    test('a policy that cannot be stored pauses 65 s', () async {
      final side = await _Side.start(peerHello: 2);
      side.store.failSave = true;
      await side.answer(_signed[2]!);
      expect(side.penalties, 0);
      await side.announce(3);
      await side.time.advance(const Duration(seconds: 64));
      expect(side.count(Command24.policyRequest), 1);
      await side.time.advance(const Duration(seconds: 1));
      expect(side.count(Command24.policyRequest), 2);
    });

    test('a policy of another root pauses without a penalty', () async {
      final side = await _Side.start(peerHello: 2);
      await side.answer(await _signer.signed(2, profile: mainProfile));
      expect(side.penalties, 0);
      await side.time.advance(const Duration(seconds: 64));
      expect(side.count(Command24.policyRequest), 1);
    });
  });

  group('closes the connection', () {
    Future<void> penalized(
      List<int> signedPolicy, {
      int own = 1,
      int peerHello = 4,
    }) async {
      final side = await _Side.start(own: own, peerHello: peerHello);
      await side.answer(signedPolicy);
      expect(side.penalties, 1);
    }

    test('for an older policy than asked for', () => penalized(_signed[3]!));

    test(
      'for one the client has already',
      () => penalized(_signed[2]!, own: 2),
    );

    test('for a policy that is no policy', () => penalized([1, 2, 3]));

    test('for an empty one', () => penalized(const []));

    test(
      'for a wrong signature',
      () => penalized(TestPolicies.withBadSignature(_signed[4]!, ed25519Id)),
    );

    test('not for one superseded by a policy taken meanwhile', () async {
      final side = await _Side.start(peerHello: 3);
      side.hold = Completer();
      await side.answer(_signed[3]!);
      await side.service.accept(_signed[5]!);
      side.hold!.complete();
      await pumpEventQueue();
      expect(side.penalties, 0);
    });
  });

  // Which decisions close the connection, for a policy that states an epoch
  // below the one asked for and for one that states it.
  const penalties = {
    PolicyDecision.applied: (true, false),
    PolicyDecision.same: (true, false),
    PolicyDecision.tooLarge: (false, false),
    PolicyDecision.malformed: (true, true),
    PolicyDecision.belowFloor: (true, false),
    PolicyDecision.wrongRoot: (false, false),
    PolicyDecision.lowerEpoch: (true, false),
    PolicyDecision.superseded: (false, false),
    PolicyDecision.equivocation: (true, false),
    PolicyDecision.signatureShape: (true, true),
    PolicyDecision.badSignature: (true, true),
    PolicyDecision.notStored: (false, false),
  };

  test('every decision has its row', () {
    expect(penalties.keys, PolicyDecision.values);
  });

  for (final MapEntry(key: decision, value: (below, equal))
      in penalties.entries) {
    for (final (epoch, penalized) in [(3, below), (4, equal)]) {
      test('${decision.name} of epoch $epoch when 4 was asked for: '
          '${penalized ? 'closes' : 'stays'}', () async {
        final side = await _Side.start(peerHello: 4);
        side.verdict = PolicyResult(decision, epoch);
        await side.answer(_signed[4]!);
        expect(side.penalties, penalized ? 1 : 0);
      });
    }
  }

  test('a judgement that fails ends the request', () async {
    final side = await _Side.start(peerHello: 2);
    side.fail = true;
    await side.answer(_signed[2]!);
    await side.time.advance(const Duration(seconds: 65));
    expect(side.count(Command24.policyRequest), 2);
    expect(side.penalties, 0);
  });

  test('a lower announcement takes nothing back', () async {
    final side = await _Side.start(peerHello: 3);
    await side.announce(2);
    side.verdict = const PolicyResult(PolicyDecision.notStored, 0);
    await side.answer(_signed[3]!);
    await side.service.accept(_signed[2]!);
    await side.time.advance(const Duration(seconds: 65));
    expect(side.count(Command24.policyRequest), 2);
  });

  group('delivering', () {
    test('only to a node whose hello named less', () async {
      final side = await _Side.start(own: 2, peerHello: 2);
      await side.request();
      expect(side.count(Command24.policyAnswer), 0);
    });

    test(
      'a request per second gets one answer a minute, five in all',
      () async {
        final side = await _Side.start(own: 2);
        for (var second = 0; second < 600; second++) {
          await side.request();
          await side.time.advance(const Duration(seconds: 1));
          expect(
            side.count(Command24.policyAnswer),
            second < 240 ? second ~/ 60 + 1 : 5,
          );
        }
        expect(side.lastAnswer, _signed[2]);
      },
    );

    test('a higher epoch goes out at once, counted anew', () async {
      final side = await _Side.start(own: 2);
      await side.request();
      await side.service.accept(_signed[3]!);
      await side.request();
      expect(side.count(Command24.policyAnswer), 2);
      expect(side.lastAnswer, _signed[3]);
    });
  });

  test('two connections at once take one policy', () async {
    final first = await _Side.start(peerHello: 2);
    final second = first.another(peerHello: 2);
    await second.answer(_signed[2]!);
    await first.answer(_signed[2]!);
    expect(first.service.current.epoch, 2);
    expect(first.penalties + second.penalties, 0);
    expect(first.store.saves, hasLength(1));
  });

  test('a connection closed during the judgement stays silent', () async {
    final side = await _Side.start(peerHello: 3);
    side.hold = Completer();
    await side.answer(_signed[2]!);
    side.exchange.close();
    final sent = side.sent.length;
    side.hold!.complete();
    await pumpEventQueue();
    await side.time.advance(const Duration(minutes: 5));
    expect(side.penalties, 0);
    expect(side.sent, hasLength(sent));
  });
}
