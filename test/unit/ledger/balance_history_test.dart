import "package:flow/data/balance_history.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  test("Balances include everything dated up to each anchor", () {
    final anchors = [DateTime(2026, 1, 10), DateTime(2026, 1, 20)];

    expect(
      balancesAt(anchors, [
        (date: DateTime(2020), amount: 100.0),
        (date: DateTime(2026, 1, 20), amount: -30.0),
        (date: DateTime(2026, 1, 10, 0, 0, 1), amount: -20.0),
        (date: DateTime(2026, 1, 21), amount: 999.0),
      ]),
      [100.0, 50.0],
    );
  });

  test("Weekly anchors are ascending and end now", () {
    final now = DateTime(2026, 3, 3, 12);
    final anchors = weeklyAnchors(now, 2);

    expect(anchors.map((a) => a.day), [17, 24, 3]);
    expect(anchors.last, now);
  });
}
