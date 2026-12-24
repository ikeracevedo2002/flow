import "dart:math" as math;

import "package:flow/data/exchange_rates.dart";
import "package:flow/data/flow_timeline.dart";
import "package:flow/data/money.dart";
import "package:flow/data/single_currency_flow.dart";
import "package:moment_dart/moment_dart.dart";

/// Spending that adds up over a period, next to the period before it.
class SpendingPace {
  /// The period's income and expense, step by step.
  final FlowTimeline timeline;

  /// Running total of spending. Ends at the current step while the period is
  /// ongoing.
  final List<double> cumulative;

  /// Running total of the previous period, or `null` if there isn't one.
  final List<double>? previousCumulative;

  final double total;

  /// Average per day, up to the last day with an expense.
  final double dailyAverage;

  /// Where [total] ends up at the current average. Only for ongoing periods.
  final double? projected;

  /// How much more was spent than in the previous period.
  ///
  /// An ongoing period is compared with the same day of the previous one.
  /// `null` when nothing was spent in the previous period.
  final double? difference;

  const SpendingPace._({
    required this.timeline,
    required this.cumulative,
    required this.previousCumulative,
    required this.total,
    required this.dailyAverage,
    required this.projected,
    required this.difference,
  });

  bool get ongoing => timeline.currentIndex != null;

  /// Adds up [entries] dated in [range]; [previousEntries] belong to the
  /// period before it.
  ///
  /// The average and projection follow the same rules as
  /// `FlowStandardReport`, so they agree with the cash flow page.
  factory SpendingPace.build({
    required TimeRange range,
    required Iterable<({DateTime date, Money money})> entries,
    required Iterable<({DateTime date, Money money})> previousEntries,
    required DateTime now,
    required String currency,
    ExchangeRates? rates,
  }) {
    FlowTimeline timelineOf(
      TimeRange range,
      Iterable<({DateTime date, Money money})> entries,
    ) => FlowTimeline.build(
      range: range,
      entries: entries,
      now: now,
      currency: currency,
      rates: rates,
    );

    final FlowTimeline timeline = timelineOf(range, entries);
    final List<double> running = _runningTotal(timeline);
    final double total = running.last;

    final int elapsedDays = _elapsedDays(range, timeline, entries);
    final double dailyAverage = total / elapsedDays;
    final bool projectable =
        range is PageableRange && timeline.currentIndex != null;

    final TimeRange? previousRange = range is PageableRange ? range.last : null;
    final List<double>? previous = previousRange == null
        ? null
        : _runningTotal(timelineOf(previousRange, previousEntries));
    final List<double> cumulative = running
        .take((timeline.currentIndex ?? running.length - 1) + 1)
        .toList();

    double? difference;
    if (previousRange != null && previous != null && previous.last > 0) {
      difference = timeline.currentIndex == null
          ? total - previous.last
          : cumulative.last -
                _spentBefore(
                  _sameDay(now, range.from, previousRange.from),
                  previousEntries,
                  currency,
                  rates,
                );
    }

    return SpendingPace._(
      timeline: timeline,
      cumulative: cumulative,
      previousCumulative: previous,
      total: total,
      dailyAverage: dailyAverage,
      projected: projectable
          ? dailyAverage * math.max(elapsedDays, range.duration.inDays)
          : null,
      difference: difference,
    );
  }

  /// End of the day as far into the period starting at [previousFrom] as [now]
  /// is into the one starting at [from].
  static DateTime _sameDay(DateTime now, DateTime from, DateTime previousFrom) {
    final DateTime local = now.toLocal();
    // Counted in UTC, where every day has 24 hours.
    final int days = DateTime.utc(
      local.year,
      local.month,
      local.day,
    ).difference(DateTime.utc(from.year, from.month, from.day)).inDays;

    return DateTime(
      previousFrom.year,
      previousFrom.month,
      previousFrom.day + days + 1,
    );
  }

  static double _spentBefore(
    DateTime end,
    Iterable<({DateTime date, Money money})> entries,
    String currency,
    ExchangeRates? rates,
  ) {
    final SingleCurrencyFlow flow = SingleCurrencyFlow(currency: currency)
      ..addAll(
        entries
            .where((entry) => entry.date.toLocal().isBefore(end))
            .map((entry) => entry.money),
        rates,
      );

    return flow.expenseSum.abs();
  }

  static List<double> _runningTotal(FlowTimeline timeline) {
    double sum = 0.0;
    return [
      for (final FlowTimelineStep step in timeline.steps)
        sum += step.flow.expenseSum.abs(),
    ];
  }

  static int _elapsedDays(
    TimeRange range,
    FlowTimeline timeline,
    Iterable<({DateTime date, Money money})> entries,
  ) {
    final DateTime start = timeline.steps.first.start;
    final int lastDay = entries
        .where((entry) => entry.money.amount < 0)
        .map((entry) => entry.date.toLocal().difference(start).inDays)
        .fold(0, math.max);

    // The duration of "all time" overflows, so only real periods cap this.
    return range is PageableRange
        ? math.max(1, math.min(lastDay + 1, range.duration.inDays))
        : lastDay + 1;
  }
}
