import "dart:math" as math;

/// A run of rows from one group, small enough to flow between columns.
///
/// Long groups are cut into several segments. Only the first one carries the
/// group's heading; the rest continue directly underneath, or at the top of
/// the next column.
class LedgerSegment<G, T> {
  final G group;
  final List<T> items;
  final bool startsGroup;

  const LedgerSegment({
    required this.group,
    required this.items,
    required this.startsGroup,
  });

  /// Approximate height, measured in rows.
  double get weight => items.length + (startsGroup ? _headingWeight : 0.0);

  static const double _headingWeight = 2.0;
}

/// A horizontal band of the ledger, with one list of segments per column.
typedef LedgerBand<G, T> = List<List<LedgerSegment<G, T>>>;

/// Arranges [groups] into newspaper-style bands of [columns] columns.
///
/// Within a band, reading order goes down the first column and then down the
/// next. Bands are kept short so they can be built lazily while scrolling.
List<LedgerBand<G, T>> layoutLedger<G, T>(
  Map<G, List<T>> groups, {
  required int columns,
}) {
  assert(columns == 1 || columns == 2);

  const int segmentLength = 8;
  final double bandWeight = 26.0 * columns;

  final List<LedgerBand<G, T>> bands = [];
  List<LedgerSegment<G, T>> pending = [];
  double pendingWeight = 0.0;

  void flush() {
    if (pending.isEmpty) return;
    bands.add(columns == 1 ? [pending] : _split(pending));
    pending = [];
    pendingWeight = 0.0;
  }

  for (final MapEntry(key: group, value: items) in groups.entries) {
    for (int start = 0; start < items.length; start += segmentLength) {
      final LedgerSegment<G, T> segment = LedgerSegment(
        group: group,
        items: items.sublist(
          start,
          math.min(start + segmentLength, items.length),
        ),
        startsGroup: start == 0,
      );

      if (pendingWeight + segment.weight > bandWeight) flush();
      pending.add(segment);
      pendingWeight += segment.weight;
    }
  }

  flush();

  return bands;
}

/// Cuts [segments] in two where both halves are closest in height, preferring
/// a taller first column.
LedgerBand<G, T> _split<G, T>(List<LedgerSegment<G, T>> segments) {
  final double total = segments.fold(0.0, (sum, s) => sum + s.weight);

  int cut = segments.length;
  double bestDifference = double.infinity;
  double first = 0.0;

  for (int i = 0; i < segments.length; i++) {
    first += segments[i].weight;
    final double difference = (total - 2 * first).abs();
    if (difference <= bestDifference) {
      bestDifference = difference;
      cut = i + 1;
    }
  }

  return [segments.sublist(0, cut), segments.sublist(cut)];
}
