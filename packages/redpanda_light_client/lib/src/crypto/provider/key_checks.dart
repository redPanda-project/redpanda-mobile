import '../api/api.dart';

/// Shared argument checks of the key-pair adapters.

/// Only label `''` is defined: the seed is the private key itself. The
/// per-algorithm seed expansion for other labels is not specified yet.
void checkDeriveArguments(
  List<int> seed,
  String label,
  int seedLength,
  String what,
) {
  if (label.isNotEmpty) {
    throw ArgumentError.value(
      label,
      'label',
      'no seed expansion is defined for a non-empty label',
    );
  }
  if (seed.length != seedLength) {
    throw ArgumentError.value(
      seed.length,
      'seed',
      '$what must be $seedLength bytes',
    );
  }
}

void checkLength(List<int> bytes, int length, String what) {
  if (bytes.length != length) {
    throw ArgumentError.value(
      bytes.length,
      'bytes',
      '$what must be $length bytes',
    );
  }
}

void checkAlg(AlgId actual, AlgId expected, String what) {
  if (actual != expected) {
    throw ArgumentError('$what belongs to $actual, expected $expected');
  }
}
