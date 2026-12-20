import "dart:math";

import "package:flow/web/cloud_store.dart";

CloudRow _row(String type, String uuid, Map<String, dynamic> data) => CloudRow(
  type: type,
  uuid: uuid,
  rev: 1,
  deleted: false,
  data: {"uuid": uuid, ...data},
);

/// A Colombian user: Nu with Cajitas, Nequi, RappiCard, cash; COP amounts.
List<CloudRow> auditRows(DateTime now) {
  final Random random = Random(3);
  final List<CloudRow> rows = [];
  void account(
    String id,
    String name,
    String type,
    int order,
    String emoji, {
    double? creditLimit,
  }) => rows.add(
    _row("account", id, {
      "name": name,
      "currency": "COP",
      "type": type,
      "sortOrder": order,
      "iconCode": "CharacterFlowIcon:$emoji",
      "creditLimit": creditLimit,
    }),
  );
  account("nu", "Nubank", "debit", 0, "💜");
  account("nequi", "Nequi", "debit", 1, "📱");
  account("cash", "Efectivo", "debit", 2, "💵");
  account("rappi", "RappiCard", "creditLine", 3, "💳", creditLimit: 15000000);
  account("casa", "Casa", "savings", 4, "🏠");
  account("moto", "Moto", "savings", 5, "🏍️");
  account("cdt", "CDT", "savings", 6, "📈");

  const cats = [
    (
      "mercado",
      "Mercado",
      "🛒",
      ["D1", "Éxito", "Ara", "Carulla"],
      25000,
      180000,
      6,
    ),
    (
      "comida",
      "Restaurantes",
      "🍔",
      ["Rappi", "Crepes & Waffles", "El Corral", "Juan Valdez"],
      12000,
      85000,
      8,
    ),
    (
      "transporte",
      "Transporte",
      "🛵",
      ["Terpel", "Uber", "DiDi", "TransMilenio"],
      2950,
      60000,
      7,
    ),
    (
      "arriendo",
      "Arriendo",
      "🏠",
      ["Arriendo apartamento"],
      1450000,
      1450000,
      1,
    ),
    (
      "servicios",
      "Servicios",
      "💡",
      ["Enel", "Vanti", "EAAB", "Claro"],
      45000,
      160000,
      4,
    ),
    (
      "subs",
      "Suscripciones",
      "📺",
      ["Netflix", "Spotify", "YouTube Premium"],
      16900,
      44900,
      3,
    ),
    ("salud", "Salud", "💊", ["Cruz Verde", "Smart Fit"], 20000, 95000, 2),
    ("sueldo", "Salario", "💼", <String>[], 0, 0, 0),
    ("rend", "Rendimientos", "📈", <String>[], 0, 0, 0),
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
    String? extra,
    String? subtype,
  }) {
    if (date.isAfter(now)) return;
    rows.add(
      _row("transaction", "tx-${n++}", {
        "title": title,
        "amount": amount,
        "currency": "COP",
        "accountUuid": acc,
        "categoryUuid": cat,
        "transactionDate": date.toUtc().toIso8601String(),
        "isPending": pending,
        "extraTags": tags,
        "extra": extra,
        "subtype": subtype,
        "isDeleted": false,
      }),
    );
  }

  tx(
    DateTime(now.year - 1, now.month, 1),
    "Saldo inicial",
    8500000,
    null,
    "casa",
    subtype: "updateBalance",
  );
  tx(
    DateTime(now.year - 1, now.month, 1),
    "Saldo inicial",
    3200000,
    null,
    "moto",
    subtype: "updateBalance",
  );
  tx(
    DateTime(now.year - 1, now.month, 1),
    "Saldo inicial",
    10000000,
    null,
    "cdt",
    subtype: "updateBalance",
  );
  tx(
    DateTime(now.year - 1, now.month, 1),
    "Saldo inicial",
    900000,
    null,
    "nu",
    subtype: "updateBalance",
  );
  tx(
    DateTime(now.year - 1, now.month, 1),
    "Saldo inicial",
    5200000,
    null,
    "nequi",
    subtype: "updateBalance",
  );
  tx(
    DateTime(now.year - 1, now.month, 1),
    "Saldo inicial",
    5400000,
    null,
    "cash",
    subtype: "updateBalance",
  );

  for (int m = 11; m >= 0; m--) {
    final DateTime month = DateTime(now.year, now.month - m);
    tx(
      DateTime(month.year, month.month, 1, 8),
      "Nómina Empresa SAS",
      6200000,
      "sueldo",
      "nu",
    );
    tx(
      DateTime(
        month.year,
        month.month,
        m == 0 ? now.day : 28,
        m == 0 ? now.hour : 12,
      ).subtract(Duration(minutes: m == 0 ? 1 : 0)),
      "Rendimientos",
      64000.0 + random.nextInt(9000),
      "rend",
      "casa",
      tags: ["flow:yield"],
    );
    final String from = "tx-${n++}-from";
    final String to = "tx-${n++}-to";
    String transfer(String related) =>
        '[{"uuid":"t$from","key":"@flow/default-transfer","fromAccountUuid":"nu","toAccountUuid":"casa","conversionRate":1,"relatedTransactionUuid":"$related"}]';
    for (final (String id, double amount, String acc, String other) in [
      (from, -800000.0, "nu", to),
      (to, 800000.0, "casa", from),
    ]) {
      final DateTime date = DateTime(month.year, month.month, 2, 9);
      if (date.isAfter(now)) continue;
      rows.add(
        _row("transaction", id, {
          "title": "Ahorro casa",
          "amount": amount,
          "currency": "COP",
          "accountUuid": acc,
          "categoryUuid": null,
          "transactionDate": date.toUtc().toIso8601String(),
          "isPending": false,
          "extraTags": <String>[],
          "extra": transfer(other),
          "isDeleted": false,
        }),
      );
    }
    for (final c in cats) {
      for (int i = 0; i < c.$7; i++) {
        final DateTime d = DateTime(
          month.year,
          month.month,
          1 + random.nextInt(27),
          7 + random.nextInt(15),
          random.nextInt(60),
        );
        final double amount =
            -((c.$5 + random.nextDouble() * (c.$6 - c.$5)) / 50).round() * 50.0;
        final int source = random.nextInt(4);
        tx(
          d,
          c.$4[random.nextInt(c.$4.length)],
          amount,
          c.$1,
          ["nu", "nu", "nu", "rappi", "nu", "nequi", "nu", "cash"][random
              .nextInt(8)],
          tags: source == 0
              ? ["flow:ingest", "ingest:source:email"]
              : source == 1
              ? ["flow:ingest", "ingest:source:apple_pay"]
              : const [],
        );
      }
    }
  }
  tx(
    now.subtract(const Duration(hours: 2)),
    "RAPPI*RESTAURANTES",
    -48900,
    null,
    "rappi",
    pending: true,
    tags: ["flow:ingest", "ingest:source:email"],
  );
  tx(
    now.subtract(const Duration(hours: 5)),
    "TERPEL EDS CALLE 80",
    -95000,
    "transporte",
    "nu",
    pending: true,
    tags: ["flow:ingest", "ingest:source:email"],
  );
  tx(
    now.subtract(const Duration(days: 1)),
    "Compra Nequi QR",
    -18500,
    null,
    "nequi",
    pending: true,
    tags: ["flow:ingest", "ingest:source:email"],
  );
  return rows;
}
