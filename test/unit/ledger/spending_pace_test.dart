import "package:flow/data/money.dart";
import "package:flow/data/spending_pace.dart";
import "package:flutter_test/flutter_test.dart";
import "package:moment_dart/moment_dart.dart";

({DateTime date, Money money}) _entry(DateTime date, double amount) =>
    (date: date, money: Money(amount, "USD"));

SpendingPace _build(
  TimeRange range, {
  List<({DateTime date, Money money})> entries = const [],
  List<({DateTime date, Money money})> previous = const [],
}) => SpendingPace.build(
  range: range,
  entries: entries,
  previousEntries: previous,
  now: DateTime(2026, 12, 10, 15),
  currency: "USD",
);

void main() {
  final MonthTimeRange december = MonthTimeRange(2026, 12);

  test("An ongoing period is compared at the same point and projected", () {
    final pace = _build(
      december,
      entries: [
        _entry(DateTime(2026, 12, 1), -100),
        _entry(DateTime(2026, 12, 5), 900),
        _entry(DateTime(2026, 12, 10), -200),
      ],
      previous: [
        _entry(DateTime(2026, 11, 2), -50),
        _entry(DateTime(2026, 11, 25), -1000),
      ],
    );

    expect(pace.ongoing, isTrue);
    expect(pace.total, 300);
    expect(pace.cumulative, hasLength(10));
    expect(pace.cumulative.last, 300);
    expect(pace.previousCumulative!.last, 1050);
    expect(pace.difference, 250);
    expect(pace.dailyAverage, 30);
    expect(pace.projected, 900);
  });

  test("A finished period is compared as a whole and not projected", () {
    final pace = _build(
      MonthTimeRange(2026, 10),
      entries: [_entry(DateTime(2026, 10, 31, 23, 59), -100)],
      previous: [_entry(DateTime(2026, 9, 30), -400)],
    );

    expect(pace.ongoing, isFalse);
    expect(pace.difference, -300);
    expect(pace.projected, isNull);
  });

  test("The same day of a shorter previous month falls back to its end", () {
    final pace = SpendingPace.build(
      range: MonthTimeRange(2026, 3),
      entries: [_entry(DateTime(2026, 3, 1), -10)],
      previousEntries: [_entry(DateTime(2026, 2, 28), -4)],
      now: DateTime(2026, 3, 31),
      currency: "USD",
    );

    expect(pace.difference, 6);
  });

  test("A year is compared up to the same day, not the same month", () {
    final pace = _build(
      YearTimeRange(2026),
      entries: [_entry(DateTime(2026, 12, 1), -100)],
      previous: [
        _entry(DateTime(2025, 12, 10, 23), -30),
        _entry(DateTime(2025, 12, 11), -500),
      ],
    );

    expect(pace.difference, 70);
  });

  test("There is no comparison without earlier spending", () {
    expect(_build(december).difference, isNull);
    expect(_build(december).total, 0);

    final allTime = _build(
      Moment.minValue.rangeToMax(),
      entries: [_entry(DateTime(2024, 1, 1), -10)],
    );
    expect(allTime.previousCumulative, isNull);
    expect(allTime.projected, isNull);
    expect(allTime.total, 10);
  });
}
