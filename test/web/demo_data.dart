import "dart:math";

import "package:flow/web/cloud_store.dart";

CloudRow _row(String type, String uuid, Map<String, dynamic> data) => CloudRow(
  type: type,
  uuid: uuid,
  rev: 1,
  deleted: false,
  data: {"uuid": uuid, ...data},
);

/// A year of realistic data for previews and widget tests: three accounts,
/// eight categories and ~400 transactions ending at [now].
List<CloudRow> demoRows(DateTime now) {
  final Random random = Random(7);
  final List<CloudRow> rows = [
    _row("account", "acc-bbva", {
      "name": "BBVA Nómina",
      "currency": "EUR",
      "type": "debit",
      "sortOrder": 0,
      "iconCode": "IconFlowIcon:MaterialIcons,null,f51f",
    }),
    _row("account", "acc-revolut", {
      "name": "Revolut",
      "currency": "EUR",
      "type": "debit",
      "sortOrder": 1,
      "iconCode": "IconFlowIcon:MaterialIcons,null,f67c",
    }),
    _row("account", "acc-savings", {
      "name": "Ahorro",
      "currency": "EUR",
      "type": "savings",
      "sortOrder": 2,
      "iconCode": "IconFlowIcon:MaterialIcons,null,f0128",
    }),
  ];
  const cats = [
    (
      "cat-food",
      "Supermercado",
      "🛒",
      ["Mercadona", "Lidl", "Carrefour", "Día"],
      25.0,
      90.0,
      8,
    ),
    (
      "cat-rest",
      "Restaurantes",
      "🍽️",
      ["Telepizza", "Bar Manolo", "Sushi Zen", "Starbucks"],
      6.0,
      45.0,
      7,
    ),
    ("cat-home", "Alquiler", "🏠", ["Alquiler piso"], 850.0, 850.0, 1),
    (
      "cat-trans",
      "Transporte",
      "🚇",
      ["Metro Madrid", "Cabify", "Repsol"],
      2.0,
      60.0,
      5,
    ),
    (
      "cat-subs",
      "Suscripciones",
      "📺",
      ["Netflix", "Spotify", "iCloud"],
      2.99,
      17.99,
      3,
    ),
    (
      "cat-shop",
      "Compras",
      "🛍️",
      ["Amazon", "Zara", "Decathlon"],
      15.0,
      120.0,
      2,
    ),
    ("cat-health", "Salud", "💊", ["Farmacia", "Gimnasio"], 8.0, 45.0, 2),
    ("cat-salary", "Nómina", "💼", [], 0.0, 0.0, 0),
  ];
  for (final c in cats) {
    rows.add(
      _row("category", c.$1, {
        "name": c.$2,
        "iconCode": "CharacterFlowIcon:${c.$3}",
      }),
    );
  }
  int n = 0;
  void tx(
    DateTime date,
    String title,
    double amount,
    String? cat,
    String acc, {
    bool pending = false,
    List<String> tags = const [],
  }) {
    if (date.isAfter(now)) return;
    rows.add(
      _row("transaction", "tx-${n++}", {
        "title": title,
        "amount": amount,
        "currency": "EUR",
        "accountUuid": acc,
        "categoryUuid": cat,
        "transactionDate": date.toUtc().toIso8601String(),
        "isPending": pending,
        "extraTags": tags,
        "isDeleted": false,
      }),
    );
  }

  for (int m = 11; m >= 0; m--) {
    final DateTime month = DateTime(now.year, now.month - m);
    tx(
      DateTime(month.year, month.month, 1, 9),
      "Nómina ACME S.L.",
      2450 + random.nextInt(4) * 50.0,
      "cat-salary",
      "acc-bbva",
    );
    if (m % 3 == 0) {
      tx(
        DateTime(month.year, month.month, 15, 10),
        "Freelance",
        300.0 + random.nextInt(400),
        "cat-salary",
        "acc-revolut",
      );
    }
    for (final c in cats) {
      for (int i = 0; i < c.$7; i++) {
        final DateTime d = DateTime(
          month.year,
          month.month,
          1 + random.nextInt(27),
          8 + random.nextInt(13),
          random.nextInt(60),
        );
        final double amount = -(c.$5 + random.nextDouble() * (c.$6 - c.$5));
        final bool apple = random.nextInt(3) == 0;
        tx(
          d,
          c.$4[random.nextInt(c.$4.length)],
          double.parse(amount.toStringAsFixed(2)),
          c.$1,
          random.nextBool() ? "acc-bbva" : "acc-revolut",
          tags: apple
              ? ["flow:ingest", "ingest:source:apple_pay"]
              : random.nextInt(5) == 0
              ? ["flow:ingest", "ingest:source:email"]
              : const [],
        );
      }
    }
  }
  tx(
    now.subtract(const Duration(hours: 3)),
    "Apple Store",
    -129.0,
    null,
    "acc-revolut",
    pending: true,
    tags: ["flow:ingest", "ingest:source:email"],
  );
  tx(
    now.subtract(const Duration(hours: 1)),
    "Mercadona",
    -42.35,
    "cat-food",
    "acc-bbva",
    pending: true,
    tags: ["flow:ingest", "ingest:source:apple_pay"],
  );
  tx(
    now.subtract(const Duration(days: 40)),
    "Transferencia a ahorro",
    500,
    null,
    "acc-savings",
  );
  tx(DateTime(now.year - 1, 1, 1), "Saldo inicial", 6200, null, "acc-savings");
  return rows;
}
