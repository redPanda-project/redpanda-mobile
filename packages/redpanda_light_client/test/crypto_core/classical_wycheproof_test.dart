/// ChaCha20-Poly1305 and HKDF-SHA-512 against the Wycheproof vectors.
///
/// By default over the committed selection in `vectors/wycheproof` (see
/// `README-classical.md` there). With `CRYPTO_VECTORS_DIR` set to a directory
/// holding the full files under `wycheproof/`, the same checks run over all of
/// them.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/provider/chacha20_poly1305_adapter.dart';
import 'package:redpanda_light_client/src/crypto/provider/hkdf_sha512_adapter.dart';
import 'package:test/test.dart';

import 'support/hex.dart';

typedef _Json = Map<String, dynamic>;

final String? _fullDirectory = Platform.environment['CRYPTO_VECTORS_DIR'];
final String _directory = _fullDirectory ?? 'test/crypto_core/vectors';

/// SHA-256 of the committed selection files.
const _selectionSha256 = {
  'chacha20_poly1305_test':
      'b887791277b52b50c40bf9af4155a629d2a061af241bff56f3ba0624f63b6146',
  'hkdf_sha512_test':
      '7473bf2fe254e25d91fe7ee373ec4fb69195840214bf40a361f89197816b7a77',
};

Uint8List _bytes(_Json test, String field) => unhex(test[field] as String);

Future<void> _chaCha(_Json group, _Json test) async {
  final aead = ChaCha20Poly1305Adapter();
  final key = _bytes(test, 'key');
  final nonce = _bytes(test, 'iv');
  final aad = _bytes(test, 'aad');
  final message = _bytes(test, 'msg');
  final sealed = [..._bytes(test, 'ct'), ..._bytes(test, 'tag')];
  final valid = test['result'] == 'valid';

  if (nonce.length != aead.nonceLength) {
    expect(valid, isFalse);
    await expectLater(aead.seal(key, nonce, message, aad), throwsArgumentError);
    await expectLater(aead.open(key, nonce, sealed, aad), throwsArgumentError);
    return;
  }
  if (valid) {
    expect(hex(await aead.seal(key, nonce, message, aad)), hex(sealed));
    expect(hex(await aead.open(key, nonce, sealed, aad)), hex(message));
  } else {
    expect(test['result'], 'invalid');
    await expectLater(
      aead.open(key, nonce, sealed, aad),
      throwsA(isA<AeadAuthenticationException>()),
    );
  }
}

Future<void> _hkdf(_Json group, _Json test) async {
  final kdf = HkdfSha512Adapter();
  final derived = kdf.derive(
    ikm: _bytes(test, 'ikm'),
    salt: _bytes(test, 'salt'),
    info: _bytes(test, 'info'),
    length: test['size'] as int,
  );
  if (test['result'] == 'valid') {
    expect(hex(await derived), hex(_bytes(test, 'okm')));
  } else {
    expect(test['result'], 'invalid');
    await expectLater(derived, throwsArgumentError);
  }
}

void _run(String name, Future<void> Function(_Json group, _Json test) check) {
  final bytes = File('$_directory/wycheproof/$name.json').readAsBytesSync();
  final file = jsonDecode(utf8.decode(bytes)) as _Json;
  final groups = (file['testGroups'] as List).cast<_Json>();
  group(name, () {
    if (_fullDirectory == null) {
      test('is the pinned selection', () {
        expect(sha256.convert(bytes).toString(), _selectionSha256[name]);
      });
    }
    test('${file['numberOfTests']} cases', () async {
      var count = 0;
      for (final testGroup in groups) {
        for (final testCase in (testGroup['tests'] as List).cast<_Json>()) {
          try {
            await check(testGroup, testCase);
          } catch (_) {
            printOnFailure('failed at tcId ${testCase['tcId']}');
            rethrow;
          }
          count++;
        }
      }
      expect(count, greaterThan(0));
      expect(count, file['numberOfTests']);
    }, timeout: const Timeout(Duration(minutes: 5)));
  });
}

void main() {
  _run('chacha20_poly1305_test', _chaCha);
  _run('hkdf_sha512_test', _hkdf);
}
