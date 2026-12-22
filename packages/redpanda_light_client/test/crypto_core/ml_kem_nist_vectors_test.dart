/// ML-KEM-1024 against the NIST ACVP and Wycheproof vectors.
///
/// By default over the committed selection in `vectors/acvp` and
/// `vectors/wycheproof` (see their `README.md`). With `CRYPTO_VECTORS_DIR`
/// set to a directory holding the full files in the same layout, the same
/// checks run over all of them.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/provider/ml_kem1024_adapter.dart';
import 'package:test/test.dart';

import 'support/hex.dart';
import 'support/test_random_sources.dart';

typedef _Json = Map<String, dynamic>;
typedef _Check = Future<void> Function(_Json test);

final Matcher _kemException = throwsA(isA<KemException>());

final String? _fullFiles = Platform.environment['CRYPTO_VECTORS_DIR'];

final String _directory = _fullFiles ?? 'test/crypto_core/vectors';

/// SHA-256 of the committed selection, so that no case drops out unnoticed.
const Map<String, String> _selectionSha256 = {
  'acvp/ML-KEM-keyGen-FIPS203-1024.json':
      'e00ef178c4ce76f3a1d9ab55f85fb7e3e26ac586235931678353357cc7c90fef',
  'acvp/ML-KEM-encapDecap-FIPS203-1024.json':
      '5491ba1f61a1bfb90a9c0b76fa844df79e320f89290b777e51cbdfff5ffaea5d',
  'wycheproof/mlkem_1024_test.json':
      '1ef3963676ab2718f4fc4134a65b5ab147106e5b79aaf3ffc7e0fe19fe035420',
  'wycheproof/mlkem_1024_encaps_test.json':
      '238893d557951166caf89df1dc44ead6f19fc77ce6ecc0f2e0a170a9ccd7c231',
};

Uint8List _bytes(_Json test, String field) => unhex(test[field] as String);

MlKem1024Adapter _adapter([List<List<int>> draws = const []]) =>
    MlKem1024Adapter(FixedRandomSource(draws));

Future<void> _rejectsPublicKey(Uint8List ek) async {
  final kem = _adapter();
  expect(() => kem.publicKeyFromBytes(ek), _kemException);
  await expectLater(kem.encapsulate(PublicKey(kem.id, ek)), _kemException);
}

Future<void> _encapsulates(_Json test, String secretField) async {
  final kem = _adapter([_bytes(test, 'm')]);
  final sent = await kem.encapsulate(
    kem.publicKeyFromBytes(_bytes(test, 'ek')),
  );
  expect(hex(sent.ciphertext), hex(_bytes(test, 'c')));
  expect(hex(sent.sharedSecret), hex(_bytes(test, secretField)));
}

// --- ACVP ------------------------------------------------------------------

Future<void> _acvpKeyGen(_Json test) async {
  final seed = [..._bytes(test, 'd'), ..._bytes(test, 'z')];
  final pair = await _adapter().deriveKeyPair(seed, '');
  expect(hex(pair.publicKey.bytes), hex(_bytes(test, 'ek')));
  expect(hex(mlKem1024KeyPair(seed).decapsulationKey), hex(_bytes(test, 'dk')));
}

// The decapsulation cases give the expanded `dk`, not the seed the adapter
// holds: they run through the building blocks the adapters use.
final Map<String, _Check> _acvpFunctions = {
  'encapsulation': (test) async {
    await _encapsulates(test, 'k');
    expect(
      mlKem1024Decapsulate(_bytes(test, 'dk'), _bytes(test, 'c')),
      _bytes(test, 'k'),
    );
  },
  // A modified ciphertext expects the implicit rejection secret.
  'decapsulation': (test) async => expect(
    hex(mlKem1024Decapsulate(_bytes(test, 'dk'), _bytes(test, 'c'))),
    hex(_bytes(test, 'k')),
  ),
  'decapsulationKeyCheck': (test) async {
    Uint8List decapsulate() => mlKem1024Decapsulate(
      _bytes(test, 'dk'),
      Uint8List(mlKem1024CiphertextLength),
    );
    if (test['testPassed'] as bool) {
      expect(decapsulate(), hasLength(32));
    } else {
      expect(decapsulate, _kemException);
    }
  },
  'encapsulationKeyCheck': (test) async {
    final ek = _bytes(test, 'ek');
    if (test['testPassed'] as bool) {
      final kem = _adapter([Uint8List(32)]);
      await kem.encapsulate(kem.publicKeyFromBytes(ek));
    } else {
      await _rejectsPublicKey(ek);
    }
  },
};

// --- Wycheproof ------------------------------------------------------------

final Map<String, _Check> _wycheproofTypes = {
  'MLKEMTest': (test) async {
    final valid = test['result'] == 'valid';
    final seed = _bytes(test, 'seed');
    final ciphertext = _bytes(test, 'c');
    final kem = _adapter();
    if (seed.length != kem.seedLength) {
      // The own key: the caller's error, not the peer's.
      expect(valid, isFalse);
      expect(() => kem.privateKeyFromBytes(seed), throwsArgumentError);
      await expectLater(kem.deriveKeyPair(seed, ''), throwsArgumentError);
      return;
    }
    final pair = await kem.deriveKeyPair(seed, '');
    if (ciphertext.length != kem.ciphertextLength) {
      expect(valid, isFalse);
      await expectLater(
        kem.decapsulate(pair.privateKey, ciphertext),
        _kemException,
      );
      return;
    }
    expect(valid, isTrue, reason: 'an invalid case this test cannot place');
    expect(hex(pair.publicKey.bytes), hex(_bytes(test, 'ek')));
    expect(
      hex(await kem.decapsulate(pair.privateKey, ciphertext)),
      hex(_bytes(test, 'K')),
    );
  },
  'MLKEMEncapsTest': (test) async {
    if (test['result'] == 'valid') {
      await _encapsulates(test, 'K');
    } else {
      expect(test['result'], 'invalid');
      await _rejectsPublicKey(_bytes(test, 'ek'));
    }
  },
};

// ---------------------------------------------------------------------------

void _run(String path, _Check Function(_Json group) checkFor) {
  final file =
      jsonDecode(File('$_directory/$path').readAsStringSync()) as _Json;
  final groups = (file['testGroups'] as List).cast<_Json>();
  group(path, () {
    test('has test groups', () => expect(groups, isNotEmpty));
    for (var i = 0; i < groups.length; i++) {
      final tests = (groups[i]['tests'] as List).cast<_Json>();
      final name = groups[i]['function'] ?? groups[i]['type'] ?? 'keyGen';
      test('group $i ($name): ${tests.length} cases', () async {
        expect(tests, isNotEmpty);
        final check = checkFor(groups[i]);
        for (final testCase in tests) {
          try {
            await check(testCase);
          } catch (_) {
            printOnFailure('failed at tcId ${testCase['tcId']}');
            rethrow;
          }
        }
      }, timeout: const Timeout(Duration(minutes: 5)));
    }
  });
}

void main() {
  test('the committed selection is unchanged', () {
    for (final MapEntry(key: path, value: hash) in _selectionSha256.entries) {
      final bytes = File('$_directory/$path').readAsBytesSync();
      expect(sha256.convert(bytes).toString(), hash, reason: path);
    }
  }, skip: _fullFiles == null ? null : 'runs over the full files');

  _run('acvp/ML-KEM-keyGen-FIPS203-1024.json', (_) => _acvpKeyGen);
  _run(
    'acvp/ML-KEM-encapDecap-FIPS203-1024.json',
    (group) => _acvpFunctions[group['function']]!,
  );
  for (final name in ['mlkem_1024_test', 'mlkem_1024_encaps_test']) {
    _run('wycheproof/$name.json', (group) => _wycheproofTypes[group['type']]!);
  }

  test('every ACVP function and Wycheproof test type occurs', () {
    Set<Object?> seen(String path, String key) => {
      for (final group
          in (jsonDecode(File('$_directory/$path').readAsStringSync())
                  as _Json)['testGroups']
              as List)
        (group as _Json)[key],
    };
    expect(
      seen('acvp/ML-KEM-encapDecap-FIPS203-1024.json', 'function'),
      _acvpFunctions.keys.toSet(),
    );
    expect({
      ...seen('wycheproof/mlkem_1024_test.json', 'type'),
      ...seen('wycheproof/mlkem_1024_encaps_test.json', 'type'),
    }, _wycheproofTypes.keys.toSet());
  });
}
