/// Checks on values the code under test draws at random (T189 / MS-CA
/// phase 1).
///
/// The "reference" technique of the golden tests opens whatever nonce or
/// ephemeral key the code put into its output, so a constant, a reused value
/// or a value derived from other state would pass it. These helpers pin the
/// one thing that can be said about a random value without a seam: it is not
/// the same twice and not a filler.
///
/// Every check here fails on correct code with a probability of at most
/// 2^-64 (stated per helper), so a red test is a finding, never a flake.
library;

import 'dart:typed_data';

import 'package:redpanda_light_client/src/models/key_pair.dart';
import 'package:test/test.dart';

import 'reference_crypto.dart';

/// [values] differ pairwise. Use for values of at least 12 random bytes:
/// two of n such values collide with probability below n² · 2^-97.
void expectAllDistinct(Iterable<List<int>> values, {required String what}) {
  final list = [for (final value in values) hex(value)];
  for (final value in list) {
    expect(
      value.length,
      greaterThanOrEqualTo(24),
      reason: '$what: too short for a distinctness check',
    );
  }
  expect(
    list.toSet(),
    hasLength(list.length),
    reason: '$what must differ pairwise: $list',
  );
}

/// [bytes] (at least 12) are not one repeated byte — in particular not all
/// zero. Random bytes are, with probability 2^-88 or less.
void expectNotFiller(List<int> bytes, {required String what}) {
  expect(bytes.length, greaterThanOrEqualTo(12), reason: what);
  expect(
    bytes.toSet().length,
    greaterThan(1),
    reason: '$what must not be a filler: ${hex(bytes)}',
  );
}

/// Whether a 32-byte X25519 private key is in the clamped form RFC 7748
/// computes with (low three bits and the top bit clear, bit 254 set). The
/// client stores and uses a private key **as drawn**; one random key in 32
/// happens to be clamped already.
bool isClampedX25519(List<int> privateKey) {
  expect(privateKey, hasLength(32));
  return privateKey[0] & 0x07 == 0 && privateKey[31] & 0xc0 == 0x40;
}

/// Of [privateKeys] (at least 13, drawn independently) not all are clamped:
/// stored as drawn, all of them are with probability 2^-65 or less.
void expectStoredAsDrawn(List<List<int>> privateKeys, {required String what}) {
  expect(privateKeys.length, greaterThanOrEqualTo(13), reason: what);
  expect(
    privateKeys.every(isClampedX25519),
    isFalse,
    reason:
        '$what: every one of ${privateKeys.length} private keys is clamped — '
        'they are no longer stored as drawn',
  );
}

/// The private halves of an identity: the Ed25519 seed and the X25519 private
/// key, 32 bytes each.
///
/// [KeyPair] has no stable accessor for them — the field types are replaced
/// by the refactoring these tests accompany — so this is the ONE place of the
/// golden tests that reads them dynamically, in both shapes: the raw-bytes
/// pairs of `main` (`signing.privateSeed`, `encryption.privateKey`) and a
/// pair of typed keys (`signing.privateKey.bytes`,
/// `encryption.privateKey.bytes`). Any other shape fails the test loudly.
({Uint8List signSeed, Uint8List x25519Private}) privateHalvesOf(KeyPair keys) {
  Uint8List bytesOf(Object? value, String what) {
    if (value is Uint8List) return value;
    try {
      final inner = (value as dynamic).bytes;
      if (inner is Uint8List) return inner;
    } on NoSuchMethodError {
      // Falls through to the failure below.
    }
    fail('KeyPair: cannot read $what from a ${value.runtimeType}');
  }

  final dynamic signing = keys.signing;
  final dynamic encryption = keys.encryption;
  Object? seed;
  try {
    seed = signing.privateSeed;
  } on NoSuchMethodError {
    seed = signing.privateKey;
  }
  final Object? private = encryption.privateKey;
  final out = (
    signSeed: bytesOf(seed, 'the Ed25519 seed'),
    x25519Private: bytesOf(private, 'the X25519 private key'),
  );
  expect(out.signSeed, hasLength(32));
  expect(out.x25519Private, hasLength(32));
  return out;
}
