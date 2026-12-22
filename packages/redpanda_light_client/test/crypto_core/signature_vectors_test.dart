/// ML-DSA-87 and SLH-DSA-SHA2-256s against NIST ACVP, Wycheproof (ML-DSA)
/// and BouncyCastle signatures.
///
/// By default over the committed selection in `vectors/acvp` and
/// `vectors/wycheproof` (see the `README-signatures.md` files). With
/// `CRYPTO_VECTORS_DIR` set to a directory holding the full files in the
/// same layout, the same checks run over all of them.
///
/// The adapters have the external, pure interface with an empty context only.
/// Every other case is left out, counted by reason and printed at the end.
/// ML-DSA's sigGen cases give the expanded key and not the seed the adapter
/// holds, so their signatures are only verified.
///
/// The two SLH-DSA sigGen cases are the only SLH-DSA signatures the unit
/// tests make (seconds each).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/provider/ml_dsa87_adapter.dart';
import 'package:redpanda_light_client/src/crypto/provider/slh_dsa_sha2_256s_adapter.dart';
import 'package:test/test.dart';

import 'support/hex.dart';
import 'support/signature_fixtures.dart';
import 'support/test_random_sources.dart';

typedef _Json = Map<String, dynamic>;
typedef _Scheme = ({Signer signer, Verifier verifier});

final String? _fullFiles = Platform.environment['CRYPTO_VECTORS_DIR'];

final String _directory = _fullFiles ?? 'test/crypto_core/vectors';

/// SHA-256 of the committed files, so that no case drops out unnoticed.
const Map<String, String> _selectionSha256 = {
  'acvp/ML-DSA-keyGen-FIPS204-87.json':
      '72449f5e550ad38c812c107999104be8c907e3c71e76327dbaaad99f37f4dba0',
  'acvp/ML-DSA-sigGen-FIPS204-87.json':
      '05ce025e817df597a6591d91d38e814294f6b550ab16decd5c4ad2b150fbf392',
  'acvp/ML-DSA-sigVer-FIPS204-87.json':
      '16ae49650741a9011e0860a377de6c6bdf31cd3c871c7c489273e943489582ea',
  'acvp/SLH-DSA-keyGen-FIPS205-SHA2-256s.json':
      '96a46c925a75c7904497fb4cc8f94f85e3eadebd6b868a202a995b3b0dc19a80',
  'acvp/SLH-DSA-sigGen-FIPS205-SHA2-256s.json':
      '511fcb13b26555cd0f4fbda28c0ed88d56d52ac1267e651da4f6d5bac8a213b4',
  'acvp/SLH-DSA-sigVer-FIPS205-SHA2-256s.json':
      'd086d1302673edcc827d84b1b9ac613b1c84acb908291f4bf277c1aa68d71582',
  'wycheproof/mldsa_87_verify_test.json':
      'e0de9ece5a3ead197159d318359d79c5dcc41c1008d0b733a6d2ff308224f8be',
  'bc/signatures-bc.json':
      '83aa7befd2e4f9f1bf5b1a55cb54f485dd2eaaca77d70737266d63f7828e4669',
};

const _noContext = 'context not empty';

/// Cases run and left out (by reason), per file.
final Map<String, int> _run = {};
final Map<String, int> _omitted = {};

Uint8List _bytes(_Json json, String field) => unhex(json[field] as String);

_Scheme _mlDsa([List<List<int>> draws = const []]) {
  final adapter = MlDsa87Adapter(FixedRandomSource(draws));
  return (signer: adapter, verifier: adapter);
}

_Scheme _slhDsa([List<List<int>> draws = const []]) {
  final adapter = SlhDsaSha2256sAdapter(FixedRandomSource(draws));
  return (signer: adapter, verifier: adapter);
}

Future<bool> _verifies(_Scheme scheme, _Json key, _Json test, String sig) =>
    scheme.verifier.verify(
      scheme.verifier.publicKeyFromBytes(_bytes(key, 'pk')),
      _bytes(test, 'message'),
      _bytes(test, sig),
    );

Future<void> _keyGen(_Scheme scheme, List<int> seed, _Json test) async {
  final pair = await scheme.signer.deriveKeyPair(seed, '');
  expect(pair.privateKey.bytes, seed);
  expect(hex(pair.publicKey.bytes), hex(_bytes(test, 'pk')));
}

/// The reason a signature group is outside what the adapters do, if it is.
String? _groupOmission(_Json group) {
  if (group['signatureInterface'] != 'external') return 'internal interface';
  if (group['preHash'] != 'pure') return 'pre-hash (HashML-DSA/HashSLH-DSA)';
  if (group['externalMu'] == true) return 'externalMu';
  return null;
}

String? _contextOmission(_Json test, String field) =>
    (test[field] as String? ?? '').isEmpty ? null : _noContext;

_Json _load(String path) =>
    jsonDecode(File('$_directory/$path').readAsStringSync()) as _Json;

/// Runs [check] over every case of [path] that [omission] does not name.
void _vectors(
  String path, {
  required Future<void> Function(_Json group, _Json test) check,
  String? Function(_Json group, _Json test)? omission,
}) {
  test(path, () async {
    final groups = (_load(path)['testGroups'] as List).cast<_Json>();
    var run = 0;
    for (final group in groups) {
      for (final testCase in (group['tests'] as List).cast<_Json>()) {
        final reason = omission?.call(group, testCase);
        if (reason != null) {
          _omitted.update('$path: $reason', (n) => n + 1, ifAbsent: () => 1);
          continue;
        }
        try {
          await check(group, testCase);
        } catch (_) {
          printOnFailure('failed at tcId ${testCase['tcId']}');
          rethrow;
        }
        run++;
      }
    }
    _run[path] = run;
    expect(run, greaterThan(0));
  }, timeout: const Timeout(Duration(minutes: 10)));
}

void main() {
  tearDownAll(() {
    for (final MapEntry(key: path, value: n) in _run.entries) {
      print('run     $n  $path');
    }
    for (final MapEntry(key: what, value: n) in _omitted.entries) {
      print('omitted $n  $what');
    }
  });

  test('the committed selection is unchanged', () {
    for (final MapEntry(key: path, value: hash) in _selectionSha256.entries) {
      final bytes = File('$_directory/$path').readAsBytesSync();
      expect(sha256.convert(bytes).toString(), hash, reason: path);
    }
  }, skip: _fullFiles == null ? null : 'runs over the full files');

  _vectors(
    'acvp/ML-DSA-keyGen-FIPS204-87.json',
    check: (_, test) => _keyGen(_mlDsa(), _bytes(test, 'seed'), test),
  );

  _vectors(
    'acvp/SLH-DSA-keyGen-FIPS205-SHA2-256s.json',
    check: (_, test) => _keyGen(_slhDsa(), [
      ..._bytes(test, 'skSeed'),
      ..._bytes(test, 'skPrf'),
      ..._bytes(test, 'pkSeed'),
    ], test),
  );

  for (final (path, scheme) in [
    ('acvp/ML-DSA-sigGen-FIPS204-87.json', _mlDsa()),
    ('acvp/ML-DSA-sigVer-FIPS204-87.json', _mlDsa()),
    ('acvp/SLH-DSA-sigVer-FIPS205-SHA2-256s.json', _slhDsa()),
  ]) {
    _vectors(
      path,
      omission: (group, test) =>
          _groupOmission(group) ?? _contextOmission(test, 'context'),
      check: (_, test) async => expect(
        await _verifies(scheme, test, test, 'signature'),
        test['testPassed'] ?? true,
      ),
    );
  }

  // Byte for byte NIST's signature, from the seed form of its key and its
  // randomness: one 32-byte draw, deterministic or not.
  _vectors(
    'acvp/SLH-DSA-sigGen-FIPS205-SHA2-256s.json',
    omission: (group, test) =>
        _groupOmission(group) ?? _contextOmission(test, 'context'),
    check: (group, test) async {
      final sk = _bytes(test, 'sk');
      final optRand = group['deterministic'] as bool
          ? sk.sublist(64, 96)
          : _bytes(test, 'additionalRandomness');
      final random = FixedRandomSource([optRand]);
      final adapter = SlhDsaSha2256sAdapter(random);
      final message = _bytes(test, 'message');
      expect(message, isNotEmpty);
      final pending = adapter.sign(
        adapter.privateKeyFromBytes(sk.sublist(0, 96)),
        message,
      );
      // Drawn and copied before the first await: the caller may reuse its
      // buffer as soon as it holds the future.
      expect(random.isExhausted, isTrue);
      message.fillRange(0, message.length, 0);
      final signature = await pending;
      expect(hex(signature), hex(_bytes(test, 'signature')));
      expect(
        await _verifies(
          (signer: adapter, verifier: adapter),
          test,
          test,
          'signature',
        ),
        isTrue,
      );
    },
  );

  _vectors(
    'wycheproof/mldsa_87_verify_test.json',
    omission: (_, test) => _contextOmission(test, 'ctx'),
    check: (group, test) async {
      final verifier = _mlDsa().verifier;
      expect(test['result'], anyOf('valid', 'invalid'));
      expect(
        await verifier.verify(
          verifier.publicKeyFromBytes(_bytes(group, 'publicKey')),
          _bytes(test, 'msg'),
          _bytes(test, 'sig'),
        ),
        test['result'] == 'valid',
      );
    },
  );

  group('BouncyCastle signatures', () {
    test('ML-DSA-87: same key and verifying; the deterministic signature is '
        'byte for byte the same', () async {
      final fixtures = bcSignatures('ML-DSA-87');
      expect(fixtures.map((f) => f.deterministic), [true, false]);
      for (final fixture in fixtures) {
        // rnd = 0 is FIPS 204's deterministic variant.
        final scheme = _mlDsa([Uint8List(32)]);
        expect(
          await fixtureRoundTrip(scheme.signer, scheme.verifier, fixture),
          isTrue,
        );
        if (!fixture.deterministic) continue;
        expect(
          hex(
            await scheme.signer.sign(
              scheme.signer.privateKeyFromBytes(fixture.seed),
              fixture.message,
            ),
          ),
          hex(fixture.signature),
        );
      }
    });

    test('SLH-DSA-SHA2-256s: same key and verifying', () async {
      final fixtures = bcSignatures('SLH-DSA-SHA2-256s');
      expect(fixtures, isNotEmpty);
      for (final fixture in fixtures) {
        final scheme = _slhDsa();
        expect(
          await fixtureRoundTrip(scheme.signer, scheme.verifier, fixture),
          isTrue,
        );
      }
    });
  });
}
