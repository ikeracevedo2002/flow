import "package:flow/web/analytics.dart";
import "package:flow/web/cloud_store.dart";
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:supabase_flutter/supabase_flutter.dart";

CloudRow _tx(
  String uuid,
  double amount,
  DateTime date, {
  String currency = "EUR",
  String title = "",
  String? account = "a1",
  String? category,
  bool pending = false,
  bool transfer = false,
  List<String> tags = const [],
}) => CloudRow(
  type: "transaction",
  uuid: uuid,
  rev: 1,
  deleted: false,
  data: {
    "uuid": uuid,
    "title": title,
    "amount": amount,
    "currency": currency,
    "accountUuid": account,
    "categoryUuid": category,
    "transactionDate": date.toUtc().toIso8601String(),
    "isPending": pending,
    "extra": transfer ? '{"@flow/default-transfer":{}}' : null,
    "extraTags": tags,
  },
);

CloudRow _entity(String type, String uuid, String name) => CloudRow(
  type: type,
  uuid: uuid,
  rev: 1,
  deleted: false,
  data: {"uuid": uuid, "name": name, "currency": "EUR"},
);

void main() {
  final DateTime now = DateTime(2026, 12, 19, 12);

  group("totals", () {
    test("splits income and expense and skips transfers", () {
      final Map<String, Totals> totals = totalsByCurrency([
        _tx("1", 1000, now),
        _tx("2", -250, now),
        _tx("3", -50, now),
        _tx("4", -400, now, transfer: true),
        _tx("5", 20, now, currency: "USD"),
      ]);
      expect(totals["EUR"]!.income, 1000);
      expect(totals["EUR"]!.expense, 300);
      expect(totals["EUR"]!.net, 700);
      expect(totals["EUR"]!.count, 3);
      expect(totals["EUR"]!.savingsRate, closeTo(0.7, 1e-9));
      expect(totals["USD"]!.income, 20);
    });

    test("savings rate is null without income", () {
      expect(const Totals(expense: 10).savingsRate, isNull);
    });

    test("change compares with the previous value", () {
      expect(change(120, 100), closeTo(0.2, 1e-9));
      expect(change(50, -100), closeTo(1.5, 1e-9));
      expect(change(10, 0), isNull);
    });
  });

  group("monthlyTotals", () {
    test("returns 12 months ending this month, one currency", () {
      final List<MonthTotals> months = monthlyTotals(
        [
          _tx("1", -30, DateTime(2026, 12, 2)),
          _tx("2", 500, DateTime(2026, 11, 30)),
          _tx("3", -10, DateTime(2025, 12, 31)), // 13 months ago
          _tx("4", -99, DateTime(2026, 12, 3), currency: "USD"),
        ],
        "EUR",
        now: now,
      );
      expect(months, hasLength(12));
      expect(months.first.month, DateTime(2026, 1));
      expect(months.last.month, DateTime(2026, 12));
      expect(months.last.totals.expense, 30);
      expect(months[10].totals.income, 500);
      expect(months.fold(0.0, (sum, m) => sum + m.totals.expense), 30);
    });
  });

  test("categoryBreakdown groups expenses in range, biggest first", () {
    final DateTimeRange range = Period.thisMonth.rangeAt(now)!;
    final List<CategorySpend> breakdown = categoryBreakdown(
      [
        _tx("1", -30, DateTime(2026, 12, 2), category: "food"),
        _tx("2", -45, DateTime(2026, 12, 5), category: "food"),
        _tx("3", -100, DateTime(2026, 12, 6), category: "rent"),
        _tx("4", -5, DateTime(2026, 12, 7)),
        _tx("5", 900, DateTime(2026, 12, 8), category: "food"),
        _tx("6", -70, DateTime(2026, 11, 30), category: "food"),
      ],
      "EUR",
      range,
    );
    expect(breakdown.map((c) => c.categoryUuid), ["rent", "food", null]);
    expect(breakdown[1].amount, 75);
  });

  group("Period", () {
    test("ranges have exclusive ends", () {
      expect(
        Period.thisMonth.rangeAt(now),
        DateTimeRange(start: DateTime(2026, 12), end: DateTime(2027)),
      );
      expect(
        Period.lastMonth.rangeAt(now),
        DateTimeRange(start: DateTime(2026, 11), end: DateTime(2026, 12)),
      );
      final DateTimeRange last30 = Period.last30Days.rangeAt(now)!;
      expect(last30.end, DateTime(2026, 12, 20));
      expect(last30.end.difference(last30.start).inDays, 30);
      expect(Period.all.rangeAt(now), isNull);
    });
  });

  group("TransactionQuery", () {
    late CloudStore store;

    setUp(() {
      store = CloudStore(
        SupabaseClient(
          "http://localhost",
          "anon",
          authOptions: const AuthClientOptions(autoRefreshToken: false),
        ),
      );
      store.debugLoad([
        _entity("account", "a1", "Checking"),
        _entity("account", "a2", "Savings"),
        _entity("category", "food", "Food"),
        _entity("category", "rent", "Rent"),
        _tx(
          "1",
          -12.5,
          DateTime(2026, 12, 18),
          title: "Bakery",
          category: "food",
        ),
        _tx("2", -900, DateTime(2026, 12, 1), title: "Flat", category: "rent"),
        _tx(
          "3",
          -40,
          DateTime(2026, 12, 10),
          title: "Supermarket",
          category: "food",
          account: "a2",
          pending: true,
          tags: ["flow:ingest", "ingest:source:apple_pay"],
        ),
        _tx("4", 2000, DateTime(2026, 11, 28), title: "Salary"),
      ]);
    });

    List<String> ids(TransactionQuery query) =>
        query.apply(store, store.transactions).map((tx) => tx.uuid).toList();

    test("defaults to newest first", () {
      expect(ids(const TransactionQuery()), ["1", "3", "2", "4"]);
    });

    test("searches title, category, account and amount", () {
      expect(ids(const TransactionQuery(text: "bak")), ["1"]);
      expect(ids(const TransactionQuery(text: "FOOD")), ["1", "3"]);
      expect(ids(const TransactionQuery(text: "savings")), ["3"]);
      expect(ids(const TransactionQuery(text: "900")), ["2"]);
    });

    test("filters by range, account, category and status", () {
      expect(ids(TransactionQuery(range: Period.lastMonth.rangeAt(now))), [
        "4",
      ]);
      expect(ids(const TransactionQuery(accountUuid: "a2")), ["3"]);
      expect(ids(const TransactionQuery(categoryUuid: "rent")), ["2"]);
      expect(
        ids(const TransactionQuery(categoryUuid: TransactionQuery.noCategory)),
        ["4"],
      );
      expect(ids(const TransactionQuery(onlyPending: true)), ["3"]);
      expect(ids(const TransactionQuery(onlyAutomatic: true)), ["3"]);
    });

    test("sorts by any column both ways", () {
      expect(
        ids(const TransactionQuery(sortBy: SortColumn.amount, ascending: true)),
        ["2", "3", "1", "4"],
      );
      expect(
        ids(const TransactionQuery(sortBy: SortColumn.title, ascending: true)),
        ["1", "2", "4", "3"],
      );
      expect(
        ids(const TransactionQuery(sortBy: SortColumn.category)).first,
        "2",
      );
    });

    test("copyWith can clear nullable filters", () {
      const TransactionQuery query = TransactionQuery(accountUuid: "a1");
      expect(query.copyWith(accountUuid: () => null).accountUuid, isNull);
      expect(query.copyWith(text: "x").accountUuid, "a1");
      expect(query.hasFilters, isTrue);
      expect(const TransactionQuery().hasFilters, isFalse);
    });

    test("exports CSV with quoting", () {
      final String csv = transactionsCsv(store, [
        _tx("9", -3.5, DateTime.utc(2026, 12, 1), title: 'Café "Sol", centro'),
      ]);
      final List<String> lines = csv.trim().split("\r\n");
      expect(lines.first, startsWith("date,title,amount"));
      expect(lines[1], contains('"Café ""Sol"", centro",-3.50,EUR'));
    });
  });
}
