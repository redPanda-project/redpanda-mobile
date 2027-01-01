import 'dart:math';
import 'dart:ui' show PathMetric;

import 'package:material_ui/material_ui.dart';

/// The drawn part of the picture: lines and dashed borders. Where they run is
/// read from the widgets they join, so nothing is placed by hand.

enum LineKind { strong, plain, pale, idle, missing, receipt, push }

enum LineShape {
  /// From the top of the lower one to the bottom of the upper one.
  up,

  /// From a mailbox up to the contact. It bends right below the contact, so
  /// that the gap beside the middle stays free for a few words.
  fan,

  /// A returning receipt: out of [WayLine.from] and down to the left side of
  /// [WayLine.to].
  fromCard,

  /// The same past other blocks: out of its side and down the margin.
  fromBlock,
  fromContact,

  /// Between the sides of two boxes.
  across,

  /// The dashed border of [WayLine.from].
  border,
}

class WayLine {
  final GlobalKey from;
  final GlobalKey? to;
  final LineShape shape;
  final LineKind kind;

  /// Where in the one motion this line is drawn, both 0 to 1.
  final double start;
  final double end;

  const WayLine(
    this.from,
    this.to,
    this.kind, {
    this.shape = LineShape.up,
    this.start = 0,
    this.end = 1,
  });
}

class WayLinesPainter extends CustomPainter {
  final List<WayLine> lines;

  /// The box the painter covers.
  final GlobalKey area;
  final Animation<double> motion;
  final Color accent;
  final Color soft;
  final Color idle;

  WayLinesPainter({
    required this.lines,
    required this.area,
    required this.motion,
    required this.accent,
    required this.soft,
    required this.idle,
  }) : super(repaint: motion);

  @override
  void paint(Canvas canvas, Size size) {
    final root = area.currentContext?.findRenderObject();
    if (root == null) return;
    Rect? rect(GlobalKey? key) {
      final box = key?.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.attached || !box.hasSize) return null;
      return box.localToGlobal(Offset.zero, ancestor: root) & box.size;
    }

    for (final line in lines) {
      final from = rect(line.from);
      final to = rect(line.to);
      if (from == null || (line.shape != LineShape.border && to == null)) {
        continue;
      }
      final progress = ((motion.value - line.start) / (line.end - line.start))
          .clamp(0.0, 1.0);
      if (progress == 0) continue;
      _draw(canvas, _path(line.shape, from, to), line.kind, progress);
    }
  }

  Path _path(LineShape shape, Rect from, Rect? to) {
    final path = Path();
    switch (shape) {
      case LineShape.border:
        path.addRRect(
          RRect.fromRectAndRadius(
            from.deflate(0.75),
            const Radius.circular(14),
          ),
        );
      case LineShape.across:
        path
          ..moveTo(from.left, from.center.dy)
          ..lineTo(to!.right, from.center.dy);
      case LineShape.up:
        final a = from.topCenter;
        final b = to!.bottomCenter;
        final mid = (a.dy + b.dy) / 2;
        path
          ..moveTo(a.dx, a.dy)
          ..cubicTo(a.dx, mid, b.dx, mid, b.dx, b.dy);
      case LineShape.fan:
        final a = from.topCenter;
        final b = to!.bottomCenter;
        final bend = min(a.dy, b.dy + 22);
        path
          ..moveTo(a.dx, a.dy)
          ..lineTo(a.dx, bend)
          ..cubicTo(a.dx, b.dy + 6, b.dx, b.dy + 16, b.dx, b.dy);
      case LineShape.fromCard:
        final end = to!.centerLeft.translate(0, -6);
        // A narrow card can begin further in than the message.
        if (end.dx - 14 < from.left) {
          _elbow(path, from.centerLeft, max(9, end.dx - 14), end);
        } else {
          final x = min(from.left + 7, end.dx - 14);
          _elbow(path, Offset(x, from.bottom), x, end);
        }
      case LineShape.fromBlock:
        _elbow(path, from.centerLeft, 9, to!.centerLeft.translate(0, -6));
      case LineShape.fromContact:
        _elbow(path, from.centerLeft, 3, to!.centerLeft.translate(0, 6));
    }
    return path;
  }

  /// From [start] to the column at [x], down and right to [end].
  void _elbow(Path path, Offset start, double x, Offset end) {
    final r = min(18.0, max(0.0, end.dx - x));
    path.moveTo(start.dx, start.dy);
    if (start.dx > x) {
      // Never further right than where it starts.
      final turn = min(r, start.dx - x);
      path
        ..lineTo(x + turn, start.dy)
        ..quadraticBezierTo(x, start.dy, x, start.dy + turn);
    }
    path
      ..lineTo(x, end.dy - r)
      ..quadraticBezierTo(x, end.dy, x + r, end.dy)
      ..lineTo(end.dx, end.dy);
  }

  void _draw(Canvas canvas, Path path, LineKind kind, double progress) {
    final (color, width, dash, gap) = switch (kind) {
      LineKind.strong => (accent, 2.5, 0.0, 0.0),
      LineKind.plain => (accent.withValues(alpha: 0.65), 1.8, 0.0, 0.0),
      LineKind.pale => (accent.withValues(alpha: 0.3), 1.5, 0.0, 0.0),
      LineKind.idle => (idle, 2.0, 0.0, 0.0),
      LineKind.missing => (soft.withValues(alpha: 0.7), 1.5, 5.0, 4.0),
      LineKind.receipt => (soft, 1.8, 0.5, 5.0),
      LineKind.push => (soft.withValues(alpha: 0.5), 1.5, 4.0, 4.0),
    };
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = width;
    for (final PathMetric metric in path.computeMetrics()) {
      final length = metric.length * progress;
      if (dash == 0) {
        canvas.drawPath(metric.extractPath(0, length), paint);
        continue;
      }
      for (var at = 0.0; at < length; at += dash + gap) {
        canvas.drawPath(metric.extractPath(at, min(at + dash, length)), paint);
      }
    }
  }

  @override
  bool shouldRepaint(WayLinesPainter old) => true;
}
