import 'dart:math';
import 'dart:typed_data';

import 'package:redpanda_light_client/src/crypto/api/api.dart';

/// A reproducible [RandomSource]: `Random(seed)` drawn byte by byte with
/// `nextInt(256)`, the same way the production source draws from
/// `Random.secure()`. Not secure — tests only.
final class SeededRandomSource implements RandomSource {
  SeededRandomSource(int seed) : _random = Random(seed);

  final Random _random;

  @override
  Uint8List bytes(int count) {
    return Uint8List.fromList(
      List<int>.generate(count, (_) => _random.nextInt(256)),
    );
  }
}

/// Wraps a [RandomSource] and records every draw, so a test can pin the
/// number, order and sizes of the draws.
final class RecordingRandomSource implements RandomSource {
  RecordingRandomSource(this._inner);

  final RandomSource _inner;

  /// The bytes of every draw, in order.
  final List<Uint8List> draws = [];

  @override
  Uint8List bytes(int count) {
    final out = _inner.bytes(count);
    draws.add(Uint8List.fromList(out));
    return out;
  }
}
