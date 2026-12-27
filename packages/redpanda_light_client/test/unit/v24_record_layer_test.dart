import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/policy/policy.dart';
import 'package:redpanda_light_client/src/crypto/provider/standard_crypto_provider.dart';
import 'package:redpanda_light_client/src/crypto/suite/suite.dart';
import 'package:redpanda_light_client/src/network/v24/frame_reader.dart';
import 'package:redpanda_light_client/src/network/v24/key_schedule.dart';
import 'package:redpanda_light_client/src/network/v24/record_key.dart';
import 'package:test/test.dart';

import '../crypto_core/support/hex.dart';
import '../crypto_core/support/policy_fixtures.dart';

final Matcher _failed = throwsA(isA<RecordException>());

/// Keeps what it is given to seal with, the lists themselves.
final class _RecordingAead implements Aead {
  final keys = <List<int>>[];
  final nonces = <List<int>>[];

  @override
  AlgId get id => throw UnimplementedError();

  @override
  int get keyLength => 32;

  @override
  int get nonceLength => 12;

  @override
  int get tagLength => 16;

  @override
  Future<Uint8List> seal(
    List<int> key,
    List<int> nonce,
    List<int> plaintext,
    List<int> aad,
  ) async {
    keys.add(key);
    nonces.add(List.of(nonce));
    return Uint8List(plaintext.length + tagLength);
  }

  @override
  Future<Uint8List> open(
    List<int> key,
    List<int> nonce,
    List<int> ciphertextAndTag,
    List<int> aad,
  ) => throw UnimplementedError();
}

/// Keeps every output of [expand], the lists themselves.
final class _RecordingKdf implements Kdf {
  final Kdf _kdf;
  final expanded = <Uint8List>[];

  _RecordingKdf(this._kdf);

  @override
  AlgId get id => _kdf.id;

  @override
  int get hashLength => _kdf.hashLength;

  @override
  Future<Uint8List> hash(List<int> data) => _kdf.hash(data);

  @override
  Future<Uint8List> extract(List<int> salt, List<int> ikm) =>
      _kdf.extract(salt, ikm);

  @override
  Future<Uint8List> expand(List<int> prk, List<int> info, int length) async {
    final out = await _kdf.expand(prk, info, length);
    expanded.add(out);
    return out;
  }
}

/// The standard provider with a [_RecordingKdf].
final class _RecordingProvider implements CryptoProvider {
  final CryptoProvider _provider = StandardCryptoProvider();
  final kdfs = <_RecordingKdf>[];

  @override
  Kdf kdf(AlgId id) {
    final kdf = _RecordingKdf(_provider.kdf(id));
    kdfs.add(kdf);
    return kdf;
  }

  @override
  DiffieHellman diffieHellman(AlgId id) => _provider.diffieHellman(id);

  @override
  Signer signer(AlgId id) => _provider.signer(id);

  @override
  Verifier verifier(AlgId id) => _provider.verifier(id);

  @override
  Aead aead(AlgId id) => _provider.aead(id);

  @override
  Digest digest(AlgId id) => _provider.digest(id);

  @override
  Kem kem(AlgId id) => _provider.kem(id);

  @override
  RandomSource get random => _provider.random;
}

void main() {
  final registry = SuiteRegistry.standard(StandardCryptoProvider());
  final links = <NegotiatedLink>[];
  late PolicyService service;

  setUpAll(() async {
    final policies = await TestPolicies.create();
    service = await PolicyService.create(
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

  test('the nonce is the IV XOR the whole counter', () async {
    final aead = _RecordingAead();
    final key = RecordKey(aead, Uint8List(32), [
      for (var i = 0xa0; i <= 0xab; i++) i,
    ], links.first.tag);
    for (final counter in [0, 1, 65536, 1 << 24, 0xFFFFFFFE]) {
      key.counter = counter;
      await key.seal(5, const []);
    }
    expect(aead.nonces.map(hex), [
      'a0a1a2a3a4a5a6a7a8a9aaab',
      'a0a1a2a3a4a5a6a7a8a9aaaa',
      'a0a1a2a3a4a5a6a7a8a8aaab',
      'a0a1a2a3a4a5a6a7a9a9aaab',
      'a0a1a2a3a4a5a6a757565555',
    ]);
  });

  test('overwrites its copy of the key after a use', () async {
    final aead = _RecordingAead();
    final key = RecordKey(
      aead,
      List.filled(32, 7),
      Uint8List(12),
      links.first.tag,
    );
    await key.seal(5, const []);
    expect(aead.keys.single, everyElement(0));
    expect(key.key, everyElement(7));
  });

  test('overwrites what a record key was made of', () async {
    final provider = _RecordingProvider();
    final negotiator = LinkNegotiator(
      SuiteRegistry.standard(provider),
      service.current,
    );
    final keys = await schedule(negotiator.select(negotiator.offer().first)!);
    await keys.traffic(Uint8List(64));
    // Key and IV of four record keys; the other outputs are 64 bytes.
    final parts = [
      for (final kdf in provider.kdfs)
        ...kdf.expanded.where((out) => out.length < 64),
    ];
    expect(parts, hasLength(8));
    for (final part in parts) {
      expect(part, everyElement(0));
    }
  });

  test(
    'uses the counters up to 2^32-2 and fails instead of the next',
    () async {
      final (sealer, opener) = await pair(links.first);
      expect(RecordKey.counterLimit, 0xFFFFFFFF);
      sealer.counter = opener.counter = 0xFFFFFFFE;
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
    final dropped = keys.droppedTraffic!;
    for (final key in [dropped.server, dropped.client]) {
      expect(key.key, everyElement(0));
      expect(key.iv, everyElement(0));
    }
    await expectLater(keys.serverFinished(Uint8List(64)), throwsStateError);
    expect(keys.master, everyElement(0));
    expect(keys.serverFinishedKey, everyElement(0));
  });

  test(
    'derives the traffic keys once, from values of the right length',
    () async {
      final keys = await schedule(links.first);
      await expectLater(keys.traffic(Uint8List(32)), throwsArgumentError);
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
