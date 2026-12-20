import "package:flow/web/cloud_store.dart";
import "package:flow/web/desktop/desktop_shell.dart";
import "package:flow/web/web_theme.dart";
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:supabase_flutter/supabase_flutter.dart";

CloudRow _row(String type, String uuid, Map<String, dynamic> data) => CloudRow(
  type: type,
  uuid: uuid,
  rev: 1,
  deleted: false,
  data: {"uuid": uuid, ...data},
);

/// Data shaped like a real COP account: many categories, an uncategorised
/// expense, transfers, yields with a category and a positive adjustment, all
/// in one month.
List<CloudRow> realShapeRows() {
  final rows = <CloudRow>[
    for (final (i, name) in [
      "Nubank",
      "Efectivo",
      "RappiCard",
      "Nequi",
    ].indexed)
      _row("account", "acc-$i", {
        "name": name,
        "currency": "COP",
        "type": i == 2 ? "creditLine" : "debit",
        "sortOrder": i,
        "iconCode": "CharacterFlowIcon:${name[0]}",
      }),
  ];
  const cats = [
    ("Otros", 831228.26),
    ("Groceries", 679180.0),
    ("Moto", 444391.41),
    ("Utils", 422239.0),
    ("Shopping", 207495.0),
    ("Transport", 100562.0),
    ("Eating out", 73600.0),
    ("Online subscriptions", 40053.72),
    ("Health", 18000.0),
    ("Paycheck", 0.0),
    ("Rendimientos", 0.0),
  ];
  for (final (i, c) in cats.indexed) {
    rows.add(
      _row("category", "cat-$i", {
        "name": c.$1,
        "iconCode": "CharacterFlowIcon:x",
      }),
    );
  }
  int n = 0;
  void tx(
    double amount,
    String? cat,
    String acc, {
    String? extra,
    List<String> tags = const [],
  }) {
    rows.add(
      _row("transaction", "tx-${n++}", {
        "title": "t$n",
        "amount": amount,
        "currency": "COP",
        "accountUuid": acc,
        "categoryUuid": cat,
        "transactionDate": DateTime(
          2026,
          12,
          1 + n % 19,
          12,
        ).toUtc().toIso8601String(),
        "isPending": false,
        "extraTags": tags,
        "extra": ?extra,
        "isDeleted": false,
      }),
    );
  }

  for (final (i, c) in cats.indexed) {
    if (c.$2 > 0) tx(-c.$2, "cat-$i", "acc-${i % 4}");
  }
  tx(-4960, null, "acc-2");
  tx(353355.25, "cat-0", "acc-2");
  tx(14342214, "cat-9", "acc-0");
  tx(136.69, "cat-10", "acc-3", tags: ["flow:yield"]);
  tx(
    -2272525.04,
    null,
    "acc-0",
    extra:
        '[{"key":"@flow/default-transfer","fromAccountUuid":"acc-0","toAccountUuid":"acc-2","relatedTransactionUuid":"x"}]',
  );
  return rows;
}

/// Rows written by other tools with looser types: `extra` as a JSON list
/// instead of a string, numbers as text, odd tags.
List<CloudRow> looseRows() => [
  _row("transaction", "loose-1", {
    "title": "Pago",
    "amount": "-15000",
    "currency": "COP",
    "accountUuid": "acc-0",
    "categoryUuid": "cat-1",
    "transactionDate": DateTime(2026, 12, 18, 12).toUtc().toIso8601String(),
    "extraTags": ["flow:ingest", 3, null],
    "extra": [
      {"key": "@flow/default-transfer", "relatedTransactionUuid": "loose-2"},
    ],
  }),
  _row("transaction", "loose-2", {
    "title": 42,
    "amount": 15000,
    "currency": "COP",
    "accountUuid": "acc-1",
    "categoryUuid": 7,
    "transactionDate": 1766059200000,
    "extra": {"key": "@flow/default-transfer"},
  }),
];

void main() {
  for (final bool loose in [false, true]) {
    testWidgets(
      "overview renders real-shaped COP data without errors (loose: $loose)",
      (tester) async {
        tester.view.physicalSize = const Size(1880, 930);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        final store = CloudStore(
          SupabaseClient(
            "http://localhost",
            "anon",
            authOptions: const AuthClientOptions(autoRefreshToken: false),
          ),
        );
        store.debugLoad([...realShapeRows(), if (loose) ...looseRows()]);
        await tester.pumpWidget(
          MaterialApp(
            theme: buildWebTheme(dark: true),
            home: DesktopShell(client: store.client, store: store),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(ErrorWidget), findsNothing);
        expect(find.text("Spending by category"), findsOneWidget);
      },
    );
  }
}
