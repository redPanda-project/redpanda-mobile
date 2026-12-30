import 'dart:convert';

import 'package:hex/hex.dart';
import 'package:test/test.dart';

import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/pairing_words.dart';

void main() {
  test('the word list is the 2048 English words of BIP-39, unchanged', () {
    expect(pairingWords, hasLength(2048));
    expect(pairingWords.toSet(), hasLength(2048));
    // the first four letters tell every word apart
    expect({
      for (final w in pairingWords) w.length < 4 ? w : w.substring(0, 4),
    }, hasLength(2048));
    final file = [for (final w in pairingWords) '$w\n'].join();
    expect(
      HEX.encode(crypto.digest.hash(utf8.encode(file))),
      '2f5eed53a4727b4bf8880d8f3f199efc90e58503646d9ff8eff3a2ed3b24dbda',
    );
  });
}
