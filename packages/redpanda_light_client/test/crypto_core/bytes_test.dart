import 'dart:isolate';
import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/api/api.dart';
import 'package:test/test.dart';

/// The pure byte helpers of `api/bytes.dart` and the id value types.
void main() {
  group('constantTimeEquals', () {
    test('equal, different content, different length', () {
      expect(constantTimeEquals([1, 2, 3], [1, 2, 3]), isTrue);
      expect(constantTimeEquals([1, 2, 3], [1, 2, 4]), isFalse);
      expect(constantTimeEquals([1, 2], [1, 2, 3]), isFalse);
      expect(constantTimeEquals([1, 2, 3], [1, 2]), isFalse);
      expect(constantTimeEquals(const [], const []), isTrue);
      expect(constantTimeEquals(const [], [0]), isFalse);
    });

    test('a difference in any position is found', () {
      final a = Uint8List.fromList(List<int>.generate(32, (i) => i));
      for (var i = 0; i < a.length; i++) {
        final b = Uint8List.fromList(a)..[i] ^= 0x80;
        expect(constantTimeEquals(a, b), isFalse, reason: 'byte $i');
      }
    });

    test('compares typed and plain lists by value', () {
      expect(constantTimeEquals(Uint8List.fromList([9, 8]), [9, 8]), isTrue);
    });
  });

  group('compareUnsigned', () {
    test('sorts byte-wise like Java Arrays.compareUnsigned', () {
      expect(compareUnsigned([0x00], [0xff]), lessThan(0));
      expect(compareUnsigned([0xff], [0x00]), greaterThan(0));
      expect(compareUnsigned([1, 2], [1, 2]), 0);
      expect(compareUnsigned([1], [1, 0]), lessThan(0));
      expect(compareUnsigned([1, 0], [1]), greaterThan(0));
      expect(compareUnsigned(const [], const []), 0);
      expect(compareUnsigned(const [], [0]), lessThan(0));
    });

    test('0x80 and above sort after 0x7f (unsigned, not signed)', () {
      expect(compareUnsigned([0x7f], [0x80]), lessThan(0));
      expect(compareUnsigned([1, 0x80], [1, 0x7f]), greaterThan(0));
    });

    test('the first differing byte decides, not the length', () {
      expect(compareUnsigned([2], [1, 0xff, 0xff]), greaterThan(0));
    });
  });

  group('AlgId', () {
    test('equality and hash are by value', () {
      expect(const AlgId(0x0181), AlgId(0x0181));
      expect(const AlgId(0x0181).hashCode, AlgId(0x0181).hashCode);
      expect(const AlgId(0x0181), isNot(const AlgId(0x0101)));
      expect({const AlgId(1): 'a'}[AlgId(1)], 'a');
    });

    test('codec: big-endian u16 through writeTo/readFrom', () {
      final out = BytesBuilder();
      const AlgId(0x0181).writeTo(out);
      const AlgId(0xFFFE).writeTo(out);
      final bytes = out.toBytes();
      expect(bytes, [0x01, 0x81, 0xFF, 0xFE]);
      expect(AlgId.readFrom(bytes), const AlgId(0x0181));
      expect(AlgId.readFrom(bytes, 2), const AlgId(0xFFFE));
      expect(const AlgId(0x0401).toBytes(), [0x04, 0x01]);
    });

    test('readFrom rejects a short buffer', () {
      expect(() => AlgId.readFrom([1]), throwsFormatException);
      expect(() => AlgId.readFrom([1, 2, 3], 2), throwsFormatException);
      expect(() => AlgId.readFrom([1, 2], -1), throwsFormatException);
    });

    test('fromWire takes a u16; anything else is an unknown id', () {
      expect(AlgId.fromWire(0), const AlgId(0));
      expect(AlgId.fromWire(0xFFFF), const AlgId(0xFFFF));
      expect(SuiteId.fromWire(0x0111), const SuiteId(0x0111));
      final unknownId = throwsA(isA<UnknownCryptoIdException>());
      for (final value in [-1, 0x10000, 0x10181, 0xFFFFFFFF]) {
        expect(() => AlgId.fromWire(value), unknownId, reason: '$value');
        expect(() => SuiteId.fromWire(value), unknownId, reason: '$value');
      }
    });

    test('is not equal to a SuiteId of the same value', () {
      expect(const AlgId(0x0101) == (const SuiteId(0x0101) as Object), isFalse);
    });

    test('prints as hex', () {
      expect(const AlgId(0x0181).toString(), '0x0181');
    });
  });

  group('SuiteId', () {
    test('equality, hash and codec', () {
      expect(const SuiteId(0x0201), SuiteId(0x0201));
      expect(const SuiteId(0x0201).hashCode, SuiteId(0x0201).hashCode);
      expect(const SuiteId(0x0201), isNot(const SuiteId(0x0301)));
      final out = BytesBuilder();
      const SuiteId(0x0301).writeTo(out);
      expect(out.toBytes(), [0x03, 0x01]);
      expect(SuiteId.readFrom([0, 0x02, 0x01], 1), const SuiteId(0x0201));
      expect(() => SuiteId.readFrom([1]), throwsFormatException);
      expect(const SuiteId(0x0101).toString(), '0x0101');
    });

    test('the high byte is the layer', () {
      // 0x0100 is L-P23, the LINK row of phase 1: the layer comes from the
      // high byte alone, whatever the low byte (spec §2.3).
      expect(const SuiteId(0x0100).layer, Layer.link);
      expect(const SuiteId(0x0100).isTestOnly, isFalse);
      expect(const SuiteId(0x0100).toString(), '0x0100');
      expect(const SuiteId(0x0101).layer, Layer.link);
      expect(const SuiteId(0x01FF).layer, Layer.link);
      expect(const SuiteId(0x0121).layer, Layer.link);
      expect(const SuiteId(0x0201).layer, Layer.onion);
      expect(const SuiteId(0x0301).layer, Layer.e2e);
      expect(Layer.link.code, 0x01);
      expect(Layer.onion.code, 0x02);
      expect(Layer.e2e.code, 0x03);
    });

    test('an id without a layer in the high byte throws; 0xFF00–0xFFFF is '
        'test-only', () {
      final unknownId = throwsA(isA<UnknownCryptoIdException>());
      expect(() => const SuiteId(0x0001).layer, unknownId);
      expect(() => const SuiteId(0x0401).layer, unknownId);
      expect(() => const SuiteId(0xFF01).layer, unknownId);
      expect(const SuiteId(0xFF00).isTestOnly, isTrue);
      expect(const SuiteId(0xFFFF).isTestOnly, isTrue);
      expect(const SuiteId(0xFE01).isTestOnly, isFalse);
      expect(const SuiteId(0x0101).isTestOnly, isFalse);
    });
  });

  group('key handles', () {
    test('toString never prints key bytes', () {
      final bytes = Uint8List.fromList([0xde, 0xad, 0xbe, 0xef]);
      final text = [
        PrivateKey(const AlgId(0x0201), bytes).toString(),
        PublicKey(const AlgId(0x0201), bytes).toString(),
      ].join(' ');
      expect(text, contains('0x0201'));
      expect(text, contains('4 bytes'));
      expect(text.toLowerCase(), isNot(contains('de')));
      expect(text, isNot(contains('222')));
    });

    // Review finding 2-8.
    test('bytes is an unmodifiable view of the same content', () {
      final source = Uint8List.fromList([1, 2, 3, 4]);
      for (final Uint8List view in [
        PublicKey(const AlgId(0x0181), source).bytes,
        PrivateKey(const AlgId(0x0181), source).bytes,
      ]) {
        expect(view, [1, 2, 3, 4]);
        expect(view, isA<Uint8List>());
        expect(() => view[0] = 9, throwsUnsupportedError);
        expect(() => view.setRange(0, 1, [9]), throwsUnsupportedError);
        expect(() => view.fillRange(0, 4, 0), throwsUnsupportedError);
        expect(
          () => view.buffer.asUint8List()[0] = 9,
          throwsUnsupportedError,
          reason: 'not through the buffer either',
        );
        // What holders do with it keeps working.
        expect(Uint8List.fromList(view), [1, 2, 3, 4]);
        expect(view.sublist(1, 3), [2, 3]);
        expect((BytesBuilder()..add(view)).toBytes(), [1, 2, 3, 4]);
        expect(Uint8List(4)..setRange(0, 4, view), [1, 2, 3, 4]);
      }
      expect(source, [1, 2, 3, 4]);
    });

    test('a key pair and its byte views cross an isolate boundary', () async {
      final pair = await Isolate.run(
        () => CryptoKeyPair(
          privateKey: PrivateKey(
            const AlgId(0x0181),
            Uint8List.fromList([1, 2, 3]),
          ),
          publicKey: PublicKey(
            const AlgId(0x0181),
            Uint8List.fromList([4, 5, 6]),
          ),
        ),
      );
      expect(pair.privateKey.bytes, [1, 2, 3]);
      expect(pair.publicKey.bytes, [4, 5, 6]);
      expect(pair.publicKey.alg, const AlgId(0x0181));
      expect(() => pair.privateKey.bytes[0] = 9, throwsUnsupportedError);

      // The view itself is sendable too (protocol code hands `key.bytes` on).
      final view = pair.publicKey.bytes;
      final echoed = await Isolate.run(() => view);
      expect(echoed, [4, 5, 6]);
      final port = ReceivePort();
      await Isolate.spawn((SendPort to) => to.send(view), port.sendPort);
      expect(await port.first, [4, 5, 6]);
    });

    test('latin1Bytes encodes one byte per char', () {
      expect(latin1Bytes('abc'), [0x61, 0x62, 0x63]);
      expect(latin1Bytes(''), isEmpty);
      expect(latin1Bytes('ÿ'), [0xff]);
      expect(() => latin1Bytes('Ā'), throwsArgumentError);
    });
  });
}
