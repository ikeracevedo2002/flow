import "package:flow/web/cloud_store.dart";
import "package:flutter/material.dart";

/// Income and expense of a set of transactions in one currency. Expenses are
/// kept positive.
class Totals {
  final double income;
  final double expense;
  final int count;

  const Totals({this.income = 0, this.expense = 0, this.count = 0});

  double get net => income - expense;

  /// Share of income that wasn't spent, or null without income.
  double? get savingsRate => income > 0 ? net / income : null;

  Totals add(double amount) => amount >= 0
      ? Totals(income: income + amount, expense: expense, count: count + 1)
      : Totals(income: income, expense: expense - amount, count: count + 1);
}

/// Transactions that count as real income or spending: not transfers between
/// own accounts, balance corrections, or interest (shown on its own).
bool countsAsFlow(CloudRow tx) =>
    !tx.isTransfer && !tx.isBalanceUpdate && !tx.isYield;

/// Interest earned in [currency] within [range], by account uuid.
Map<String, double> yieldsByAccount(
  Iterable<CloudRow> transactions,
  String currency,
  DateTimeRange range,
) {
  final Map<String, double> result = {};
  for (final CloudRow tx in transactions) {
    if (!tx.isYield || tx.isPending || tx.currency != currency) continue;
    if (!isWithin(tx.transactionDate, range)) continue;
    final String account = tx.accountUuid ?? "";
    result[account] = (result[account] ?? 0) + tx.amount;
  }
  return result;
}

/// Totals per currency, so different currencies are never added together.
Map<String, Totals> totalsByCurrency(Iterable<CloudRow> transactions) {
  final Map<String, Totals> totals = {};
  for (final CloudRow tx in transactions) {
    if (!countsAsFlow(tx)) continue;
    totals[tx.currency] = (totals[tx.currency] ?? const Totals()).add(
      tx.amount,
    );
  }
  return totals;
}

/// The currency most of the user's transactions are in (accounts break
/// ties), used for charts and headline numbers.
String primaryCurrency(CloudStore store) {
  final Map<String, int> weight = {};
  for (final CloudRow account in store.activeAccounts) {
    final String currency = account.str("currency") ?? "";
    weight[currency] = (weight[currency] ?? 0) + 1;
  }
  for (final CloudRow tx in store.transactions) {
    weight[tx.currency] = (weight[tx.currency] ?? 0) + 10;
  }
  if (weight.isEmpty) return "";
  return weight.entries.reduce((a, b) => b.value > a.value ? b : a).key;
}

/// One month of [monthlyTotals].
class MonthTotals {
  final DateTime month;
  final Totals totals;

  const MonthTotals(this.month, this.totals);
}

/// Income and expense for each of the last [months] months (oldest first,
/// the current month last), in [currency].
List<MonthTotals> monthlyTotals(
  Iterable<CloudRow> transactions,
  String currency, {
  int months = 12,
  required DateTime now,
}) {
  final DateTime first = DateTime(now.year, now.month - months + 1);
  final List<DateTime> keys = [
    for (int i = 0; i < months; i++) DateTime(first.year, first.month + i),
  ];
  final Map<DateTime, Totals> byMonth = {for (final m in keys) m: Totals()};

  for (final CloudRow tx in transactions) {
    if (tx.currency != currency || !countsAsFlow(tx)) continue;
    final DateTime date = tx.transactionDate;
    final DateTime month = DateTime(date.year, date.month);
    final Totals? current = byMonth[month];
    if (current != null) byMonth[month] = current.add(tx.amount);
  }
  return [for (final m in keys) MonthTotals(m, byMonth[m]!)];
}

/// Spending of one category in [categoryBreakdown]; null [categoryUuid] is
/// "no category".
class CategorySpend {
  final String? categoryUuid;
  final double amount;

  const CategorySpend(this.categoryUuid, this.amount);
}

/// Expenses in [currency] within [range], per category, biggest first.
List<CategorySpend> categoryBreakdown(
  Iterable<CloudRow> transactions,
  String currency,
  DateTimeRange range,
) {
  final Map<String?, double> byCategory = {};
  for (final CloudRow tx in transactions) {
    if (tx.currency != currency || !countsAsFlow(tx) || tx.amount >= 0) {
      continue;
    }
    if (!isWithin(tx.transactionDate, range)) continue;
    byCategory[tx.categoryUuid] =
        (byCategory[tx.categoryUuid] ?? 0) - tx.amount;
  }
  return [
    for (final MapEntry(:key, :value) in byCategory.entries)
      CategorySpend(key, value),
  ]..sort((a, b) => b.amount.compareTo(a.amount));
}

/// Whether [date] falls in [range], whose end is exclusive.
bool isWithin(DateTime date, DateTimeRange range) =>
    !date.isBefore(range.start) && date.isBefore(range.end);

/// Relative change from [previous] to [current], or null if there's nothing
/// to compare with.
double? change(double current, double previous) =>
    previous.abs() < 0.005 ? null : (current - previous) / previous.abs();

/// Quick periods for filtering transactions.
enum Period {
  thisMonth,
  lastMonth,
  last30Days,
  last90Days,
  thisYear,
  all,
  custom;

  /// The range this period covers on [now]'s date; null for [all] and
  /// [custom]. Ends are exclusive.
  DateTimeRange? rangeAt(DateTime now) {
    final DateTime today = DateTime(now.year, now.month, now.day);
    final DateTime tomorrow = DateTime(now.year, now.month, now.day + 1);
    return switch (this) {
      Period.thisMonth => DateTimeRange(
        start: DateTime(now.year, now.month),
        end: DateTime(now.year, now.month + 1),
      ),
      Period.lastMonth => DateTimeRange(
        start: DateTime(now.year, now.month - 1),
        end: DateTime(now.year, now.month),
      ),
      Period.last30Days => DateTimeRange(
        start: today.subtract(const Duration(days: 29)),
        end: tomorrow,
      ),
      Period.last90Days => DateTimeRange(
        start: today.subtract(const Duration(days: 89)),
        end: tomorrow,
      ),
      Period.thisYear => DateTimeRange(
        start: DateTime(now.year),
        end: DateTime(now.year + 1),
      ),
      Period.all || Period.custom => null,
    };
  }
}

/// Columns the transactions table can be sorted by.
enum SortColumn { date, title, category, account, amount }

/// Which transactions the desktop table shows.
class TransactionQuery {
  final String text;
  final DateTimeRange? range;
  final String? accountUuid;

  /// A category uuid, [noCategory], or null for any.
  final String? categoryUuid;
  final bool onlyPending;
  final bool onlyAutomatic;
  final SortColumn sortBy;
  final bool ascending;

  static const String noCategory = "__none__";

  const TransactionQuery({
    this.text = "",
    this.range,
    this.accountUuid,
    this.categoryUuid,
    this.onlyPending = false,
    this.onlyAutomatic = false,
    this.sortBy = SortColumn.date,
    this.ascending = false,
  });

  bool get hasFilters =>
      text.trim().isNotEmpty ||
      accountUuid != null ||
      categoryUuid != null ||
      onlyPending ||
      onlyAutomatic;

  /// Applies the filters and the sort order.
  List<CloudRow> apply(CloudStore store, List<CloudRow> transactions) {
    final String needle = text.trim().toLowerCase();
    String categoryName(CloudRow tx) =>
        store.row("category", tx.categoryUuid)?.str("name") ?? "";
    String accountName(CloudRow tx) =>
        store.row("account", tx.accountUuid)?.str("name") ?? "";

    final List<CloudRow> result = transactions.where((tx) {
      if (range case final DateTimeRange range
          when !isWithin(tx.transactionDate, range)) {
        return false;
      }
      if (accountUuid != null && tx.accountUuid != accountUuid) return false;
      if (categoryUuid == noCategory && tx.categoryUuid != null) return false;
      if (categoryUuid != null &&
          categoryUuid != noCategory &&
          tx.categoryUuid != categoryUuid) {
        return false;
      }
      if (onlyPending && !tx.isPending) return false;
      if (onlyAutomatic && !tx.isAutoImported) return false;
      if (needle.isEmpty) return true;
      return [
        tx.title,
        tx.str("description") ?? "",
        categoryName(tx),
        accountName(tx),
        tx.amount.abs().toStringAsFixed(2),
      ].any((field) => field.toLowerCase().contains(needle));
    }).toList();

    int compare(CloudRow a, CloudRow b) => switch (sortBy) {
      SortColumn.date => a.transactionDate.compareTo(b.transactionDate),
      SortColumn.title => a.title.toLowerCase().compareTo(
        b.title.toLowerCase(),
      ),
      SortColumn.category => categoryName(a).compareTo(categoryName(b)),
      SortColumn.account => accountName(a).compareTo(accountName(b)),
      SortColumn.amount => a.amount.compareTo(b.amount),
    };
    result.sort((a, b) {
      final int order = ascending ? compare(a, b) : compare(b, a);
      return order != 0
          ? order
          : b.transactionDate.compareTo(a.transactionDate);
    });
    return result;
  }

  TransactionQuery copyWith({
    String? text,
    DateTimeRange? Function()? range,
    String? Function()? accountUuid,
    String? Function()? categoryUuid,
    bool? onlyPending,
    bool? onlyAutomatic,
    SortColumn? sortBy,
    bool? ascending,
  }) => TransactionQuery(
    text: text ?? this.text,
    range: range == null ? this.range : range(),
    accountUuid: accountUuid == null ? this.accountUuid : accountUuid(),
    categoryUuid: categoryUuid == null ? this.categoryUuid : categoryUuid(),
    onlyPending: onlyPending ?? this.onlyPending,
    onlyAutomatic: onlyAutomatic ?? this.onlyAutomatic,
    sortBy: sortBy ?? this.sortBy,
    ascending: ascending ?? this.ascending,
  );
}

/// The filtered transactions as CSV (comma separated, quoted), for
/// spreadsheets.
String transactionsCsv(CloudStore store, List<CloudRow> transactions) {
  String cell(Object? value) {
    final String text = "${value ?? ""}";
    return text.contains(RegExp(r'[",\n\r]'))
        ? '"${text.replaceAll('"', '""')}"'
        : text;
  }

  final List<String> lines = [
    "date,title,amount,currency,category,account,pending,notes",
    for (final CloudRow tx in transactions)
      [
        tx.transactionDate.toIso8601String(),
        tx.title,
        tx.amount.toStringAsFixed(2),
        tx.currency,
        store.row("category", tx.categoryUuid)?.str("name"),
        store.row("account", tx.accountUuid)?.str("name"),
        tx.isPending,
        tx.str("description"),
      ].map(cell).join(","),
  ];
  return "${lines.join("\r\n")}\r\n";
}
