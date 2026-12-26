/// Roots, policies and stores for the tests of `policy/`.
///
/// The root of [TestPolicies] signs Ed25519 for real and SLH-DSA with a fake
/// of the real lengths, because one SLH-DSA signature takes seconds.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as pc;
import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/policy/policy.dart';
import 'package:redpanda_light_client/src/crypto/proto/proto.dart';
import 'package:redpanda_light_client/src/crypto/provider/standard_crypto_provider.dart';
import 'package:redpanda_light_client/src/crypto/suite/suite.dart';

const ed25519Id = AlgId(0x0201);
const slhDsaId = AlgId(0x0210);
const mlDsaId = AlgId(0x0203);

const testnetProfile = 0x8001;
const mainProfile = 0x0001;

/// Records every signature verification and, if asked, fakes SLH-DSA.
final class RecordingProvider implements CryptoProvider {
  RecordingProvider({this.fakeSlhDsa = false});

  final bool fakeSlhDsa;
  final CryptoProvider _inner = StandardCryptoProvider();
  final _FakeSlhDsa _fake = _FakeSlhDsa();

  /// The algorithms of the verifications, in the order they started.
  final List<AlgId> verified = [];

  /// Called when a verification starts.
  void Function()? onVerify;

  @override
  Signer signer(AlgId id) =>
      fakeSlhDsa && id == slhDsaId ? _fake : _inner.signer(id);

  @override
  Verifier verifier(AlgId id) => _Recording(
    this,
    fakeSlhDsa && id == slhDsaId ? _fake : _inner.verifier(id),
  );

  @override
  DiffieHellman diffieHellman(AlgId id) => _inner.diffieHellman(id);
  @override
  Aead aead(AlgId id) => _inner.aead(id);
  @override
  Kdf kdf(AlgId id) => _inner.kdf(id);
  @override
  Digest digest(AlgId id) => _inner.digest(id);
  @override
  Kem kem(AlgId id) => _inner.kem(id);
  @override
  RandomSource get random => _inner.random;
}

final class _Recording implements Verifier {
  _Recording(this._provider, this._inner);

  final RecordingProvider _provider;
  final Verifier _inner;

  @override
  AlgId get id => _inner.id;
  @override
  int get publicKeyLength => _inner.publicKeyLength;
  @override
  int get signatureLength => _inner.signatureLength;
  @override
  PublicKey publicKeyFromBytes(List<int> bytes) =>
      _inner.publicKeyFromBytes(bytes);

  @override
  Future<bool> verify(
    PublicKey publicKey,
    List<int> message,
    List<int> signature,
  ) {
    _provider.verified.add(id);
    _provider.onVerify?.call();
    return _inner.verify(publicKey, message, signature);
  }
}

/// The signature is a digest over key and message, padded to the real length.
final class _FakeSlhDsa implements Signer, Verifier {
  @override
  AlgId get id => slhDsaId;
  @override
  int get publicKeyLength => 64;
  @override
  int get privateKeyLength => 64;
  @override
  int get signatureLength => 29792;

  @override
  PublicKey publicKeyFromBytes(List<int> bytes) =>
      PublicKey(id, Uint8List.fromList(bytes));
  @override
  PrivateKey privateKeyFromBytes(List<int> bytes) =>
      PrivateKey(id, Uint8List.fromList(bytes));
  @override
  Future<CryptoKeyPair> generateKeyPair() => throw UnimplementedError();
  @override
  Future<CryptoKeyPair> deriveKeyPair(List<int> seed, String label) =>
      throw UnimplementedError();

  Uint8List _signature(List<int> key, List<int> message) =>
      Uint8List(signatureLength)
        ..setAll(0, pc.sha256.convert([...key, ...message]).bytes);

  @override
  Future<Uint8List> sign(PrivateKey privateKey, List<int> message) async =>
      _signature(privateKey.bytes, message);

  @override
  Future<bool> verify(
    PublicKey publicKey,
    List<int> message,
    List<int> signature,
  ) async {
    final expected = _signature(publicKey.bytes, message);
    if (signature.length != expected.length) return false;
    for (var i = 0; i < expected.length; i++) {
      if (signature[i] != expected[i]) return false;
    }
    return true;
  }
}

/// The states of the baseline of spec §2.3.
const Map<int, int> baselineRules = {
  0x0111: 2,
  0x0112: 1,
  0x0201: 2,
  0x0202: 1,
  0x0301: 2,
};

/// The bytes of a `CryptoPolicy`. A state of null leaves the field out.
Uint8List policyBytes(
  int epoch, {
  int profile = testnetProfile,
  int issuedAt = 1798761600,
  Map<int, int?> rules = baselineRules,
  List<List<int>> sigSets = const [
    [0x0201, 0x0203],
  ],
}) => WireCryptoPolicy(
  rootProfile: profile,
  epoch: epoch,
  issuedAt: issuedAt,
  rules: [
    for (final MapEntry(key: suite, value: state) in rules.entries)
      WireSuiteRule(suiteId: suite, state: state),
  ],
  nodeSigSets: sigSets,
).encode();

/// Signs policies under roots of its own.
final class TestPolicies {
  TestPolicies._(this.provider, this.registry, this._keys, this._publicKeys);

  final RecordingProvider provider;
  final SuiteRegistry registry;
  final Map<AlgId, PrivateKey> _keys;
  final List<Uint8List> _publicKeys;

  static Future<TestPolicies> create({int seed = 7}) async {
    final provider = RecordingProvider(fakeSlhDsa: true);
    final ed = await provider
        .signer(ed25519Id)
        .deriveKeyPair(List.filled(32, seed), '');
    final slh = Uint8List(64)..fillRange(0, 64, seed);
    return TestPolicies._(
      provider,
      SuiteRegistry.standard(provider),
      {ed25519Id: ed.privateKey, slhDsaId: PrivateKey(slhDsaId, slh)},
      [ed.publicKey.bytes, slh],
    );
  }

  RootProfile profile(int id) => RootProfile.of(registry, id, _publicKeys);

  /// Signs [bytes] as they are. The keys are the same for both profiles.
  Future<Uint8List> wrap(Uint8List bytes) async => PolicyEnvelope.encode(
    bytes,
    await registry
        .rootProfile(testnetProfile)!
        .sign(_keys, RootPurpose.policy, bytes),
  );

  Future<Uint8List> signed(
    int epoch, {
    int profile = testnetProfile,
    int issuedAt = 1798761600,
    Map<int, int?> rules = baselineRules,
    List<List<int>> sigSets = const [
      [0x0201, 0x0203],
    ],
  }) => wrap(
    policyBytes(
      epoch,
      profile: profile,
      issuedAt: issuedAt,
      rules: rules,
      sigSets: sigSets,
    ),
  );

  Future<TrustedRoot> root({
    int profile = testnetProfile,
    int floor = 1,
    int baseline = 1,
  }) async => TrustedRoot(
    this.profile(profile),
    floor,
    await signed(baseline, profile: profile),
  );

  /// [wire] with the signature of [alg] damaged.
  static Uint8List withBadSignature(List<int> wire, AlgId alg) {
    final policy = WireSignedPolicy.parse(wire);
    return WireSignedPolicy(
      policy: policy.policy,
      rootSigs: [
        for (final signature in policy.rootSigs)
          signature.algId == algIdValue(alg)
              ? WireSignature(
                  signature.algId,
                  Uint8List.fromList(signature.sig)..[0] ^= 1,
                )
              : signature,
      ],
    ).encode();
  }
}

/// A store in memory with the faults of a real one.
final class MemoryPolicyStore implements PolicyStore {
  MemoryPolicyStore([this.content]);

  Uint8List? content;
  bool failLoad = false;

  /// The next saves fail: before writing or, with [writeBeforeFailing], after.
  bool failSave = false;
  bool writeBeforeFailing = false;

  /// While set, a save waits for it, before writing or, with
  /// [writeBeforeHolding], after.
  Completer<void>? hold;
  bool writeBeforeHolding = false;

  /// Completes when a held save has started.
  Completer<void> held = Completer();

  final List<Uint8List> saves = [];

  /// Everything a save has ever written, confirmed or not.
  final List<Uint8List> written = [];
  int loads = 0;

  @override
  Future<Uint8List?> load() async {
    loads++;
    if (failLoad) throw PolicyStoreException('load');
    return content;
  }

  @override
  Future<void> save(Uint8List signedPolicy) async {
    final wait = hold;
    if (wait != null) {
      if (writeBeforeHolding) _write(signedPolicy);
      if (!held.isCompleted) held.complete();
      await wait.future;
    }
    if (failSave) {
      if (writeBeforeFailing) _write(signedPolicy);
      throw PolicyStoreException('save');
    }
    _write(signedPolicy);
    saves.add(signedPolicy);
  }

  void _write(Uint8List signedPolicy) {
    content = signedPolicy;
    written.add(signedPolicy);
  }
}
