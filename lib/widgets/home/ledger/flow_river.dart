import "dart:math" as math;
import "dart:ui" as ui;

import "package:flow/data/flow_timeline.dart";
import "package:flow/data/money.dart";
import "package:flow/l10n/extensions.dart";
import "package:flow/theme/theme.dart";
import "package:flow/widgets/general/money_text_builder.dart";
import "package:flutter/material.dart";
import "package:moment_dart/moment_dart.dart";

/// Draws a [FlowTimeline] as a river: income swells above the waterline and
/// expense below it, with a marker on the current day.
///
/// Heights follow the square root of the amount, so one large payment such as
/// rent doesn't flatten the rest of the month. Hovering reveals exact amounts.
class FlowRiver extends StatefulWidget {
  final FlowTimeline timeline;
  final double height;

  const FlowRiver({super.key, required this.timeline, this.height = 150.0});

  @override
  State<FlowRiver> createState() => _FlowRiverState();
}

class _FlowRiverState extends State<FlowRiver> {
  final ValueNotifier<int?> _hovered = ValueNotifier(null);

  @override
  void didUpdateWidget(FlowRiver oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.timeline.steps.length != widget.timeline.steps.length) {
      _hovered.value = null;
    }
  }

  @override
  void dispose() {
    _hovered.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final TextDirection direction = Directionality.of(context);

    return Column(
      crossAxisAlignment: .stretch,
      children: [
        ValueListenableBuilder(
          valueListenable: _hovered,
          builder: (context, hovered, _) =>
              _Legend(timeline: widget.timeline, hovered: hovered),
        ),
        const SizedBox(height: 8.0),
        ExcludeSemantics(
          child: SizedBox(
            height: widget.height,
            child: LayoutBuilder(
              builder: (context, constraints) => MouseRegion(
                onHover: (event) => _hovered.value = _stepAt(
                  event.localPosition.dx,
                  constraints.maxWidth,
                  direction,
                ),
                onExit: (_) => _hovered.value = null,
                child: CustomPaint(
                  size: Size.infinite,
                  painter: _RiverPainter(
                    timeline: widget.timeline,
                    hovered: _hovered,
                    direction: direction,
                    incomeColor: context.flowColors.income,
                    expenseColor: context.flowColors.expense,
                    inkColor: context.colorScheme.onSurface,
                    accentColor: context.colorScheme.primary,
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

  int _stepAt(double x, double width, TextDirection direction) {
    final int last = widget.timeline.steps.length - 1;
    final double progress = direction == TextDirection.rtl
        ? 1 - x / width
        : x / width;

    return (progress * last).round().clamp(0, last);
  }
}

/// Totals for the whole period, or for the [hovered] step.
class _Legend extends StatelessWidget {
  final FlowTimeline timeline;
  final int? hovered;

  const _Legend({required this.timeline, required this.hovered});

  @override
  Widget build(BuildContext context) {
    final int? hovered = this.hovered;
    final Iterable<FlowTimelineStep> steps = hovered == null
        ? timeline.steps
        : [timeline.steps[hovered]];
    final String currency = timeline.steps.first.flow.currency;

    return Row(
      spacing: 20.0,
      children: [
        _entry(
          context,
          "tabs.stats.analytics.in".t(context),
          Money(steps.fold(0.0, (sum, s) => sum + s.flow.incomeSum), currency),
          context.flowColors.income,
        ),
        _entry(
          context,
          "tabs.stats.analytics.out".t(context),
          Money(steps.fold(0.0, (sum, s) => sum + s.flow.expenseSum), currency),
          context.flowColors.expense,
        ),
        const Spacer(),
        if (hovered != null)
          Text(
            _stepLabel(timeline.steps[hovered].start, timeline.unit),
            style: context.textTheme.labelMedium,
          ),
      ],
    );
  }

  Widget _entry(BuildContext context, String label, Money money, Color color) =>
      MoneyTextBuilder(
        money: money,
        displayAbsoluteAmount: true,
        builder: (context, amount, _) => Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 6.0,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              child: const SizedBox.square(dimension: 8.0),
            ),
            Text(label, style: context.textTheme.labelMedium?.semi(context)),
            Text(amount, style: context.textTheme.labelMedium),
          ],
        ),
      );
}

String _stepLabel(DateTime start, FlowTimelineUnit unit) =>
    start.toMoment().format(switch (unit) {
      .day => "ddd, ll",
      .week => "ll",
      .month => "MMMM YYYY",
      .year => "YYYY",
    });

class _RiverPainter extends CustomPainter {
  final FlowTimeline timeline;
  final ValueNotifier<int?> hovered;
  final TextDirection direction;
  final Color incomeColor;
  final Color expenseColor;
  final Color inkColor;
  final Color accentColor;
  final TextStyle labelStyle;

  _RiverPainter({
    required this.timeline,
    required this.hovered,
    required this.direction,
    required this.incomeColor,
    required this.expenseColor,
    required this.inkColor,
    required this.accentColor,
    required this.labelStyle,
  }) : super(repaint: hovered);

  static const double _axisHeight = 20.0;
  static const double _topPadding = 6.0;

  /// Smallest share of the height kept for a side that has any flow.
  static const double _minimumShare = 0.2;

  int get _last => timeline.steps.length - 1;

  @override
  void paint(Canvas canvas, Size size) {
    // The river ends at the current day; what follows is only dotted.
    final Iterable<FlowTimelineStep> elapsed = timeline.steps.take(
      (timeline.currentIndex ?? _last) + 1,
    );
    final List<double> income = [
      for (final step in elapsed) math.sqrt(step.flow.incomeSum),
    ];
    final List<double> expense = [
      for (final step in elapsed) math.sqrt(-step.flow.expenseSum),
    ];

    final double peakIn = income.reduce(math.max);
    final double peakOut = expense.reduce(math.max);
    final double peak = peakIn + peakOut;
    final double drawable = size.height - _axisHeight - _topPadding;

    final double shareIn = switch ((peakIn > 0, peakOut > 0)) {
      (true, true) => (peakIn / peak).clamp(_minimumShare, 1 - _minimumShare),
      (true, false) => 1.0,
      (false, true) => 0.0,
      (false, false) => 0.5,
    };
    final double baseline = _topPadding + drawable * shareIn;

    // Both sides share one scale, so their heights can be compared.
    final double scale = math.min(
      peakIn > 0 ? drawable * shareIn / peakIn : double.infinity,
      peakOut > 0 ? drawable * (1 - shareIn) / peakOut : double.infinity,
    );

    if (scale.isFinite) {
      _paintSide(canvas, size, income, baseline, -scale, incomeColor);
      _paintSide(canvas, size, expense, baseline, scale, expenseColor);
    }

    _paintWaterline(canvas, size, baseline);
    _paintAxis(canvas, size);
    _paintMarkers(canvas, size, baseline);
  }

  double _x(int index, double width) {
    final double progress = _last == 0 ? 0.5 : index / _last;
    return width * (direction == TextDirection.rtl ? 1 - progress : progress);
  }

  void _paintSide(
    Canvas canvas,
    Size size,
    List<double> values,
    double baseline,
    double scale,
    Color color,
  ) {
    if (values.every((value) => value == 0)) return;

    final Path crest = Path();
    if (_last == 0) {
      final double y = baseline + values.single * scale;
      crest
        ..moveTo(0.0, baseline)
        ..quadraticBezierTo(
          size.width / 2,
          2 * y - baseline,
          size.width,
          baseline,
        );
    } else {
      crest.moveTo(_x(0, size.width), baseline + values.first * scale);
      for (int i = 1; i < values.length; i++) {
        final double x0 = _x(i - 1, size.width);
        final double x1 = _x(i, size.width);
        final double middle = (x0 + x1) / 2;
        crest.cubicTo(
          middle,
          baseline + values[i - 1] * scale,
          middle,
          baseline + values[i] * scale,
          x1,
          baseline + values[i] * scale,
        );
      }
    }

    final double tip = baseline + values.reduce(math.max) * scale;
    final Path water = Path.from(crest)
      ..lineTo(
        _last == 0 ? size.width : _x(values.length - 1, size.width),
        baseline,
      )
      ..lineTo(_last == 0 ? 0.0 : _x(0, size.width), baseline)
      ..close();

    canvas
      ..drawPath(
        water,
        Paint()
          ..shader = ui.Gradient.linear(
            Offset(0.0, baseline),
            Offset(0.0, tip),
            [color.withAlpha(0x99), color.withAlpha(0x14)],
          ),
      )
      ..drawPath(
        crest,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = color,
      );
  }

  /// Solid up to the current day, dotted for the days still to come.
  void _paintWaterline(Canvas canvas, Size size, double baseline) {
    final Paint paint = Paint()
      ..color = inkColor
      ..strokeWidth = 1.0;
    final int? current = timeline.currentIndex;
    final double start = _x(0, size.width);
    final double end = _x(_last, size.width);

    if (current == null || _last == 0) {
      canvas.drawLine(Offset(0, baseline), Offset(size.width, baseline), paint);
      return;
    }

    final double today = _x(current, size.width);
    canvas.drawLine(Offset(start, baseline), Offset(today, baseline), paint);

    final Paint dots = Paint()..color = inkColor.withAlpha(0x80);
    final double step = end >= today ? 6.0 : -6.0;
    for (double d = step; d.abs() < (end - today).abs(); d += step) {
      canvas.drawCircle(Offset(today + d, baseline), 0.9, dots);
    }
  }

  void _paintAxis(Canvas canvas, Size size) {
    final int every = math.max(1, (timeline.steps.length / 7).ceil());
    final bool daysOfMonth =
        timeline.unit == FlowTimelineUnit.day &&
        timeline.steps.first.start.month == timeline.steps.last.start.month;

    final bool manyYears =
        timeline.steps.first.start.year != timeline.steps.last.start.year;

    for (int i = 0; i < timeline.steps.length; i++) {
      final DateTime start = timeline.steps[i].start;
      final bool visible = daysOfMonth && timeline.steps.length > 14
          ? start.day == 1 || start.day % 5 == 0 && start.day < 30
          : i % every == 0;
      if (!visible) continue;

      final String label = start.toMoment().format(switch (timeline.unit) {
        .day => daysOfMonth ? "D" : "MMM D",
        .week => "MMM D",
        .month => manyYears ? "MMM YYYY" : "MMM",
        .year => "YYYY",
      });

      _paintLabel(
        canvas,
        size,
        label,
        _x(i, size.width),
        size.height - _axisHeight + 5.0,
        labelStyle,
      );
    }
  }

  void _paintMarkers(Canvas canvas, Size size, double baseline) {
    final double bottom = size.height - _axisHeight;

    void line(int index, Color color, double width) {
      final double x = _x(
        index,
        size.width,
      ).clamp(width / 2, size.width - width / 2);
      canvas.drawLine(
        Offset(x, 0.0),
        Offset(x, bottom),
        Paint()
          ..color = color
          ..strokeWidth = width,
      );
      canvas.drawCircle(Offset(x, baseline), 3.5, Paint()..color = color);
    }

    if (timeline.currentIndex case int current) {
      line(current, accentColor, 1.5);
    }
    if (hovered.value case int index when index <= _last) {
      line(index, inkColor.withAlpha(0x99), 1.0);
    }
  }

  void _paintLabel(
    Canvas canvas,
    Size size,
    String text,
    double x,
    double y,
    TextStyle style,
  ) {
    final TextPainter painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: direction,
    )..layout();

    final double left = (x - painter.width / 2).clamp(
      0.0,
      math.max(0.0, size.width - painter.width),
    );
    painter
      ..paint(canvas, Offset(left, y))
      ..dispose();
  }

  @override
  bool shouldRepaint(_RiverPainter oldDelegate) =>
      timeline != oldDelegate.timeline ||
      direction != oldDelegate.direction ||
      incomeColor != oldDelegate.incomeColor ||
      expenseColor != oldDelegate.expenseColor ||
      inkColor != oldDelegate.inkColor ||
      accentColor != oldDelegate.accentColor ||
      labelStyle != oldDelegate.labelStyle;
}
