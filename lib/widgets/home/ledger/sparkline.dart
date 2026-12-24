import "dart:math" as math;

import "package:flutter/material.dart";

/// A bare trend line without axes, scaled to fill its box.
class Sparkline extends StatelessWidget {
  final List<double> samples;
  final Color color;
  final double strokeWidth;

  const Sparkline({
    super.key,
    required this.samples,
    required this.color,
    this.strokeWidth = 1.5,
  });

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: CustomPaint(
      size: Size.infinite,
      painter: _SparklinePainter(
        this,
        rtl: Directionality.of(context) == TextDirection.rtl,
      ),
    ),
  );
}

class _SparklinePainter extends CustomPainter {
  final Sparkline line;
  final bool rtl;

  const _SparklinePainter(this.line, {required this.rtl});

  @override
  void paint(Canvas canvas, Size size) {
    final List<double> samples = line.samples;
    if (samples.length < 2) return;

    final double lowest = samples.reduce(math.min);
    final double span = samples.reduce(math.max) - lowest;
    final double inset = line.strokeWidth + 2.0;

    final List<Offset> points = [
      for (final (int i, double value) in samples.indexed)
        Offset(
          inset +
              (size.width - inset * 2) *
                  (rtl
                      ? 1 - i / (samples.length - 1)
                      : i / (samples.length - 1)),
          // A balance that never moved sits in the middle.
          size.height -
              inset -
              (size.height - inset * 2) *
                  (span == 0 ? 0.5 : (value - lowest) / span),
        ),
    ];

    canvas
      ..drawPath(
        Path()..addPolygon(points, false),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = line.strokeWidth
          ..strokeJoin = StrokeJoin.round
          ..color = line.color,
      )
      ..drawCircle(
        points.last,
        line.strokeWidth + 1.0,
        Paint()..color = line.color,
      );
  }

  @override
  bool shouldRepaint(_SparklinePainter oldDelegate) =>
      line.samples != oldDelegate.line.samples ||
      line.color != oldDelegate.line.color ||
      line.strokeWidth != oldDelegate.line.strokeWidth ||
      rtl != oldDelegate.rtl;
}
