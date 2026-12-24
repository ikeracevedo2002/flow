import "dart:math" as math;

import "package:flow/data/flow_timeline.dart";
import "package:flutter/material.dart";
import "package:moment_dart/moment_dart.dart";

/// Height taken by [paintTimelineAxis] at the bottom of a chart.
const double kTimelineAxisHeight = 20.0;

/// Full name of a step, for readouts.
String timelineStepLabel(DateTime start, FlowTimelineUnit unit) =>
    start.toMoment().format(switch (unit) {
      .day => "ddd, ll",
      .week => "ll",
      .month => "MMMM YYYY",
      .year => "YYYY",
    });

/// Labels a readable number of steps along the bottom edge of a chart.
void paintTimelineAxis(
  Canvas canvas,
  Size size, {
  required FlowTimeline timeline,
  required double Function(int index) positionOf,
  required TextDirection direction,
  required TextStyle style,
}) {
  final List<FlowTimelineStep> steps = timeline.steps;
  final int every = math.max(1, (steps.length / 7).ceil());
  final bool daysOfMonth =
      timeline.unit == FlowTimelineUnit.day &&
      steps.first.start.month == steps.last.start.month;
  final bool manyYears = steps.first.start.year != steps.last.start.year;

  for (int i = 0; i < steps.length; i++) {
    final DateTime start = steps[i].start;
    final bool visible = daysOfMonth && steps.length > 14
        ? start.day == 1 || start.day % 5 == 0 && start.day < 30
        : i % every == 0;
    if (!visible) continue;

    final String label = start.toMoment().format(switch (timeline.unit) {
      .day => daysOfMonth ? "D" : "MMM D",
      .week => "MMM D",
      .month => manyYears ? "MMM YYYY" : "MMM",
      .year => "YYYY",
    });

    final TextPainter painter = TextPainter(
      text: TextSpan(text: label, style: style),
      textDirection: direction,
    )..layout();
    final double left = (positionOf(i) - painter.width / 2).clamp(
      0.0,
      math.max(0.0, size.width - painter.width),
    );
    painter
      ..paint(canvas, Offset(left, size.height - kTimelineAxisHeight + 5.0))
      ..dispose();
  }
}
