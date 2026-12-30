/// Three colours of northern lights, each red, green and blue from 0 to 1.
typedef AuroraPalette = ({
  List<double> first,
  List<double> second,
  List<double> third,
});

/// How the light of one chat looks: the same bytes give the same picture on
/// both phones. It is decoration; what gets compared are the words.
class AuroraLook {
  final AuroraPalette palette;

  /// Where and how the curtains bend, each from 0 to 10.
  final double seedX;
  final double seedY;

  const AuroraLook(this.palette, this.seedX, this.seedY);

  /// While there is nothing to compare yet: the same for everybody.
  static const waiting = AuroraLook(
    (
      first: [0.35, 0.55, 0.75],
      second: [0.30, 0.45, 0.80],
      third: [0.45, 0.45, 0.75],
    ),
    1.7,
    4.2,
  );

  /// Few and far apart, so that they can also be told apart with a weakness
  /// for red, green or blue.
  static const palettes = <AuroraPalette>[
    // green
    (
      first: [0.06, 0.80, 0.30],
      second: [0.05, 0.62, 0.45],
      third: [0.30, 0.85, 0.20],
    ),
    // magenta
    (
      first: [0.95, 0.20, 0.55],
      second: [0.62, 0.16, 0.85],
      third: [1.00, 0.38, 0.40],
    ),
    // ice
    (
      first: [0.70, 0.92, 1.00],
      second: [0.85, 0.95, 1.00],
      third: [0.55, 0.78, 1.00],
    ),
    // gold
    (
      first: [1.00, 0.72, 0.10],
      second: [1.00, 0.52, 0.08],
      third: [0.95, 0.85, 0.35],
    ),
    // dark red
    (
      first: [0.60, 0.03, 0.08],
      second: [0.42, 0.02, 0.14],
      third: [0.70, 0.08, 0.05],
    ),
    // blue
    (
      first: [0.05, 0.18, 1.00],
      second: [0.10, 0.08, 0.85],
      third: [0.05, 0.38, 0.95],
    ),
  ];

  /// From at least five random bytes.
  factory AuroraLook.from(List<int> bytes) => AuroraLook(
    palettes[bytes[0] % palettes.length],
    (bytes[1] << 8 | bytes[2]) / 0xffff * 10,
    (bytes[3] << 8 | bytes[4]) / 0xffff * 10,
  );
}
