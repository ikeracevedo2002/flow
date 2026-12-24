import "package:flow/data/exchange_rates.dart";
import "package:flow/data/money.dart";
import "package:flow/data/single_currency_flow.dart";
import "package:moment_dart/moment_dart.dart";

/// How much time one step of a [FlowTimeline] covers.
enum FlowTimelineUnit { day, week, month, year }

/// Money in and out during one step of a [FlowTimeline].
typedef FlowTimelineStep = ({DateTime start, SingleCurrencyFlow flow});

/// Income and expense over a period, split into evenly spaced steps.
///
/// The step size follows the length of the period, so a week and a decade both
/// come out as a readable number of steps.
class FlowTimeline {
  final FlowTimelineUnit unit;

  /// Never empty, ordered from oldest to newest.
  final List<FlowTimelineStep> steps;

  /// Index of the step that contains the current moment, or `null` when the
  /// period is entirely in the past or in the future.
  final int? currentIndex;

  const FlowTimeline._({
    required this.unit,
    required this.steps,
    required this.currentIndex,
  });

  /// Longest period that is taken literally. Anything longer, such as the "all
  /// time" filter, is narrowed down to the period that has entries.
  static const int _maxLiteralYears = 20;

  /// Sums [entries] into steps covering [range].
  ///
  /// Amounts are converted to [currency] using [rates]. Entries outside of
  /// [range] are ignored.
  factory FlowTimeline.build({
    required TimeRange? range,
    required Iterable<({DateTime date, Money money})> entries,
    required DateTime now,
    required String currency,
    ExchangeRates? rates,
  }) {
    final (DateTime from, DateTime to) = _resolveBounds(range, entries, now);
    final FlowTimelineUnit unit = _unitFor(to.difference(from).inDays + 1);

    final List<FlowTimelineStep> steps = [
      for (
        DateTime start = _floor(from, unit);
        !start.isAfter(to);
        start = _next(start, unit)
      )
        (start: start, flow: SingleCurrencyFlow(currency: currency)),
    ];

    for (final (:date, :money) in entries) {
      final DateTime local = date.toLocal();
      if (local.isBefore(from) || local.isAfter(to)) continue;
      steps[_indexOf(steps, local)].flow.add(money, rates);
    }

    final DateTime localNow = now.toLocal();
    final bool ongoing = !localNow.isBefore(from) && !localNow.isAfter(to);

    return FlowTimeline._(
      unit: unit,
      steps: steps,
      currentIndex: ongoing ? _indexOf(steps, localNow) : null,
    );
  }

  static (DateTime, DateTime) _resolveBounds(
    TimeRange? range,
    Iterable<({DateTime date, Money money})> entries,
    DateTime now,
  ) {
    // Compares years because the duration of "all time" overflows.
    if (range != null && range.to.year - range.from.year <= _maxLiteralYears) {
      return (range.from.toLocal(), range.to.toLocal());
    }

    DateTime from = now.toLocal();
    DateTime to = from;

    for (final (:date, money: _) in entries) {
      final DateTime local = date.toLocal();
      if (local.isBefore(from)) from = local;
      if (local.isAfter(to)) to = local;
    }

    return (from, to);
  }

  static FlowTimelineUnit _unitFor(int days) => switch (days) {
    <= 62 => FlowTimelineUnit.day,
    <= 200 => FlowTimelineUnit.week,
    <= 366 * 5 => FlowTimelineUnit.month,
    _ => FlowTimelineUnit.year,
  };

  // Stepping through calendar fields, rather than adding durations, keeps
  // steps aligned to midnight across daylight saving changes.
  static DateTime _floor(DateTime date, FlowTimelineUnit unit) =>
      switch (unit) {
        .day || .week => DateTime(date.year, date.month, date.day),
        .month => DateTime(date.year, date.month),
        .year => DateTime(date.year),
      };

  static DateTime _next(DateTime date, FlowTimelineUnit unit) => switch (unit) {
    .day => DateTime(date.year, date.month, date.day + 1),
    .week => DateTime(date.year, date.month, date.day + 7),
    .month => DateTime(date.year, date.month + 1),
    .year => DateTime(date.year + 1),
  };

  /// Last step that starts at or before [date].
  static int _indexOf(List<FlowTimelineStep> steps, DateTime date) {
    int low = 0;
    int high = steps.length - 1;

    while (low < high) {
      final int middle = (low + high + 1) ~/ 2;
      if (steps[middle].start.isAfter(date)) {
        high = middle - 1;
      } else {
        low = middle;
      }
    }

    return low;
  }
}
