import 'dart:math';
import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/suite/suite.dart';
import 'package:redpanda_light_client/src/network/v24/frame_reader.dart';
import 'package:redpanda_light_client/src/network/v24/frame_type.dart';
import 'package:test/test.dart';

Frame? _next(
  FrameReader reader, {
  bool Function(int type)? accepts,
  int minLength = 0,
}) => reader.next(
  accepts: accepts ?? (_) => true,
  maxLength: (type) => HandshakeType.includes(type)
      ? HandshakeType.maxLength(type, StandardSuites.handshakeLimits)
      : Command24.receiveLimit(type),
  minLength: (_) => minLength,
);

/// The header of a frame, without its body.
Uint8List _header(int type, int length) {
  final header = Uint8List(5)..[0] = type;
  ByteData.sublistView(header).setUint32(1, length);
  return header;
}

Matcher _refused(FrameFault fault) =>
    throwsA(isA<FrameException>().having((e) => e.fault, 'fault', fault));

void main() {
  final frames = <Frame>[
    (type: 5, body: Uint8List(0)),
    (type: 0x23, body: Uint8List.fromList(List.generate(700, (i) => i & 0xff))),
    (type: 153, body: Uint8List.fromList([1, 2, 3])),
    (type: 6, body: Uint8List(16)),
  ];
  final stream = [
    for (final frame in frames) ...frameBytes(frame.type, frame.body),
  ];

  /// Feeds the stream in [pieces] and takes out every frame after each.
  void expectFrames(Iterable<List<int>> pieces) {
    final reader = FrameReader();
    final read = <Frame>[];
    for (final piece in pieces) {
      reader.feed(piece);
      for (var frame = _next(reader); frame != null; frame = _next(reader)) {
        read.add(frame);
      }
    }
    expect(reader.buffered, 0);
    expect(
      [
        for (final f in read) [f.type, f.body],
      ],
      [
        for (final f in frames) [f.type, f.body],
      ],
    );
  }

  test('a split at any byte yields the same frames', () {
    for (var at = 0; at <= stream.length; at++) {
      expectFrames([stream.sublist(0, at), stream.sublist(at)]);
    }
    expectFrames([
      for (final byte in stream) [byte],
    ]);
    final random = Random(1);
    for (var run = 0; run < 200; run++) {
      var rest = stream;
      final pieces = <List<int>>[];
      while (rest.isNotEmpty) {
        final length = min(rest.length, random.nextInt(40));
        pieces.add(rest.sublist(0, length));
        rest = rest.sublist(length);
      }
      expectFrames(pieces);
    }
  });

  test('takes the limit of each type and refuses one byte more', () {
    final limits = {
      0x20: 4096,
      0x21: 4096,
      0x22: 49152,
      0x23: 65536,
      0x24: 4096,
      0x25: 65536,
      0x26: 4096,
      0x27: 49152,
      for (final command in Command24.values)
        command.byte: Command24.receiveLimit(command.byte),
      0xFE: 65536,
    };
    for (final MapEntry(key: type, value: limit) in limits.entries) {
      final reader = FrameReader()..feed(frameBytes(type, Uint8List(limit)));
      expect(_next(reader)!.body, hasLength(limit), reason: '$type');
      // Judged at the header, before any byte of the body.
      final long = FrameReader()..feed(_header(type, limit + 1));
      expect(() => _next(long), _refused(FrameFault.tooLong), reason: '$type');
    }
    final huge = FrameReader()..feed(_header(5, 0xFFFFFFFF));
    expect(() => _next(huge), _refused(FrameFault.tooLong));
  });

  test('judges type and smallest length at the header', () {
    final other = FrameReader()..feed(_header(9, 100));
    expect(
      () => _next(other, accepts: (type) => type == 5),
      _refused(FrameFault.unexpectedType),
    );
    // The type comes first: no limit is asked for one that is not accepted.
    for (final length in [0, 0xFFFFFFFF]) {
      final both = FrameReader()..feed(_header(9, length));
      expect(
        () => _next(both, accepts: (type) => type == 5, minLength: 16),
        _refused(FrameFault.unexpectedType),
      );
    }
    final short = FrameReader()..feed(_header(5, 15));
    expect(() => _next(short, minLength: 16), _refused(FrameFault.tooShort));
  });

  test('grows by doubling and gives back what a large frame has used', () {
    final bytes = FrameReader();
    final sizes = <int>{};
    for (var i = 0; i < 4096; i++) {
      bytes.feed(const [0]);
      sizes.add(bytes.capacity);
    }
    // 1, 2, 4, ... 4096
    expect(sizes, hasLength(13));

    final large = FrameReader()
      ..feed([...frameBytes(0x23, Uint8List(65536)), 5, 0]);
    expect(_next(large)!.body, hasLength(65536));
    expect(large.buffered, 2);
    expect(large.capacity, 2);
  });

  test('judges the next header only when asked for it', () {
    final reader = FrameReader()
      ..feed([...frameBytes(5, const []), ...frameBytes(9, const [])]);
    final asked = <int>[];
    bool accepts(int type) {
      asked.add(type);
      return type == 5;
    }

    expect(_next(reader, accepts: accepts)!.type, 5);
    expect(asked, [5]);
    expect(
      () => _next(reader, accepts: accepts),
      _refused(FrameFault.unexpectedType),
    );
  });

  test('stays unusable after a refused header', () {
    final reader = FrameReader()..feed(_header(5, 65));
    expect(() => _next(reader), _refused(FrameFault.tooLong));
    reader.feed(frameBytes(5, const []));
    expect(reader.buffered, 0);
    expect(() => _next(reader), _refused(FrameFault.tooLong));
  });
}
