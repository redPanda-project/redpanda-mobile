/// The reading rules of the handshake messages: those of the node ("Messages"
/// in the README of the shared vectors and the comment above `ClientHello`).
library;

import 'dart:math';
import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/proto/proto.dart';
import 'package:redpanda_light_client/src/generated/crypto.pb.dart';
import 'package:test/test.dart';

import 'support/hex.dart';

/// Every message: how to read it and, from the value, how to write it.
final Map<String, Uint8List Function(List<int>)> _rewrite = {
  'ClientHello': (b) => WireClientHello.parse(b).encode(),
  'ServerHello': (b) => WireServerHello.parse(b).encode(),
  'PolicyOffer': (b) => WirePolicyOffer.parse(b).encode(),
  'Alert': (b) => WireAlert.parse(b).encode(),
  'Identity': (b) => WireIdentity.parse(b).encode(),
  'Verify': (b) => WireVerify.parse(b).encode(),
  'Finished': (b) => WireFinished.parse(b).encode(),
  'PolicyAnnounce': (b) => WirePolicyAnnounce.parse(b).encode(),
  'PolicyAnswer': (b) => WirePolicyAnswer.parse(b).encode(),
  'KeyBundleRequest': (b) => WireKeyBundleRequest.parse(b).encode(),
  'KeyBundleAnswer': (b) => WireKeyBundleAnswer.parse(b).encode(),
};

/// A canonical encoding of each, with every field set.
final Map<String, Uint8List> _samples = {
  'ClientHello': WireClientHello(
    clientType: 1,
    suites: [0x0111, 0x0112],
    policyEpoch: 7,
    nonce: List.filled(32, 1),
    shareSuite: 0x0111,
    kemPublic: List.filled(40, 2),
    listenPort: 59558,
  ).encode(),
  'ServerHello': WireServerHello(
    selectedSuite: 0x0112,
    suites: [0x0112],
    policyEpoch: -1,
    nonce: List.filled(32, 3),
    kemCiphertext: List.filled(40, 4),
    retry: true,
  ).encode(),
  'PolicyOffer': WirePolicyOffer([1, 2, 3]).encode(),
  'Alert': WireAlert(1, [1, 2, 3]).encode(),
  'Identity': WireIdentity(
    signedKeyBundle: [1, 2],
    keyBundleRef: List.filled(40, 5),
  ).encode(),
  'Verify': WireVerify([
    WireSignature(0x0201, List.filled(64, 6)),
    WireSignature(0x0203, [7]),
  ]).encode(),
  'Finished': WireFinished(List.filled(64, 8)).encode(),
  'PolicyAnnounce': WirePolicyAnnounce(300).encode(),
  'PolicyAnswer': WirePolicyAnswer([9]).encode(),
  'KeyBundleRequest': WireKeyBundleRequest(List.filled(32, 9)).encode(),
  'KeyBundleAnswer': WireKeyBundleAnswer(
    fingerprint: List.filled(32, 9),
    signedKeyBundle: List.filled(300, 10),
  ).encode(),
};

final Matcher _malformed = throwsA(isA<MalformedCryptoMessageException>());

/// Field 15 as a varint of 11 bytes.
final Uint8List _longVarint = unhex('78${'80' * 9}81');

/// Field 100, one byte: no message has it.
final Uint8List _unknown = unhex('a2060155');

void main() {
  test('the key bundle messages are those of the generated classes', () {
    final fingerprint = List.filled(32, 9);
    // empty, and long enough for a length of two bytes
    for (final bundle in [<int>[], List.filled(300, 10)]) {
      final written = WireKeyBundleAnswer(
        fingerprint: fingerprint,
        signedKeyBundle: bundle,
      ).encode();
      final generated = KeyBundleAnswer(
        fingerprint: fingerprint,
        signedKeyBundle: bundle.isEmpty ? null : bundle,
      ).writeToBuffer();
      expect(written, generated);
      final read = WireKeyBundleAnswer.parse(generated);
      expect(read.fingerprint, fingerprint);
      expect(read.signedKeyBundle, bundle);
      expect(KeyBundleAnswer.fromBuffer(written).signedKeyBundle, bundle);
    }
    final written = WireKeyBundleRequest(fingerprint).encode();
    final generated = KeyBundleRequest(
      fingerprint: fingerprint,
    ).writeToBuffer();
    expect(written, generated);
    expect(WireKeyBundleRequest.parse(generated).fingerprint, fingerprint);
    expect(KeyBundleRequest.fromBuffer(written).fingerprint, fingerprint);
  });

  for (final MapEntry(key: name, value: sample) in _samples.entries) {
    group(name, () {
      final rewrite = _rewrite[name]!;

      test('writes what it reads', () {
        expect(rewrite(sample), sample);
      });

      test('ignores an unknown field, before and after', () {
        expect(rewrite([..._unknown, ...sample, ..._unknown]), sample);
      });

      test('refuses a varint of more than 10 bytes in an unknown field', () {
        expect(() => rewrite([...sample, ..._longVarint]), _malformed);
      });

      test('ends every mutation in the one exception or a value', () {
        final random = Random(name.hashCode);
        for (var run = 0; run < 2000; run++) {
          final bytes = sample.toList();
          for (var change = random.nextInt(4); change >= 0; change--) {
            final at = random.nextInt(bytes.length + 1);
            switch (random.nextInt(4)) {
              case 0 when at < bytes.length:
                bytes[at] = random.nextInt(256);
              case 1 when at < bytes.length:
                bytes.removeAt(at);
              case 2:
                bytes.length = at;
              default:
                bytes.insert(at, random.nextInt(256));
            }
          }
          try {
            rewrite(bytes);
          } on MalformedCryptoMessageException {
            // the expected way to fail
          }
        }
      });
    });
  }

  test('a uint32 is the low 32 bits, a uint64 all of them', () {
    // suites (field 2) and policy_epoch (field 3) as 0x1_0000_0181
    final hello = WireClientHello.parse(
      unhex('1081838080101881838080 10'.replaceAll(' ', '')),
    );
    expect(hello.suites, [0x0181]);
    expect(hello.policyEpoch, 0x100000181);
  });

  test('every uint32 field drops the bits above 32, a uint64 keeps them', () {
    const above = 0x100000000;
    List<int> varint(int value) {
      final bytes = <int>[];
      var rest = value;
      for (; rest >= 0x80; rest >>= 7) {
        bytes.add(rest & 0x7f | 0x80);
      }
      return bytes..add(rest);
    }

    List<int> number(int field, int value) => [field << 3, ...varint(value)];

    final client = WireClientHello.parse([
      ...number(1, above + 1),
      ...number(3, above + 3),
      ...number(5, above + 5),
      ...number(7, above + 7),
    ]);
    expect(
      [client.clientType, client.shareSuite, client.listenPort],
      [1, 5, 7],
    );
    expect(client.policyEpoch, above + 3);
    final server = WireServerHello.parse([
      ...number(1, above + 0x111),
      ...number(2, above + 2),
      ...number(3, above + 3),
    ]);
    expect(server.selectedSuite, 0x111);
    expect(server.suites, [2]);
    expect(server.policyEpoch, above + 3);
    expect(WireAlert.parse(number(1, above + 4)).code, 4);
    expect(WirePolicyAnnounce.parse(number(1, above + 9)).epoch, above + 9);
    // Verify.transcript_sig.sigs.alg_id
    final signature = number(1, above + 0x201);
    final block = [0x0a, signature.length, ...signature];
    final verify = WireVerify.parse([0x0a, block.length, ...block]);
    expect(verify.transcriptSig.single.algId, 0x201);
  });

  test('repeated suites are read packed, unpacked and mixed, in order', () {
    expect(WireClientHello.parse(unhex('1001120202031004')).suites, [
      1,
      2,
      3,
      4,
    ]);
    expect(WireServerHello.parse(unhex('1201051001')).suites, [5, 1]);
  });

  test('the last occurrence of a scalar wins', () {
    final hello = WireServerHello.parse(unhex('08010802220101220102'));
    expect(hello.selectedSuite, 2);
    expect(hello.nonce, [2]);
  });

  test('a bool is any varint but 0, of up to 64 bits', () {
    expect(WireServerHello.parse(unhex('3002')).retry, isTrue);
    expect(WireServerHello.parse(unhex('308080808010')).retry, isTrue);
    expect(WireServerHello.parse(unhex('30013000')).retry, isFalse);
  });

  test('a field with another wire type is unknown', () {
    final hello = WireClientHello.parse(unhex('0a01011801220100200522020707'));
    expect(hello.clientType, 0);
    expect(hello.policyEpoch, 1);
    expect(hello.nonce, [7, 7]);
    // share_suite as fixed32
    expect(WireClientHello.parse(unhex('2d01000000')).shareSuite, 0);
  });

  test('repeated embedded messages are merged', () {
    final one = WireVerify([
      WireSignature(1, [1]),
    ]).encode();
    final two = WireVerify([
      WireSignature(2, [2]),
    ]).encode();
    expect(
      [
        for (final s in WireVerify.parse([...one, ...two]).transcriptSig)
          s.algId,
      ],
      [1, 2],
    );
  });

  test(
    'field number 0, a lone group end and a truncated field are refused',
    () {
      for (final bytes in ['00', '0c', '2202ff', '08', '12019b']) {
        expect(
          () => WireClientHello.parse(unhex(bytes)),
          _malformed,
          reason: bytes,
        );
      }
    },
  );
}
