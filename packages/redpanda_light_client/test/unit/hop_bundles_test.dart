/// Which key bundles of possible hops are asked for and taken, with fake
/// connections, fake signatures and a manual clock.
library;

import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/identity/identity.dart';
import 'package:redpanda_light_client/src/crypto/proto/proto.dart';
import 'package:redpanda_light_client/src/crypto/provider/standard_crypto_provider.dart';
import 'package:redpanda_light_client/src/crypto/suite/suite.dart';
import 'package:redpanda_light_client/src/generated/crypto.pb.dart';
import 'package:redpanda_light_client/src/network/v24/hop_bundles.dart';
import 'package:test/test.dart';

import '../crypto_core/support/counting_provider.dart';
import '../crypto_core/support/fake_algorithms.dart';
import '../helpers/fake_time.dart';

const _now = 1800000000;
const _day = 86400;

/// The connected nodes are identities 1 and 2; hinted ones start at 100.
class _World {
  _World({this.dailyLimit = 256}) {
    final fakes = <AlgId, FakeSigner>{};
    registry = SuiteRegistry.standard(
      CountingProvider(
        StandardCryptoProvider(),
        fake: (id) {
          final fake = fakes.putIfAbsent(id, () => FakeSigner(id));
          return (fake, fake);
        },
      ),
    );
    verifier = BundleVerifier(
      registry: registry,
      unixSeconds: unix,
      acceptsSigSet: (_) => accepted,
    );
    hops = HopBundles<String>(
      bundles: verifier,
      unixSeconds: unix,
      elapsed: () => time.now.difference(start),
      createTimer: (wait, callback) => time.create(wait, () {
        if (wait != HopBundles.answerDeadline) wakeups++;
        callback();
      }),
      dailyLimit: dailyLimit,
      isOwn: (fingerprint) => fingerprint == print(_own),
      usable: (_) => true,
      send: (connection, body) => sent.add((
        connection: connection,
        fingerprint: Fingerprint(
          Uint8List.fromList(KeyBundleRequest.fromBuffer(body).fingerprint),
        ),
      )),
    );
  }

  final int dailyLimit;
  final DateTime start = DateTime.fromMillisecondsSinceEpoch(_now * 1000);
  late final FakeTime time = FakeTime(start);
  late final SuiteRegistry registry;
  late final BundleVerifier verifier;
  late final HopBundles<String> hops;
  bool accepted = true;

  /// How often the step timer has fired.
  int wakeups = 0;
  final List<({String connection, Fingerprint fingerprint})> sent = [];

  int unix() => time.now.millisecondsSinceEpoch ~/ 1000;

  Uint8List _key(int identity, int alg) => Uint8List(32)
    ..[0] = identity
    ..[1] = identity >> 8
    ..[2] = alg & 0xff;

  Uint8List _tlv(int identity) => Uint8List.fromList([
    for (final id in registry.anchorSet('anchor-node-v1').algIds) ...[
      ...id.toBytes(),
      0,
      32,
      ..._key(identity, algIdValue(id)),
    ],
  ]);

  Fingerprint print(int identity) =>
      IdentityAnchor.decode(registry, _tlv(identity)).fingerprint;

  Future<Uint8List> bundle(
    int identity, {
    int seq = 5,
    int notAfter = _now + 20 * _day,
    int? signer,
  }) async {
    var nonce = Uint8List(8);
    for (
      var i = 0;
      !ProofOfWork.satisfies(registry, print(identity), nonce);
      i++
    ) {
      nonce = Uint8List(8)..buffer.asByteData().setUint64(0, i);
    }
    final bytes = WireKeyBundle(
      identityTlv: _tlv(identity),
      powNonce: nonce,
      seq: seq,
      notAfter: notAfter,
      sigKeys: [
        for (final id in [0x0201, 0x0203]) WireTypedKey(id, _key(identity, id)),
      ],
      kemKeys: const [],
      suites: const [0x0201],
    ).encode();
    final set = registry.anchorSet('anchor-node-v1');
    final block = await set.sign(
      {
        for (final id in set.algIds)
          id: PrivateKey(id, _key(signer ?? identity, algIdValue(id))),
      },
      latin1Bytes(SignedBundle.signatureContext),
      bytes,
    );
    return WireSignedKeyBundle(
      bundle: bytes,
      anchorSigs: wireSignatures(block),
    ).encode();
  }

  /// A connection whose node's bundle the handshake has cached already.
  Future<void> connect(
    String name,
    int identity, {
    int notAfter = _now + 20 * _day,
  }) async {
    await verifier.verify(await bundle(identity, notAfter: notAfter));
    hops.connected(name, print(identity));
  }

  void hint(String connection, Iterable<int> identities, {int seq = 5}) =>
      hops.hinted(connection, [
        for (final i in identities) (fingerprint: print(i), seq: seq),
      ]);

  Future<void> step([Duration wait = HopBundles.spacing]) => time.advance(wait);

  Future<void> answer(
    String connection,
    int identity, [
    List<int> signed = const [],
  ]) => hops.answer(
    connection,
    KeyBundleAnswer(
      fingerprint: print(identity).bytes,
      signedKeyBundle: signed,
    ).writeToBuffer(),
  );
}

const _own = 99;

void main() {
  late _World w;
  setUp(() => w = _World());
  tearDown(() => w.hops.close());

  Iterable<Fingerprint> asked() => w.sent.map((s) => s.fingerprint);

  test('a hinted bundle is asked for, verified and kept', () async {
    await w.connect('a', 1);
    w.hint('a', [_own, 100]);
    expect(w.sent, isEmpty, reason: 'not from within the call');
    await w.step();
    expect(asked(), [w.print(100)]);
    await w.answer('a', 100, await w.bundle(100));
    expect(w.hops.view.keys, {w.print(1), w.print(100)});
    await w.step(const Duration(hours: 2));
    expect(w.sent, hasLength(1));
  });

  test('hints are bounded and no node pushes out another', () async {
    await w.connect('a', 1);
    await w.connect('b', 2);
    w.hint('b', [100]);
    for (var i = 0; i < 3; i++) {
      w.hint('a', [for (var j = 0; j < 200; j++) 1000 + 200 * i + j]);
    }
    expect(w.hops.hintCount, HopBundles.maxHintsPerNode + 1);
    await w.step();
    await w.step();
    expect(asked(), contains(w.print(100)));
  });

  test('one request is open on a connection, spaced over time', () async {
    await w.connect('a', 1);
    w.hint('a', [100, 101]);
    await w.step(const Duration(seconds: 5));
    expect(w.sent, hasLength(1));
    await w.connect('b', 2);
    await w.step();
    expect(asked(), [w.print(100), w.print(101)]);
    expect(w.sent.last.connection, 'b');
  });

  test('only the open request of its connection is answered', () async {
    await w.connect('a', 1);
    await w.connect('b', 2);
    w.hint('a', [100]);
    await w.answer('a', 100, await w.bundle(100));
    await w.step();
    final connection = w.sent.single.connection;
    final other = connection == 'a' ? 'b' : 'a';
    await w.answer(other, 100, await w.bundle(100));
    await w.answer(connection, 101, await w.bundle(101));
    // another identity's bundle under the asked fingerprint
    expect(w.hops.view, hasLength(2));
    await w.answer(connection, 100, await w.bundle(101));
    expect(w.hops.view, hasLength(2));
  });

  for (final (name, signed) in <(String, Future<List<int>> Function(_World))>[
    ('an empty', (w) async => const []),
    ('a corrupt', (w) async => const [1, 2, 3]),
    ('a wrongly signed', (w) => w.bundle(100, signer: 7)),
    ('an expiring', (w) => w.bundle(100, notAfter: _now + 3600)),
    ('no', (w) async => const [0]),
  ]) {
    test('after $name answer the pause grows, another one is asked', () async {
      await w.connect('a', 1);
      await w.connect('b', 2);
      w.hint('a', [100]);
      await w.step();
      Future<void> reply() async {
        if (name == 'no') {
          await w.step(HopBundles.answerDeadline);
          // too late
          await w.answer(w.sent.last.connection, 100, await w.bundle(100));
          expect(w.hops.view, hasLength(2));
        } else {
          await w.answer(w.sent.last.connection, 100, await signed(w));
        }
      }

      /// The seconds until the next request.
      Future<int> next() async {
        final before = w.sent.length;
        var seconds = 0;
        while (w.sent.length == before && seconds < 600) {
          await w.step();
          seconds++;
        }
        return seconds;
      }

      await reply();
      expect(await next(), inInclusiveRange(50, 130));
      expect(w.sent[1].connection, isNot(w.sent[0].connection));
      await reply();
      // twice as long now
      expect(await next(), inInclusiveRange(110, 190));
    });
  }

  test('a request without any answer is given up', () async {
    await w.connect('a', 1);
    w.hint('a', [100, 101]);
    await w.step();
    await w.step(HopBundles.answerDeadline + HopBundles.spacing);
    expect(asked(), [w.print(100), w.print(101)]);
  });

  test('an answer is late even before the timer has run', () async {
    await w.connect('a', 1);
    w.hint('a', [100]);
    await w.step();
    w.time.now = w.time.now.add(HopBundles.answerDeadline);
    await w.answer('a', 100, await w.bundle(100));
    expect(w.hops.view, hasLength(1));
  });

  test('each connection is asked, the one that named it first', () async {
    await w.connect('a', 1);
    await w.connect('b', 2);
    await w.connect('c', 3);
    w.hint('c', [100]);
    await w.step();
    for (var i = 0; i < 2; i++) {
      await w.answer(w.sent.last.connection, 100);
      await w.step(const Duration(minutes: 5));
    }
    expect(w.sent.map((s) => s.connection), ['c', 'a', 'b', 'c']);
  });

  test('a connected node is asked for its own bundle', () async {
    await w.connect('a', 1);
    await w.connect('b', 2, notAfter: _now + _day + 3600);
    w.hint('a', [2]);
    await w.step(const Duration(hours: 1, minutes: 2));
    expect(
      w.sent.firstWhere((s) => s.fingerprint == w.print(2)).connection,
      'b',
    );
  });

  test('a newer seq is asked of the node that named it', () async {
    await w.connect('a', 1);
    await w.connect('b', 2);
    await w.verifier.verify(await w.bundle(100));
    w.hint('a', [100]);
    w.hint('b', [100], seq: 9);
    await w.step();
    expect(w.sent.single.connection, 'b');
  });

  test('a silent node leaves a newer seq to the next one', () async {
    await w.connect('a', 1);
    await w.connect('b', 2);
    await w.verifier.verify(await w.bundle(100));
    w.hint('a', [100], seq: 9);
    w.hint('b', [100], seq: 9);
    await w.step();
    await w.step(HopBundles.answerDeadline);
    // named again by the silent one: the other is still asked first
    w.hint('a', [100], seq: 9);
    await w.step();
    expect(w.sent.map((s) => s.connection), ['a', 'b']);
  });

  test('a list during verification keeps a correct answer', () async {
    await w.connect('a', 1);
    await w.verifier.verify(await w.bundle(100));
    w.hint('a', [100], seq: 6);
    await w.step();
    final answered = w.answer('a', 100, await w.bundle(100, seq: 6));
    w.hint('a', [100], seq: 7);
    await answered;
    await w.step();
    expect(w.sent, hasLength(2), reason: 'the seq of the new list');
  });

  test('nothing missing is asked for from the upper bound on', () async {
    await w.connect('a', 1);
    await w.connect('b', 2);
    const bound = HopBundles.target + HopBundles.nodeShare;
    final names = [for (var i = 100; i < 100 + bound - 2; i++) i];
    for (final i in names) {
      await w.verifier.verify(await w.bundle(i));
    }
    w.hint('a', names);
    w.hint('b', [300]);
    await w.step(const Duration(hours: 1));
    expect(w.sent, isEmpty);
  });

  for (final (name, signed) in <(String, Future<List<int>> Function(_World))>[
    ('an empty', (w) async => const []),
    ('the held', (w) => w.bundle(100)),
    ('an older', (w) => w.bundle(100, seq: 4)),
  ]) {
    test('$name answer drops the named seq without a pause', () async {
      await w.connect('a', 1);
      for (var i = 100; i < 105; i++) {
        await w.verifier.verify(await w.bundle(i));
      }
      w.hint('a', [for (var i = 100; i < 105; i++) i], seq: 9);
      for (var i = 0; i < 3; i++) {
        await w.step();
        final id = 100 + i;
        await w.answer('a', id, id == 100 ? await signed(w) : const []);
      }
      await w.step(const Duration(hours: 3));
      expect(w.sent, hasLength(3), reason: 'no further hint is followed');
      await w.connect('b', 2);
      w.hint('b', [100], seq: 9);
      await w.step();
      expect(w.sent.last.connection, 'b', reason: 'no pause is left');
    });
  }

  test('a seq hint ends with the connection of its sender', () async {
    await w.connect('a', 1);
    await w.connect('b', 2);
    await w.verifier.verify(await w.bundle(100));
    w.hint('a', [100], seq: 9);
    w.hops.closed('a');
    w.hops.connected('a', w.print(1));
    await w.step(const Duration(hours: 1));
    expect(w.sent, isEmpty);
  });

  test('an older bundle for a newer seq sets no pause', () async {
    await w.connect('a', 1);
    await w.connect('b', 2);
    await w.verifier.verify(await w.bundle(100));
    w.hint('a', [100], seq: 9);
    await w.step();
    await w.answer('a', 100, await w.bundle(100, seq: 4));
    w.hint('b', [100], seq: 9);
    await w.step();
    expect(w.sent.map((s) => s.connection), ['a', 'b']);
  });

  test('requests for a newer seq have a daily share of their own', () async {
    await w.connect('a', 1);
    const count = HopBundles.maxSeqRequests + 4;
    for (var i = 0; i < count; i++) {
      await w.verifier.verify(await w.bundle(100 + i));
    }
    w.hint('a', [for (var i = 0; i < count; i++) 100 + i], seq: 6);
    for (var i = 0; i < count; i++) {
      await w.step();
      if (w.sent.length > i) {
        await w.answer('a', 100 + i, await w.bundle(100 + i, seq: 6));
      }
    }
    expect(w.sent, hasLength(HopBundles.maxSeqRequests));
    w.hint('a', [200]);
    await w.step(const Duration(minutes: 1));
    expect(asked().last, w.print(200));
  });

  test('a second node gets its share of the target', () async {
    await w.connect('a', 1);
    w.hint('a', [for (var i = 100; i < 200; i++) i]);
    Future<void> serve(int steps) async {
      var n = w.sent.length;
      for (var s = 0; s < steps; s++) {
        await w.step();
        while (n < w.sent.length) {
          final r = w.sent[n++];
          final id = [
            for (var i = 100; i < 320; i++) i,
          ].firstWhere((i) => w.print(i) == r.fingerprint);
          await w.answer(r.connection, id, await w.bundle(id));
        }
      }
    }

    await serve(60);
    final first = w.sent.length;
    await w.connect('b', 2);
    w.hint('b', [for (var i = 300; i < 320; i++) i]);
    await serve(120);
    // half of the target is left, less the two connected nodes
    expect(w.sent.length - first, HopBundles.target - HopBundles.nodeShare - 2);
  });

  test('no request after three bad signatures, for a day', () async {
    await w.connect('a', 1);
    w.hint('a', [100, 101, 102, 103]);
    for (var i = 100; i < 103; i++) {
      await w.step();
      await w.answer('a', i, await w.bundle(i, signer: 7));
    }
    await w.step(const Duration(hours: 23));
    expect(w.sent, hasLength(3));
    await w.step(const Duration(hours: 2));
    expect(w.sent.length, greaterThan(3));
  });

  test('the hints of eight nodes are kept', () async {
    for (var n = 1; n <= 9; n++) {
      await w.connect('$n', n);
      w.hint('$n', [100 + n]);
    }
    expect(w.hops.hintCount, HopBundles.maxHintingNodes);
  });

  test('a higher hinted seq is fetched', () async {
    await w.connect('a', 1);
    await w.verifier.verify(await w.bundle(100));
    w.hint('a', [100]);
    await w.step();
    expect(w.sent, isEmpty);
    w.hint('a', [100], seq: 6);
    await w.step(const Duration(minutes: 1));
    expect(asked(), [w.print(100)]);
  });

  test('a bundle about to expire is fetched again', () async {
    await w.connect('a', 1);
    await w.verifier.verify(await w.bundle(100, notAfter: _now + _day + 3600));
    w.hint('a', [100]);
    await w.step();
    expect(w.sent, isEmpty);
    await w.step(const Duration(hours: 1, minutes: 1));
    expect(asked().first, w.print(100));
  });

  test('a daily limit per connection, empty answers not counted', () async {
    w = _World(dailyLimit: 1);
    await w.connect('a', 1);
    w.hint('a', [100, 101, 102]);
    await w.step();
    await w.answer('a', 100);
    await w.step();
    await w.answer('a', 101, await w.bundle(101));
    await w.step(const Duration(hours: 23));
    expect(w.sent, hasLength(2));
    await w.step(const Duration(hours: 2));
    expect(w.sent, hasLength(3));
  });

  test('no missing bundle is asked for at the target', () async {
    await w.connect('a', 1);
    for (var i = 1; i < HopBundles.target; i++) {
      await w.verifier.verify(
        await w.bundle(100 + i, notAfter: _now + _day + 3 * 3600),
      );
    }
    w.hint('a', [200]);
    await w.step(const Duration(hours: 1));
    expect(w.sent, isEmpty);
    // those expire, and the fetching goes on
    await w.step(const Duration(hours: 2, minutes: 1));
    expect(asked(), contains(w.print(200)));
  });

  test('a connection that closes leaves its request to another', () async {
    await w.connect('a', 1);
    w.hint('a', [100]);
    await w.step();
    await w.connect('b', 2);
    w.hops.closed('a');
    await w.step();
    expect(w.sent.map((s) => s.connection), ['a', 'b']);
    w.hops.closed('b');
    expect(w.time.pending, isEmpty);
  });

  group('the sleep between requests', () {
    const second = Duration(seconds: 1);

    test('a quiet day wakes about once an hour', () async {
      await w.connect('a', 1);
      await w.connect('b', 2);
      w.hint('a', [2]);
      await w.step(const Duration(days: 1));
      expect(w.sent, isEmpty);
      expect(w.wakeups, lessThanOrEqualTo(26));
    });

    test('ends with a pause', () async {
      await w.connect('a', 1);
      w.hint('a', [100]);
      await w.step();
      await w.answer('a', 100);
      await w.step(HopBundles.firstPause - second);
      expect(w.sent, hasLength(1));
      await w.step(second * 2);
      expect(w.sent, hasLength(2));
    });

    test('ends when a bundle starts to end', () async {
      await w.connect('a', 1);
      await w.verifier.verify(
        await w.bundle(100, notAfter: _now + _day + 5000),
      );
      w.hint('a', [100]);
      await w.step(const Duration(seconds: 4999));
      expect(w.sent, isEmpty);
      await w.step(second * 2);
      expect(w.sent, hasLength(1));
    });

    test('ends with the day of a connection at its limit', () async {
      w = _World(dailyLimit: 1);
      await w.connect('a', 1);
      w.hint('a', [101, 102]);
      await w.step();
      await w.answer('a', 101, await w.bundle(101));
      // up to two seconds before the day is over
      await w.step(const Duration(days: 1) - second * 3);
      expect(w.sent, hasLength(1));
      await w.step(second * 3);
      expect(w.sent, hasLength(2));
    });

    test('ends with another policy', () async {
      await w.connect('a', 1);
      await w.step(const Duration(minutes: 1));
      w.accepted = false;
      w.hops.policyChanged();
      await w.step();
      expect(w.sent, hasLength(1));
    });
  });

  test('without a connection there is no timer', () async {
    w.hops.hinted('a', [(fingerprint: w.print(100), seq: 5)]);
    expect(w.time.pending, isEmpty);
    await w.connect('a', 1);
    w.hops.close();
    expect(w.time.pending, isEmpty);
  });
}
