import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/policy/policy.dart';
import 'package:redpanda_light_client/src/crypto/provider/standard_crypto_provider.dart';
import 'package:redpanda_light_client/src/crypto/suite/suite.dart';
import 'package:redpanda_light_client/src/network/v24/frame_reader.dart';
import 'package:redpanda_light_client/src/network/v24/key_schedule.dart';
import 'package:redpanda_light_client/src/network/v24/record_key.dart';
import 'package:test/test.dart';

import '../crypto_core/support/policy_fixtures.dart';

final Matcher _failed = throwsA(isA<RecordException>());

void main() {
  final registry = SuiteRegistry.standard(StandardCryptoProvider());
  final links = <NegotiatedLink>[];

  setUpAll(() async {
    final policies = await TestPolicies.create();
    final service = await PolicyService.create(
      policies.registry,
      await policies.root(),
      MemoryPolicyStore(),
    );
    final negotiator = LinkNegotiator(registry, service.current);
    links.addAll([for (final n in negotiator.offer()) negotiator.select(n)!]);
    expect(links, hasLength(2));
  });

  Future<KeySchedule> schedule(NegotiatedLink link) =>
      KeySchedule.derive(link, Uint8List(32), Uint8List(64));

  /// A sealing and an opening side of the same key.
  Future<(RecordKey, RecordKey)> pair(NegotiatedLink link) async => (
    (await schedule(link)).clientHandshake,
    (await schedule(link)).clientHandshake,
  );

  /// Opens a sealed frame.
  Future<Uint8List> open(RecordKey key, Uint8List frame) =>
      key.open(frame[0], frame.sublist(frameHeaderLength));

  test('counts from 0 in both suites, also when calls overlap', () async {
    for (final link in links) {
      final (sealer, opener) = await pair(link);
      final frames = await Future.wait([
        for (var i = 0; i < 3; i++) sealer.seal(5, [i]),
      ]);
      expect(sealer.counter, 3);
      final opened = await Future.wait([
        for (final frame in frames) open(opener, frame),
      ]);
      expect(opened, [
        [0],
        [1],
        [2],
      ]);
    }
  });

  test('the keys of one handshake are all different', () async {
    final keys = await schedule(links.first);
    final traffic = await keys.traffic(Uint8List(64));
    final all = [
      keys.serverHandshake,
      keys.clientHandshake,
      traffic.server,
      traffic.client,
    ];
    expect({for (final k in all) '${k.key}'}, hasLength(4));
    expect({for (final k in all) '${k.iv}'}, hasLength(4));
    for (final other in all.skip(1)) {
      final frame = await all.first.seal(5, const []);
      other.counter = all.first.counter - 1;
      await expectLater(open(other, frame), _failed);
    }
  });

  test(
    'uses the counters up to 2^32-2 and fails instead of the next',
    () async {
      final (sealer, opener) = await pair(links.first);
      sealer.counter = opener.counter = RecordKey.counterLimit - 1;
      final last = await sealer.seal(5, [1]);
      expect(await open(opener, last), [1]);
      await expectLater(sealer.seal(5, [2]), _failed);
      await expectLater(open(opener, last), _failed);
      expect(sealer.key, everyElement(0));
    },
  );

  test('a wrong tag or a changed header ends the key', () async {
    for (final change in <void Function(Uint8List)>[
      (frame) => frame[frame.length - 1] ^= 1,
      (frame) => frame[0] = 6,
      (frame) => frame[frameHeaderLength] ^= 1,
    ]) {
      final (sealer, opener) = await pair(links.first);
      final frame = await sealer.seal(5, [1, 2, 3]);
      final good = Uint8List.fromList(frame);
      change(frame);
      await expectLater(open(opener, frame), _failed);
      expect(opener.key, everyElement(0));
      expect(opener.iv, everyElement(0));
      await expectLater(open(opener, good), _failed);
    }
    // a length other than the one sealed under
    final (sealer, opener) = await pair(links.first);
    final frame = await sealer.seal(5, [1, 2, 3]);
    await expectLater(
      opener.open(5, frame.sublist(frameHeaderLength, frame.length - 1)),
      _failed,
    );
    // shorter than a tag
    await expectLater((await pair(links.first)).$2.open(5, [1]), _failed);
  });

  test('after erase every use throws, also one already under way', () async {
    final (sealer, opener) = await pair(links.first);
    final frame = await sealer.seal(5, const []);
    final underWay = sealer.seal(5, const []);
    sealer.erase();
    opener.erase();
    await expectLater(underWay, _failed);
    await expectLater(sealer.seal(5, const []), _failed);
    await expectLater(open(opener, frame), _failed);
  });

  test('an erased schedule gives no MAC and no key', () async {
    final keys = await schedule(links.first);
    final underWay = keys.clientFinished(Uint8List(64));
    final traffic = keys.traffic(Uint8List(64));
    keys.erase();
    await expectLater(underWay, throwsStateError);
    await expectLater(traffic, throwsStateError);
    await expectLater(keys.serverFinished(Uint8List(64)), throwsStateError);
    expect(keys.master, everyElement(0));
    expect(keys.serverFinishedKey, everyElement(0));
  });

  test(
    'derives the traffic keys once, from values of the right length',
    () async {
      final keys = await schedule(links.first);
      await keys.traffic(Uint8List(64));
      await expectLater(keys.traffic(Uint8List(64)), throwsStateError);
      await expectLater(
        keys.clientFinished(Uint8List(32)),
        throwsArgumentError,
      );
      await expectLater(
        KeySchedule.derive(links.first, Uint8List(31), Uint8List(64)),
        throwsArgumentError,
      );
      await expectLater(
        KeySchedule.derive(links.first, Uint8List(32), Uint8List(32)),
        throwsArgumentError,
      );
    },
  );
}
