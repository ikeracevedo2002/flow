import "dart:math" as math;

import "package:flow/data/flow_timeline.dart";
import "package:flow/data/money.dart";
import "package:flow/data/spending_pace.dart";
import "package:flow/theme/theme.dart";
import "package:flow/widgets/general/money_text_builder.dart";
import "package:flow/widgets/home/ledger/timeline_axis.dart";
import "package:flutter/material.dart";

/// Running total of a period's spending against the period before it.
///
/// A dashed line continues to the projected total while the period is
/// ongoing. Hovering reveals exact amounts.
class PaceChart extends StatefulWidget {
  final SpendingPace pace;

  /// Name of the charted period, e.g. "December".
  final String label;
  final String? previousLabel;
  final String currency;

  const PaceChart({
    super.key,
    required this.pace,
    required this.label,
    required this.previousLabel,
    required this.currency,
  });

  @override
  State<PaceChart> createState() => _PaceChartState();
}

class _PaceChartState extends State<PaceChart> {
  static const double _height = 210.0;

  final ValueNotifier<int?> _hovered = ValueNotifier(null);

  @override
  void didUpdateWidget(PaceChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pace != widget.pace) _hovered.value = null;
  }

  @override
  void dispose() {
    _hovered.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final TextDirection direction = Directionality.of(context);
    final int last = widget.pace.timeline.steps.length - 1;

    return Column(
      crossAxisAlignment: .stretch,
      children: [
        ValueListenableBuilder(
          valueListenable: _hovered,
          builder: (context, hovered, _) =>
              _Legend(chart: widget, hovered: hovered),
        ),
        const SizedBox(height: 12.0),
        ExcludeSemantics(
          child: SizedBox(
            height: _height,
            child: LayoutBuilder(
              builder: (context, constraints) => MouseRegion(
                onHover: (event) {
                  final double x =
                      event.localPosition.dx / constraints.maxWidth;
                  final double progress = direction == TextDirection.rtl
                      ? 1 - x
                      : x;
                  _hovered.value = (progress * last).round().clamp(0, last);
                },
                onExit: (_) => _hovered.value = null,
                child: CustomPaint(
                  size: Size.infinite,
                  painter: _PacePainter(
                    pace: widget.pace,
                    hovered: _hovered,
                    direction: direction,
                    spendingColor: context.flowColors.expense,
                    inkColor: context.colorScheme.onSurface,
                    labelStyle: context.textTheme.labelSmall!.semi(context),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Totals of both periods, or their running totals at the [hovered] step.
class _Legend extends StatelessWidget {
  final PaceChart chart;
  final int? hovered;

  const _Legend({required this.chart, required this.hovered});

  @override
  Widget build(BuildContext context) {
    final SpendingPace pace = chart.pace;
    final FlowTimeline timeline = pace.timeline;
    final List<double>? previous = pace.previousCumulative;
    final int? hovered = this.hovered;

    return Row(
      spacing: 20.0,
      children: [
        Expanded(
          child: Row(
            spacing: 20.0,
            children: [
              Flexible(
                child: _LegendEntry(
                  label: chart.label,
                  amount: hovered == null
                      ? pace.total
                      : pace.cumulative.elementAtOrNull(hovered),
                  currency: chart.currency,
                  color: context.flowColors.expense,
                ),
              ),
              if (previous != null)
                Flexible(
                  child: _LegendEntry(
                    label: chart.previousLabel ?? "",
                    amount:
                        previous[math.min(
                          hovered ?? previous.length - 1,
                          previous.length - 1,
                        )],
                    currency: chart.currency,
                    color: context.colorScheme.onSurface.withAlpha(0x73),
                  ),
                ),
            ],
          ),
        ),
        if (hovered != null)
          Text(
            timelineStepLabel(timeline.steps[hovered].start, timeline.unit),
            style: context.textTheme.labelMedium,
          ),
      ],
    );
  }
}

class _LegendEntry extends StatelessWidget {
  final String label;

  /// `null` for days that are still to come.
  final double? amount;
  final String currency;
  final Color color;

  const _LegendEntry({
    required this.label,
    required this.amount,
    required this.currency,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final double? amount = this.amount;

    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 8.0,
      children: [
        Container(width: 16.0, height: 2.5, color: color),
        Flexible(
          child: Text(
            label,
            style: context.textTheme.labelMedium?.semi(context),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (amount != null)
          MoneyTextBuilder(
            money: Money(amount, currency),
            builder: (context, text, _) =>
                Text(text, style: context.textTheme.labelMedium),
          )
        else
          Text("–", style: context.textTheme.labelMedium),
      ],
    );
  }
}

class _PacePainter extends CustomPainter {
  final SpendingPace pace;
  final ValueNotifier<int?> hovered;
  final TextDirection direction;
  final Color spendingColor;
  final Color inkColor;
  final TextStyle labelStyle;

  _PacePainter({
    required this.pace,
    required this.hovered,
    required this.direction,
    required this.spendingColor,
    required this.inkColor,
    required this.labelStyle,
  }) : super(repaint: hovered);

  static const double _topPadding = 6.0;

  int get _last => pace.timeline.steps.length - 1;

  double _x(int index, double width) {
    final double progress = _last == 0 ? 0.0 : index / _last;
    return width * (direction == TextDirection.rtl ? 1 - progress : progress);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final double bottom = size.height - kTimelineAxisHeight;
    final double peak = [
      pace.total,
      pace.projected ?? 0.0,
      pace.previousCumulative?.last ?? 0.0,
    ].reduce(math.max);

    Offset at(int index, double value) => Offset(
      _x(index, size.width),
      bottom - (peak > 0 ? value / peak : 0.0) * (bottom - _topPadding),
    );

    final List<Offset> current = [
      for (final (int i, double value) in pace.cumulative.indexed) at(i, value),
    ];
    final Offset tip = current.last;

    if (pace.previousCumulative case List<double> previous) {
      // Months differ in length, so the longer one is cut at the edge.
      _paintLine(
        canvas,
        [
          for (final (int i, double value) in previous.take(_last + 1).indexed)
            at(i, value),
        ],
        inkColor.withAlpha(0x73),
        1.5,
      );
    }

    canvas.drawPath(
      Path()..addPolygon([
        Offset(current.first.dx, bottom),
        ...current,
        Offset(tip.dx, bottom),
      ], true),
      Paint()..color = spendingColor.withAlpha(0x1f),
    );
    _paintLine(canvas, current, spendingColor, 2.5);

    if (pace.projected case double projected when _last > 0) {
      _paintDashes(canvas, tip, at(_last, projected), spendingColor);
    }

    canvas.drawLine(
      Offset(0.0, bottom),
      Offset(size.width, bottom),
      Paint()..color = inkColor,
    );
    paintTimelineAxis(
      canvas,
      size,
      timeline: pace.timeline,
      positionOf: (index) => _x(index, size.width),
      direction: direction,
      style: labelStyle,
    );

    if (pace.ongoing) {
      canvas.drawCircle(tip, 4.0, Paint()..color = spendingColor);
    }
    if (hovered.value case int index when index <= _last) {
      final double x = _x(index, size.width).clamp(0.5, size.width - 0.5);
      canvas.drawLine(
        Offset(x, 0.0),
        Offset(x, bottom),
        Paint()..color = inkColor.withAlpha(0x99),
      );
    }
  }

  void _paintLine(
    Canvas canvas,
    List<Offset> points,
    Color color,
    double width,
  ) => canvas.drawPath(
    Path()..addPolygon(points, false),
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeJoin = StrokeJoin.round
      ..color = color,
  );

  void _paintDashes(Canvas canvas, Offset from, Offset to, Color color) {
    final Offset delta = to - from;
    final double length = delta.distance;
    if (length == 0) return;

    final Offset direction = delta / length;
    final Paint paint = Paint()
      ..color = color
      ..strokeWidth = 1.5;
    for (double d = 8.0; d < length; d += 8.0) {
      canvas.drawLine(
        from + direction * d,
        from + direction * math.min(d + 4.0, length),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_PacePainter oldDelegate) =>
      pace != oldDelegate.pace ||
      direction != oldDelegate.direction ||
      spendingColor != oldDelegate.spendingColor ||
      inkColor != oldDelegate.inkColor ||
      labelStyle != oldDelegate.labelStyle;
}
