import 'dart:typed_data';

import '../api/api.dart';

/// The 32-byte identity of an anchor; every trust comparison uses all of it.
final class Fingerprint {
  static const int length = 32;

  final Uint8List _bytes;

  /// Copies [bytes]; throws [ArgumentError] unless there are [length].
  Fingerprint(List<int> bytes) : _bytes = Uint8List.fromList(bytes) {
    if (_bytes.length != length) {
      throw ArgumentError('a fingerprint has $length bytes: ${_bytes.length}');
    }
  }

  /// An unmodifiable view.
  Uint8List get bytes => _bytes.asUnmodifiableView();

  @override
  bool operator ==(Object other) =>
      other is Fingerprint && constantTimeEquals(_bytes, other._bytes);

  @override
  int get hashCode => Object.hashAll(_bytes);

  /// The first 8 bytes in hex, for logs.
  @override
  String toString() => [
    for (final byte in _bytes.take(8)) byte.toRadixString(16).padLeft(2, '0'),
  ].join();
}
