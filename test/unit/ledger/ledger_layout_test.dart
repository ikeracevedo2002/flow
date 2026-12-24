import "package:flow/widgets/home/ledger/ledger_layout.dart";
import "package:flutter_test/flutter_test.dart";

List<int> _flatten(List<LedgerBand<String, int>> bands) => [
  for (final band in bands)
    for (final column in band)
      for (final segment in column) ...segment.items,
];

void main() {
  test("Returns nothing for no groups", () {
    expect(layoutLedger<String, int>({}, columns: 2), isEmpty);
  });

  test("Keeps every item exactly once and in order", () {
    final Map<String, List<int>> groups = {
      "a": List.generate(3, (i) => i),
      "b": List.generate(70, (i) => 3 + i),
      "c": [73],
    };

    for (final int columns in [1, 2]) {
      final bands = layoutLedger(groups, columns: columns);
      expect(_flatten(bands), List.generate(74, (i) => i));
      expect(bands.every((band) => band.length == columns), isTrue);
    }
  });

  test("Shows each group's heading once, even when it is cut", () {
    final bands = layoutLedger({
      "a": List.generate(60, (i) => i),
      "b": [60],
    }, columns: 2);

    final headings = [
      for (final band in bands)
        for (final column in band)
          for (final segment in column)
            if (segment.startsGroup) segment.group,
    ];

    expect(headings, ["a", "b"]);
  });

  test("Balances the two columns", () {
    final band = layoutLedger({
      for (int i = 0; i < 6; i++) "$i": [i, i, i],
    }, columns: 2).single;

    expect(band[0].length, 3);
    expect(band[1].length, 3);
  });

  test("Puts a lone group in the first column", () {
    final band = layoutLedger({
      "a": [1, 2],
    }, columns: 2).single;

    expect(band[0], hasLength(1));
    expect(band[1], isEmpty);
  });
}
