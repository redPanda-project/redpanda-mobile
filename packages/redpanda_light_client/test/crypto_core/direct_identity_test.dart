import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/crypto_root.dart';
import 'package:redpanda_light_client/src/crypto/identity/identity.dart';
import 'package:redpanda_light_client/src/crypto/proto/proto.dart';
import 'package:test/test.dart';

void main() {
  test('a direct identity has exactly the keys of S-C', () async {
    final registry = crypto.registry;
    final identity = (await DirectSigner.fromSeed(
      registry,
      Uint8List(32),
    )).identity;
    final key = identity.toWire().single;
    expect(DirectIdentity.fromWire(registry, [key]).tlv, identity.tlv);
    expect(identity.tlv, [2, 1, 0, 32, ...key.key]);
    for (final keys in <List<WireTypedKey>>[
      [],
      [key, key],
      [WireTypedKey(0x0203, key.key)],
      // more than 16 bits, the low ones those of Ed25519
      [WireTypedKey(0x10201, key.key)],
      [WireTypedKey(0x0201, key.key.sublist(1))],
    ]) {
      expect(
        () => DirectIdentity.fromWire(registry, keys),
        throwsFormatException,
      );
    }
    expect(() => DirectIdentity.of(registry, []), throwsFormatException);
  });

  test('a seed has 32 bytes', () async {
    await expectLater(
      DirectSigner.fromSeed(crypto.registry, Uint8List(31)),
      throwsArgumentError,
    );
  });
}
