import 'dart:math';
import 'dart:typed_data';

import '../api/api.dart';

/// [RandomSource] over `dart:math`'s `Random.secure()`.
final class SecureRandomSource implements RandomSource {
  final Random _random;

  SecureRandomSource() : _random = Random.secure();

  @override
  Uint8List bytes(int count) {
    return Uint8List.fromList(
      List<int>.generate(count, (_) => _random.nextInt(256)),
    );
  }
}
