/// The strict protobuf reader of `proto/`: every reading rule of the node, the
/// canonical writer and a fuzz run.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:redpanda_light_client/src/crypto/proto/proto.dart';
import 'package:test/test.dart';

import 'support/hex.dart';

List<int> _varint(int value) {
  var rest = value;
  final out = <int>[];
  while (rest & ~0x7f != 0) {
    out.add(rest & 0x7f | 0x80);
    rest >>>= 7;
  }
  return out..add(rest);
}

List<int> _tag(int field, int type) => _varint(field << 3 | type);

List<int> _number(int field, int value) => [
  ..._tag(field, 0),
  ..._varint(value),
];

List<int> _bytes(int field, List<int> value) => [
  ..._tag(field, 2),
  ..._varint(value.length),
  ...value,
];

/// [depth] groups of the unknown field 9, one inside the other.
List<int> _groups(int depth) => [
  for (var i = 0; i < depth; i++) ..._tag(9, 3),
  for (var i = 0; i < depth; i++) ..._tag(9, 4),
];

Map<String, dynamic> _vectors(String name) =>
    jsonDecode(
          File('test/crypto_core/vectors/redpandaj/$name').readAsStringSync(),
        )
        as Map<String, dynamic>;

/// The `{offset, delete, insert}` edits of a case, offsets into [input].
Uint8List _edited(List<int> input, List<dynamic> edits) {
  final out = <int>[];
  var at = 0;
  for (final edit in edits.cast<Map<String, dynamic>>()) {
    final offset = edit['offset'] as int;
    out
      ..addAll(input.sublist(at, offset))
      ..addAll(unhex(edit['insert'] as String));
    at = offset + edit['delete'] as int;
  }
  return Uint8List.fromList(out..addAll(input.sublist(at)));
}

/// Everything the codec judges of a `SignedKeyBundle`: envelope, block,
/// content and ids.
void _readSignedBundle(List<int> input) {
  final signed = WireSignedKeyBundle.parse(input);
  signatureBlock(signed.anchorSigs);
  final bundle = WireKeyBundle.parse(signed.bundle);
  for (final key in [...bundle.sigKeys, ...bundle.kemKeys]) {
    algId(key.algId);
  }
  bundle.suites.forEach(suiteId);
}

final _malformed = throwsA(isA<MalformedCryptoMessageException>());

final Map<String, Object Function(List<int>)> _parsers = {
  'KeyBundle': WireKeyBundle.parse,
  'SignedKeyBundle': WireSignedKeyBundle.parse,
  'CryptoPolicy': WireCryptoPolicy.parse,
  'SignedPolicy': WireSignedPolicy.parse,
  'SignatureBlock': parseSignatureBlock,
};

WireKeyBundle _bundle() => WireKeyBundle(
  identityTlv: [1, 2, 3],
  powNonce: List.filled(8, 7),
  seq: (1 << 53) + 1,
  notAfter: -1,
  sigKeys: [
    WireTypedKey(0x0201, [4, 5]),
    WireTypedKey(0, const []),
  ],
  kemKeys: [
    WireTypedKey(0x0181, [6]),
  ],
  suites: [0x0201, 0, 0x7f02],
);

WireCryptoPolicy _policy() => WireCryptoPolicy(
  rootProfile: 0x8001,
  epoch: 0x7fffffffffffffff,
  issuedAt: 5,
  rules: [
    WireSuiteRule(suiteId: 0x0111, state: 2, sunsetHint: 9),
    WireSuiteRule(suiteId: 0x0112),
  ],
  nodeSigSets: [
    [0x0201, 0x0203],
    [],
  ],
);

WireSignedPolicy _signedPolicy() => WireSignedPolicy(
  policy: _policy().encode(),
  rootSigs: [
    WireSignature(0x0201, List.filled(64, 1)),
    WireSignature(0x0210, List.filled(300, 2)),
  ],
);

WireSignedKeyBundle _signedBundle() => WireSignedKeyBundle(
  bundle: _bundle().encode(),
  anchorSigs: _signedPolicy().rootSigs,
);

void main() {
  group('rules of the wire', () {
    test('varints: at most 10 bytes, bits above 64 dropped', () {
      final ten = [..._tag(3, 0), ...List.filled(9, 0x80), 0x7f];
      expect(WireKeyBundle.parse(ten).seq, 1 << 63);
      final eleven = [..._tag(3, 0), ...List.filled(10, 0x80), 0];
      expect(() => WireKeyBundle.parse(eleven), _malformed);
      // also in a skipped field
      expect(
        () => WireKeyBundle.parse([..._tag(9, 0), ...List.filled(10, 0x80), 0]),
        _malformed,
      );
      expect(() => WireKeyBundle.parse([..._tag(3, 0), 0x80]), _malformed);
    });

    test('tags, lengths and uint32 values keep the low 32 bits', () {
      final high = 1 << 32;
      final bundle = WireKeyBundle.parse([
        ..._varint(high | (2 << 3 | 2)),
        ..._varint(high | 1),
        0xaa,
        ..._number(7, high | 0x0201),
        ..._number(5 + 100, 1),
      ]);
      expect(bundle.powNonce, [0xaa]);
      expect(bundle.suites, [0x0201]);
      expect(
        WireKeyBundle.parse(_number(7, 0xffffffff)).suites.single,
        0xffffffff,
      );
    });

    test('a length from 2^31 or beyond the input is malformed', () {
      for (final length in [0x80000000, 0xffffffff, 0x7fffffff, 2]) {
        expect(
          () => WireKeyBundle.parse([..._tag(1, 2), ..._varint(length), 0]),
          _malformed,
          reason: '$length',
        );
      }
    });

    test('field number 0, wire types 6 and 7 are malformed', () {
      expect(() => WireKeyBundle.parse([0x00, 0x00]), _malformed);
      expect(() => WireKeyBundle.parse(_varint(1 << 32)), _malformed);
      expect(() => WireKeyBundle.parse(_tag(9, 6)), _malformed);
      expect(() => WireKeyBundle.parse(_tag(9, 7)), _malformed);
    });

    test('fixed fields are skipped whole', () {
      final bundle = WireKeyBundle.parse([
        ..._tag(3, 1),
        ...List.filled(8, 1),
        ..._tag(4, 5),
        ...List.filled(4, 1),
        ..._number(3, 7),
      ]);
      expect((bundle.seq, bundle.notAfter), (7, 0));
      expect(
        () => WireKeyBundle.parse([..._tag(3, 1), ...List.filled(7, 1)]),
        _malformed,
      );
      expect(
        () => WireKeyBundle.parse([..._tag(3, 5), ...List.filled(3, 1)]),
        _malformed,
      );
    });

    test('a group is skipped as a whole and must end with its number', () {
      final bundle = WireKeyBundle.parse([
        ..._tag(9, 3),
        ..._number(3, 5),
        ..._tag(9, 4),
        ..._number(4, 6),
      ]);
      expect((bundle.seq, bundle.notAfter), (0, 6));
      expect(() => WireKeyBundle.parse(_tag(9, 4)), _malformed);
      expect(() => WireKeyBundle.parse(_tag(9, 3)), _malformed);
      expect(
        () => WireKeyBundle.parse([..._tag(9, 3), ..._tag(8, 4)]),
        _malformed,
      );
      // A group that ends outside the embedded message it started in.
      expect(
        () => WireKeyBundle.parse([..._bytes(5, _tag(9, 3)), ..._tag(9, 4)]),
        _malformed,
      );
    });

    test('100 levels of nesting are read, 101 are malformed', () {
      expect(WireKeyBundle.parse(_groups(100)).seq, 0);
      expect(() => WireKeyBundle.parse(_groups(101)), _malformed);
      // Embedded messages count: TypedKey is level 1, Signature level 2.
      expect(WireKeyBundle.parse(_bytes(5, _groups(99))).sigKeys, hasLength(1));
      expect(() => WireKeyBundle.parse(_bytes(5, _groups(100))), _malformed);
      expect(
        WireSignedKeyBundle.parse(_bytes(2, _bytes(1, _groups(98)))).anchorSigs,
        hasLength(1),
      );
      expect(
        () => WireSignedKeyBundle.parse(_bytes(2, _bytes(1, _groups(99)))),
        _malformed,
      );
      expect(() => WireKeyBundle.parse(_groups(100000)), _malformed);
    });

    test('another wire type makes a field unknown', () {
      final bundle = WireKeyBundle.parse([
        ..._number(1, 5),
        ..._bytes(3, [1]),
        ..._number(5, 1),
      ]);
      expect(bundle.identityTlv, isEmpty);
      expect(bundle.sigKeys, isEmpty);
      expect(bundle.seq, 0);
      final rule = WireCryptoPolicy.parse(
        _bytes(4, [
          ..._bytes(1, [1]),
          ..._bytes(2, [2]),
        ]),
      ).rules.single;
      expect((rule.suiteId, rule.state), (0, null));
    });

    test('the last occurrence of a single value counts', () {
      final bundle = WireKeyBundle.parse([
        ..._number(3, 1),
        ..._bytes(1, [1]),
        ..._number(3, 2),
        ..._bytes(1, [2]),
      ]);
      expect(bundle.seq, 2);
      expect(bundle.identityTlv, [2]);
    });

    test('repeated anchor_sigs fields are merged', () {
      List<int> block(int alg) => _bytes(2, _bytes(1, _number(1, alg)));
      final signed = WireSignedKeyBundle.parse([...block(1), ...block(2)]);
      expect([for (final s in signed.anchorSigs) s.algId], [1, 2]);
    });

    test('repeated numbers: packed, single and mixed, in order', () {
      final input = [
        ..._number(7, 1),
        ..._bytes(7, [2, 3]),
        ..._number(7, 4),
        ..._bytes(7, const []),
      ];
      expect(WireKeyBundle.parse(input).suites, [1, 2, 3, 4]);
      final set = _bytes(5, [
        ..._bytes(1, [2, 3]),
        ..._number(1, 1),
      ]);
      expect(WireCryptoPolicy.parse(set).nodeSigSets.single, [2, 3, 1]);
      // A varint that crosses the end of the packed field.
      expect(
        () => WireKeyBundle.parse([
          ..._bytes(7, [0x80]),
          1,
        ]),
        _malformed,
      );
    });

    test('the state of a rule: raw, the last one counts, absent is null', () {
      WireSuiteRule rule(List<int> body) =>
          WireCryptoPolicy.parse(_bytes(4, body)).rules.single;
      expect(rule(const []).state, isNull);
      expect(rule(_number(2, 0)).state, 0);
      expect(rule([..._number(2, 1), ..._number(2, 77)]).state, 77);
      expect(rule(_number(2, (1 << 32) | 4)).state, 4);
      expect(rule(_number(2, -1)).state, 0xffffffff);
      expect(rule([..._number(2, 3), ..._bytes(2, const [])]).state, 3);
    });
  });

  group('ids and signature blocks', () {
    test('an id above 0xFFFF is malformed only when it is translated', () {
      final bundle = WireKeyBundle.parse(_number(7, 0x10000));
      expect(bundle.suites, [0x10000]);
      expect(() => suiteId(bundle.suites.single), _malformed);
      expect(() => algId(-1), _malformed);
      expect(algIdValue(algId(0xffff)), 0xffff);
      expect(suiteIdValue(suiteId(0x0111)), 0x0111);
    });

    test('a block is strictly ascending', () {
      List<int> entry(int alg) => _bytes(1, _number(1, alg));
      expect(parseSignatureBlock([...entry(1), ...entry(2)]).entries.length, 2);
      for (final block in [
        [...entry(2), ...entry(1)],
        [...entry(1), ...entry(1)],
        entry(0x10000),
      ]) {
        expect(() => parseSignatureBlock(block), _malformed);
      }
    });

    test('a block is written and read back', () {
      final block = SignatureBlock([
        SignatureBlockEntry(algId(1), [1]),
        SignatureBlockEntry(algId(2), const []),
      ]);
      final wire = encodeSignatureBlock(block);
      expect(
        hex(wire),
        '0a050801120101'
        '0a020802',
      );
      expect(parseSignatureBlock(wire).toString(), block.toString());
    });
  });

  group('writing', () {
    test('canonical: default values left out, numbers packed', () {
      final empty = WireKeyBundle(
        identityTlv: const [],
        powNonce: const [],
        seq: 0,
        notAfter: 0,
        sigKeys: const [],
        kemKeys: const [],
        suites: const [],
      );
      expect(empty.encode(), isEmpty);
      expect(
        hex(
          WireSignedKeyBundle(bundle: const [], anchorSigs: const []).encode(),
        ),
        '1200',
      );
      expect(
        hex(
          WireCryptoPolicy(
            rootProfile: 1,
            epoch: -1,
            issuedAt: 0,
            rules: [WireSuiteRule(suiteId: 0, state: 0)],
            nodeSigSets: const [
              [1, 0x0203],
              [],
            ],
          ).encode(),
        ),
        '0801'
        '10ffffffffffffffffff01'
        '2200'
        '2a050a03018304'
        '2a00',
      );
    });

    test('what is written is read back', () {
      final bundle = WireKeyBundle.parse(_bundle().encode());
      expect(bundle.encode(), _bundle().encode());
      expect((bundle.seq, bundle.notAfter), ((1 << 53) + 1, -1));
      expect(bundle.suites, [0x0201, 0, 0x7f02]);
      expect(bundle.sigKeys.first.key, [4, 5]);
      final policy = WireCryptoPolicy.parse(_policy().encode());
      expect(policy.encode(), _policy().encode());
      expect([for (final r in policy.rules) r.state], [2, null]);
      expect(
        WireSignedPolicy.parse(_signedPolicy().encode()).encode(),
        _signedPolicy().encode(),
      );
      expect(
        WireSignedKeyBundle.parse(_signedBundle().encode()).encode(),
        _signedBundle().encode(),
      );
    });

    test('values do not change with the buffers of the caller', () {
      final input = _signedBundle().encode();
      final parsed = WireSignedKeyBundle.parse(input);
      final block = parseSignatureBlock(
        _bytes(1, [
          ..._number(1, 1),
          ..._bytes(2, [9]),
        ]),
      );
      input.fillRange(0, input.length, 0);
      expect(parsed.bundle, _bundle().encode());
      expect(parsed.anchorSigs.first.sig, List.filled(64, 1));
      expect(() => parsed.bundle[0] = 1, throwsUnsupportedError);
      expect(() => parsed.anchorSigs.first.sig[0] = 1, throwsUnsupportedError);
      expect(() => parsed.anchorSigs.clear(), throwsUnsupportedError);
      expect(block.entries.single.signature, [9]);
      final key = Uint8List.fromList([1]);
      final value = WireTypedKey(1, key);
      key[0] = 2;
      expect(value.key, [1]);
    });
  });

  group('vectors of the Java node', () {
    test('key bundles and policies are written back byte-equal', () {
      final bundles = _vectors('key-bundle.json')['bundles'] as List;
      for (final bundle in bundles) {
        final input = unhex(bundle['signedBundle'] as String);
        final signed = WireSignedKeyBundle.parse(input);
        expect(signed.encode(), input);
        // The second bundle holds an unknown field, which is not written.
        final content = WireKeyBundle.parse(signed.bundle).encode();
        expect(
          content,
          bundle == bundles.first
              ? signed.bundle
              : hasLength(lessThan(signed.bundle.length)),
        );
      }
      for (final policy in _vectors('policy.json')['policies'] as List) {
        final name = policy['name'] as String;
        final input = unhex(policy['signedPolicy'] as String);
        final signed = WireSignedPolicy.parse(input);
        expect(signed.encode(), input, reason: name);
        // These two carry unknown or repeated fields in their content.
        if (name != 'everything' && name != 'encoding') {
          expect(
            WireCryptoPolicy.parse(signed.policy).encode(),
            signed.policy,
            reason: name,
          );
        }
      }
    });

    test('the key bundle cases: the codec refuses exactly the MALFORMED '
        'ones', () {
      final file = _vectors('key-bundle.json');
      for (final entry in file['cases'] as List) {
        final bundle = (file['bundles'] as List)[entry['bundle'] as int];
        final input = _edited(
          unhex(bundle['signedBundle'] as String),
          entry['edits'] as List,
        );
        expect(
          () => _readSignedBundle(input),
          entry['reason'] == 'MALFORMED' ? _malformed : returnsNormally,
          reason: entry['name'] as String,
        );
      }
    });

    test('the envelope cases of the policy', () {
      final file = _vectors('policy.json');
      var cases = 0;
      for (final entry in file['cases'] as List) {
        final name = entry['name'] as String;
        // A missing policy is read as an empty one and refused later.
        if (!name.startsWith('envelope-') ||
            name == 'envelope-without-policy') {
          continue;
        }
        cases++;
        final base = (file['policies'] as List)[entry['policy'] as int];
        final input = _edited(
          unhex(base['signedPolicy'] as String),
          entry['edits'] as List,
        );
        expect(
          () => signatureBlock(WireSignedPolicy.parse(input).rootSigs),
          entry['expect'] == 'reject' ? _malformed : returnsNormally,
          reason: name,
        );
      }
      expect(cases, greaterThan(10));
    });
  });

  test('fuzz: damaged and truncated input ends in '
      'MalformedCryptoMessageException or a value', () {
    final random = Random(224);
    final seeds = <String, Uint8List>{
      'KeyBundle': _bundle().encode(),
      'SignedKeyBundle': _signedBundle().encode(),
      'CryptoPolicy': _policy().encode(),
      'SignedPolicy': _signedPolicy().encode(),
      'SignatureBlock': encodeSignatureBlock(
        signatureBlock(_signedPolicy().rootSigs),
      ),
    };
    var rejected = 0;
    var total = 0;
    void feed(String name, List<int> input) {
      total++;
      try {
        _parsers[name]!(input);
      } on MalformedCryptoMessageException {
        rejected++;
      }
      // Anything else (RangeError, FormatException, …) fails the test.
    }

    // Bytes that start tags, lengths and long varints.
    const special = [0x00, 0x03, 0x04, 0x07, 0x0a, 0x12, 0x80, 0xff];
    for (final MapEntry(key: name, value: seed) in seeds.entries) {
      for (var cut = 0; cut <= seed.length; cut++) {
        feed(name, seed.sublist(0, cut));
      }
      for (var i = 0; i < 3000; i++) {
        final input = [...seed];
        for (var edit = random.nextInt(4); edit >= 0; edit--) {
          final at = random.nextInt(input.length + 1);
          final byte = random.nextBool()
              ? special[random.nextInt(special.length)]
              : random.nextInt(256);
          switch (random.nextInt(4)) {
            case 0 when at < input.length:
              input[at] = byte;
            case 1 when at < input.length:
              input.removeAt(at);
            case 2:
              input.insert(at, byte);
            default:
              input.insertAll(at, [0xff, 0xff, 0xff, 0xff, byte & 0x7f]);
          }
        }
        for (final parser in _parsers.keys) {
          feed(parser, input);
        }
      }
      for (var i = 0; i < 1000; i++) {
        feed(name, [
          for (var j = random.nextInt(64); j > 0; j--) random.nextInt(256),
        ]);
      }
    }
    expect(total, greaterThan(20000));
    expect(rejected, greaterThan(total ~/ 4));
    expect(rejected, lessThan(total));
  });
}
