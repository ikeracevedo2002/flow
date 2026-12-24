import "package:flow/data/flow_timeline.dart";
import "package:flow/data/money.dart";
import "package:flutter_test/flutter_test.dart";
import "package:moment_dart/moment_dart.dart";

({DateTime date, Money money}) _entry(DateTime date, double amount) =>
    (date: date, money: Money(amount, "USD"));

FlowTimeline _build(
  TimeRange? range,
  DateTime now, [
  List<({DateTime date, Money money})> entries = const [],
]) => FlowTimeline.build(
  range: range,
  entries: entries,
  now: now,
  currency: "USD",
);

void main() {
  final DateTime now = DateTime(2026, 12, 21, 15);

  test("Splits a month into days and separates income from expense", () {
    final timeline = _build(MonthTimeRange(2026, 12), now, [
      _entry(DateTime(2026, 12, 1), -1690),
      _entry(DateTime(2026, 12, 1, 23, 59), 500),
      _entry(DateTime(2026, 12, 31, 23, 59), -10),
    ]);

    expect(timeline.unit, FlowTimelineUnit.day);
    expect(timeline.steps, hasLength(31));
    expect(timeline.steps.first.flow.expenseSum, -1690);
    expect(timeline.steps.first.flow.incomeSum, 500);
    expect(timeline.steps.last.flow.expenseSum, -10);
    expect(timeline.currentIndex, 20);
  });

  test("Ignores entries outside of the range", () {
    final timeline = _build(MonthTimeRange(2026, 12), now, [
      _entry(DateTime(2026, 11, 30, 23), -5),
      _entry(DateTime(2027, 1, 1), -5),
    ]);

    expect(timeline.steps.every((step) => step.flow.flow == 0), isTrue);
  });

  test("Has no current step for past periods", () {
    expect(_build(MonthTimeRange(2026, 10), now).currentIndex, isNull);
  });

  test("Uses months for a year", () {
    final timeline = _build(YearTimeRange(2026), now);

    expect(timeline.unit, FlowTimelineUnit.month);
    expect(timeline.steps, hasLength(12));
    expect(timeline.currentIndex, 11);
  });

  test("Narrows unbounded ranges down to the entries", () {
    final timeline = _build(CustomTimeRange(DateTime(0), DateTime(4000)), now, [
      _entry(DateTime(2026, 12, 10), -5),
    ]);

    expect(timeline.unit, FlowTimelineUnit.day);
    expect(timeline.steps, hasLength(12));
    expect(timeline.steps.first.flow.expenseSum, -5);
  });

  test("Always has at least one step", () {
    expect(_build(null, now).steps, hasLength(1));
  });
}
