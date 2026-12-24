import "package:flow/entity/account.dart";
import "package:flow/entity/transaction.dart";
import "package:flow/objectbox/actions.dart";

/// Balance at each of [anchors], which must be in ascending order.
///
/// Reads [entries] once, however many anchors there are. An entry counts from
/// the first anchor that isn't before its date.
List<double> balancesAt(
  List<DateTime> anchors,
  Iterable<({DateTime date, double amount})> entries,
) {
  final List<double> changes = List.filled(anchors.length, 0.0);

  for (final (:date, :amount) in entries) {
    final int index = anchors.indexWhere((anchor) => !date.isAfter(anchor));
    if (index >= 0) changes[index] += amount;
  }

  double balance = 0.0;
  return [for (final double change in changes) balance += change];
}

/// One anchor a week over the trailing [weeks], ending at [now].
List<DateTime> weeklyAnchors(DateTime now, int weeks) => [
  for (int week = weeks; week > 0; week--)
    DateTime(now.year, now.month, now.day - 7 * week, 23, 59, 59),
  now,
];

/// Balance history of a single account.
extension AccountBalanceHistory on Account {
  /// Balance at each of [anchors], in the account's own currency.
  List<double> balanceHistory(List<DateTime> anchors) => balancesAt(
    anchors,
    transactions.nonPending.nonDeleted.map(
      (Transaction t) => (date: t.transactionDate, amount: t.amount),
    ),
  );
}
