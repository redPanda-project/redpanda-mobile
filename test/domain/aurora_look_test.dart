import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:redpanda/domain/aurora_look.dart';

/// Linear light as seen with a full lack of one kind of cone (Machado 2009).
const _sight = <String, List<List<double>>>{
  'full sight': [
    [1, 0, 0],
    [0, 1, 0],
    [0, 0, 1],
  ],
  'no red': [
    [0.152286, 1.052583, -0.204868],
    [0.114503, 0.786281, 0.099216],
    [-0.003882, -0.048116, 1.051998],
  ],
  'no green': [
    [0.367322, 0.860646, -0.227968],
    [0.280085, 0.672501, 0.047413],
    [-0.011820, 0.042940, 0.968881],
  ],
  'no blue': [
    [1.255528, -0.076749, -0.178779],
    [-0.078411, 0.930809, 0.147602],
    [0.004733, 0.691367, 0.303900],
  ],
};

/// About what the picture shows on average, as linear light.
List<double> _average(AuroraPalette p) => [
  for (var i = 0; i < 3; i++)
    pow(
      1 -
          exp(
            -1.16 * (1.6 * p.first[i] + p.second[i] + 0.9 * p.third[i]) / 3.5,
          ),
      2.2,
    ).toDouble(),
];

List<double> _lab(List<double> c) {
  double f(double t) =>
      t > 0.008856 ? pow(t, 1 / 3).toDouble() : 7.787 * t + 16 / 116;
  final [r, g, b] = c;
  final x = f((0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.9505);
  final y = f(0.2126 * r + 0.7152 * g + 0.0722 * b);
  final z = f((0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.089);
  return [116 * y - 16, 500 * (x - y), 200 * (y - z)];
}

void main() {
  for (final MapEntry(key: name, value: matrix) in _sight.entries) {
    test('the palettes are far apart with $name', () {
      final seen = [
        for (final palette in AuroraLook.palettes)
          _lab([
            for (final row in matrix)
              [
                for (final (i, light) in _average(palette).indexed)
                  row[i] * light,
              ].reduce((a, b) => a + b).clamp(0.0, 1.0),
          ]),
      ];
      for (var a = 0; a < seen.length; a++) {
        for (var b = a + 1; b < seen.length; b++) {
          final distance = sqrt(
            [
              for (var i = 0; i < 3; i++) pow(seen[a][i] - seen[b][i], 2),
            ].reduce((x, y) => x + y),
          );
          expect(distance, greaterThan(20), reason: 'palettes $a and $b');
        }
      }
    });
  }

  test('the same bytes give the same light, others another one', () {
    final a = AuroraLook.from([7, 1, 2, 3, 4]);
    final b = AuroraLook.from([7, 1, 2, 3, 4]);
    expect((a.palette, a.seedX, a.seedY), (b.palette, b.seedX, b.seedY));
    expect(AuroraLook.from([8, 1, 2, 3, 4]).palette, isNot(a.palette));
    expect(AuroraLook.from([7, 9, 2, 3, 4]).seedX, isNot(a.seedX));
    expect(AuroraLook.from([7, 1, 2, 9, 4]).seedY, isNot(a.seedY));
  });

  test('every byte is taken', () {
    for (final value in [0, 255]) {
      final look = AuroraLook.from(List.filled(16, value));
      expect(look.seedX, inInclusiveRange(0, 10));
      expect(look.seedY, inInclusiveRange(0, 10));
    }
  });
}
