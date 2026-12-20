import "dart:async";
import "dart:convert";

import "package:flutter/foundation.dart";
import "package:supabase_flutter/supabase_flutter.dart";
import "package:uuid/uuid.dart";

/// One synced Flow entity, holding the exact JSON the mobile app produces.
class CloudRow {
  final String type;
  final String uuid;
  Map<String, dynamic> data;
  int rev;
  bool deleted;

  CloudRow({
    required this.type,
    required this.uuid,
    required this.data,
    required this.rev,
    required this.deleted,
  });

  String get key => "$type/$uuid";

  /// Fields are read leniently: rows come from the app, the web, e-mail and
  /// API imports and scripts, and one odd value must not break every screen.
  /// Text accepts numbers and JSON (stored back as text); numbers accept text.
  String? str(String field) => switch (data[field]) {
    null => null,
    final String text => text,
    final num number => number.toString(),
    final bool value => value.toString(),
    final Object other => _jsonOrNull(other),
  };

  double num_(String field) => switch (data[field]) {
    final num number when number.isFinite => number.toDouble(),
    final String text =>
      double.tryParse(text.trim())?.isFinite == true
          ? double.parse(text.trim())
          : 0.0,
    _ => 0.0,
  };

  bool flag(String field) => data[field] == true;
}

String? _jsonOrNull(Object value) {
  try {
    return jsonEncode(value);
  } on Object {
    return null;
  }
}

/// Key of the app's transfer extension in a transaction's `extra`.
const String transferKey = "@flow/default-transfer";

/// Lightweight view helpers over [CloudRow]s for transactions.
extension TransactionRow on CloudRow {
  double get amount => num_("amount");
  String get currency => str("currency") ?? "";
  String get title => str("title") ?? "";
  String? get accountUuid => str("accountUuid");
  String? get categoryUuid => str("categoryUuid");
  bool get isPending => flag("isPending");
  bool get isTransactionDeleted => flag("isDeleted");
  bool get isTransfer =>
      (str("extra") ?? "").contains("@flow/default-transfer");
  List<String> get extraTags => switch (data["extraTags"]) {
    final List<dynamic> tags => tags.whereType<String>().toList(),
    _ => const [],
  };
  bool get isAutoImported => extraTags.contains("flow:ingest");

  /// Interest Flow adds to accounts with a yield.
  bool get isYield => extraTags.contains("flow:yield");

  /// A correction that sets an account's balance, like the app's "update
  /// balance": not income nor spending.
  bool get isBalanceUpdate => str("subtype") == "updateBalance";

  /// The other side of a transfer.
  String? get transferPartnerUuid {
    if (!isTransfer) return null;
    final Object? decoded;
    try {
      decoded = jsonDecode(str("extra") ?? "");
    } on FormatException {
      return null;
    }
    // The app stores a list of extensions; accept a single one too.
    final List<dynamic> extensions = switch (decoded) {
      final List<dynamic> list => list,
      final Map<dynamic, dynamic> one => [one],
      _ => const [],
    };
    for (final dynamic extension in extensions) {
      if (extension is Map && extension["key"] == transferKey) {
        final Object? related = extension["relatedTransactionUuid"];
        return related is String ? related : null;
      }
    }
    return null;
  }

  bool get fromApplePay => extraTags.contains("ingest:source:apple_pay");
  bool get fromEmail => extraTags.contains("ingest:source:email");
  DateTime get transactionDate => switch (data["transactionDate"]) {
    // Some importers write epoch milliseconds.
    final int millis => DateTime.fromMillisecondsSinceEpoch(millis),
    _ =>
      DateTime.tryParse(str("transactionDate") ?? "")?.toLocal() ??
          DateTime.fromMillisecondsSinceEpoch(0),
  };
}

class IngestSettings {
  String? defaultAccountUuid;
  bool markPending;
  int dedupeWindowHours;
  List<Map<String, String>> merchantRules;
  Map<String, String> cardAccounts;

  IngestSettings({
    this.defaultAccountUuid,
    this.markPending = true,
    this.dedupeWindowHours = 48,
    List<Map<String, String>>? merchantRules,
    Map<String, String>? cardAccounts,
  }) : merchantRules = merchantRules ?? [],
       cardAccounts = cardAccounts ?? {};

  factory IngestSettings.fromJson(Map<String, dynamic> json) => IngestSettings(
    defaultAccountUuid: json["default_account_uuid"] as String?,
    markPending: json["mark_pending"] as bool? ?? true,
    dedupeWindowHours: (json["dedupe_window_hours"] as num?)?.toInt() ?? 48,
    merchantRules: ((json["merchant_rules"] as List?) ?? const [])
        .map((rule) => Map<String, String>.from(rule as Map))
        .toList(),
    cardAccounts: Map<String, String>.from(
      (json["card_accounts"] as Map?) ?? const {},
    ),
  );

  Map<String, dynamic> toJson() => {
    "default_account_uuid": defaultAccountUuid,
    "mark_pending": markPending,
    "dedupe_window_hours": dedupeWindowHours,
    "merchant_rules": merchantRules,
    "card_accounts": cardAccounts,
    "updated_at": DateTime.now().toUtc().toIso8601String(),
  };
}

class ConflictException implements Exception {
  const ConflictException();
}

/// In-memory replica of the user's Flow Cloud for the web app, kept fresh with
/// Supabase Realtime. Writes go through the same `push_changes` RPC the mobile
/// app uses, so both stay consistent.
class CloudStore extends ChangeNotifier {
  CloudStore(this.client);

  final SupabaseClient client;
  final Map<String, CloudRow> _rows = {};
  int _cursor = 0;
  bool loading = true;
  RealtimeChannel? _channel;
  Timer? _refreshDebounce;

  Iterable<CloudRow> _ofType(String type) =>
      _rows.values.where((row) => row.type == type && !row.deleted);

  List<CloudRow> get accounts =>
      _ofType("account").toList()
        ..sort((a, b) => a.num_("sortOrder").compareTo(b.num_("sortOrder")));

  List<CloudRow> get activeAccounts =>
      accounts.where((account) => !account.flag("archived")).toList();

  List<CloudRow> get categories =>
      _ofType("category").toList()
        ..sort((a, b) => (a.str("name") ?? "").compareTo(b.str("name") ?? ""));

  /// Non-deleted transactions, newest first
  List<CloudRow> get transactions =>
      _ofType("transaction").where((tx) => !tx.isTransactionDeleted).toList()
        ..sort((a, b) => b.transactionDate.compareTo(a.transactionDate));

  CloudRow? row(String type, String? uuid) =>
      uuid == null ? null : _rows["$type/$uuid"];

  double balanceOf(String accountUuid) => _ofType("transaction")
      .where(
        (tx) =>
            tx.accountUuid == accountUuid &&
            !tx.isTransactionDeleted &&
            !tx.isPending,
      )
      .fold(0.0, (sum, tx) => sum + tx.amount);

  Future<void> start() async {
    await refresh();
    loading = false;
    notifyListeners();
    unawaited(_startYields());

    _channel = client
        .channel("flow-web-sync")
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: "public",
          table: "sync_entities",
          callback: (_) {
            _refreshDebounce?.cancel();
            _refreshDebounce = Timer(
              const Duration(milliseconds: 400),
              () => unawaited(refresh()),
            );
          },
        )
        .subscribe();
  }

  @override
  void dispose() {
    _refreshDebounce?.cancel();
    if (_channel != null) unawaited(client.removeChannel(_channel!));
    super.dispose();
  }

  /// Incremental pull of everything that changed since the last one.
  Future<void> refresh() async {
    bool changed = false;
    while (true) {
      final List<Map<String, dynamic>> page = await client
          .from("sync_entities")
          .select("entity_type, uuid, data, deleted, rev")
          .gt("rev", _cursor)
          .order("rev", ascending: true)
          .limit(1000);

      for (final raw in page) {
        final CloudRow row = CloudRow(
          type: raw["entity_type"] as String,
          uuid: raw["uuid"] as String,
          data: Map<String, dynamic>.from((raw["data"] as Map?) ?? const {}),
          rev: (raw["rev"] as num).toInt(),
          deleted: raw["deleted"] == true,
        );
        _rows[row.key] = row;
        if (row.rev > _cursor) _cursor = row.rev;
        changed = true;
      }
      if (page.length < 1000) break;
    }
    if (changed) notifyListeners();
  }

  Future<void> save(String type, String uuid, Map<String, dynamic> data) =>
      saveAll(type, {uuid: data});

  /// Saves several entities of [type] in one `push_changes` call. Entities
  /// that changed elsewhere in the meantime aren't saved: the store reloads
  /// and [ConflictException] is thrown after the others are stored.
  Future<void> saveAll(
    String type,
    Map<String, Map<String, dynamic>> dataByUuid,
  ) async {
    if (dataByUuid.isEmpty) return;
    final dynamic result = await client.rpc(
      "push_changes",
      params: {
        "changes": [
          for (final MapEntry(key: uuid, value: data) in dataByUuid.entries)
            {
              "entity_type": type,
              "uuid": uuid,
              "data": data,
              "deleted": false,
              "base_rev": _rows["$type/$uuid"]?.rev,
            },
        ],
        "writer": "web",
      },
    );

    final Map<String, dynamic> response = Map<String, dynamic>.from(
      result as Map,
    );
    for (final Object? applied in response["applied"] as List) {
      final Map change = applied! as Map;
      final String uuid = change["uuid"] as String;
      _rows["$type/$uuid"] = CloudRow(
        type: type,
        uuid: uuid,
        data: dataByUuid[uuid]!,
        rev: (change["rev"] as num).toInt(),
        deleted: false,
      );
    }
    notifyListeners();
    if ((response["conflicts"] as List).isNotEmpty) {
      await refresh();
      throw const ConflictException();
    }
  }

  /// Applies [update] to the stored JSON of each transaction, in one call.
  Future<void> updateTransactions(
    Iterable<String> uuids,
    Map<String, dynamic> Function(Map<String, dynamic> data) update,
  ) => saveAll("transaction", {
    for (final String uuid in uuids)
      if (row("transaction", uuid) case final CloudRow tx)
        uuid: update({...tx.data}),
  });

  /// The account or category of [type] already called [name] (the app
  /// requires unique names), ignoring [exceptUuid].
  CloudRow? withName(String type, String name, {String? exceptUuid}) {
    final String wanted = name.trim().toLowerCase();
    for (final CloudRow row in _ofType(type)) {
      if (row.uuid != exceptUuid &&
          (row.str("name") ?? "").trim().toLowerCase() == wanted) {
        return row;
      }
    }
    return null;
  }

  /// Whether any (non-deleted) transaction uses the account.
  bool accountHasTransactions(String accountUuid) => _ofType(
    "transaction",
  ).any((tx) => tx.accountUuid == accountUuid && !tx.isTransactionDeleted);

  /// JSON of an account exactly as the app's `Account.toJson` writes it.
  Map<String, dynamic> accountJson({
    required String uuid,
    required String name,
    required String currency,
    required String iconCode,
    String type = "debit",
    bool excludeFromTotalBalance = false,
    bool archived = false,
    int? sortOrder,
  }) {
    final CloudRow? existing = row("account", uuid);
    return {
      "createdDate": DateTime.now().toUtc().toIso8601String(),
      "creditLimit": null,
      "colorSchemeName": null,
      ...?existing?.data,
      "uuid": uuid,
      "name": name.trim(),
      "currency": currency,
      "type": type,
      "iconCode": iconCode,
      "excludeFromTotalBalance": excludeFromTotalBalance,
      "archived": archived,
      "sortOrder":
          sortOrder ??
          existing?.data["sortOrder"] ??
          accounts.fold<int>(
                -1,
                (max, a) => a.num_("sortOrder").toInt() > max
                    ? a.num_("sortOrder").toInt()
                    : max,
              ) +
              1,
    };
  }

  /// JSON of a category exactly as the app's `Category.toJson` writes it.
  Map<String, dynamic> categoryJson({
    required String uuid,
    required String name,
    required String iconCode,
  }) => {
    "createdDate": DateTime.now().toUtc().toIso8601String(),
    "colorSchemeName": null,
    ...?row("category", uuid)?.data,
    "uuid": uuid,
    "name": name.trim(),
    "iconCode": iconCode,
  };

  /// Creates or updates an account; returns its uuid.
  Future<String> saveAccount({
    String? uuid,
    required String name,
    required String currency,
    required String iconCode,
    String type = "debit",
    bool excludeFromTotalBalance = false,
    bool archived = false,
  }) async {
    final String id = uuid ?? const Uuid().v4();
    await save(
      "account",
      id,
      accountJson(
        uuid: id,
        name: name,
        currency: currency,
        iconCode: iconCode,
        type: type,
        excludeFromTotalBalance: excludeFromTotalBalance,
        archived: archived,
      ),
    );
    return id;
  }

  /// Creates or updates a category; returns its uuid.
  Future<String> saveCategory({
    String? uuid,
    required String name,
    required String iconCode,
  }) async {
    final String id = uuid ?? const Uuid().v4();
    await save(
      "category",
      id,
      categoryJson(uuid: id, name: name, iconCode: iconCode),
    );
    return id;
  }

  // ---- Accounts with a yield ---------------------------------------------

  /// Interest settings of accounts with a yield, by account uuid.
  final Map<String, AccountYield> yields = {};

  /// Catches up interest the daily job hasn't added yet, then loads yields.
  Future<void> _startYields() async {
    try {
      await client.rpc("accrue_my_yields");
      await loadYields();
    } on PostgrestException catch (error) {
      // Database without the yields migration: the feature stays hidden
      debugPrint("Yields unavailable: ${error.message}");
    }
  }

  Future<void> loadYields() async {
    final String today = DateTime.now().toIso8601String().substring(0, 10);
    final List<dynamic> results = await Future.wait([
      client
          .from("account_yields")
          .select("account_uuid, enabled, email_keywords"),
      client
          .from("yield_rates")
          .select("account_uuid, annual_rate, effective_from, source")
          .lte("effective_from", today)
          .order("effective_from", ascending: false),
    ]);
    final List<Map<String, dynamic>> rates = (results[1] as List)
        .cast<Map<String, dynamic>>();
    yields
      ..clear()
      ..addEntries([
        for (final Map<String, dynamic> row
            in (results[0] as List).cast<Map<String, dynamic>>())
          MapEntry(
            row["account_uuid"] as String,
            AccountYield.fromRows(
              row,
              rates.where((r) => r["account_uuid"] == row["account_uuid"]),
            ),
          ),
      ]);
    notifyListeners();
  }

  /// Turns an account's yield on or off, or changes its rate (from today)
  /// or the words that identify the bank's rate e-mails.
  Future<void> saveYield(
    String accountUuid, {
    required bool enabled,
    double? annualRate,
    List<String> emailKeywords = const [],
  }) async {
    final AccountYield? existing = yields[accountUuid];
    if (existing == null) {
      if (!enabled) return;
      await client.from("account_yields").insert({
        "account_uuid": accountUuid,
        "enabled": true,
        "email_keywords": emailKeywords,
      });
    } else {
      await client
          .from("account_yields")
          .update({
            "enabled": enabled,
            "email_keywords": emailKeywords,
            "updated_at": DateTime.now().toUtc().toIso8601String(),
          })
          .eq("account_uuid", accountUuid);
    }
    if (enabled && annualRate != null && annualRate != existing?.annualRate) {
      await client.from("yield_rates").upsert({
        "user_id": client.auth.currentUser!.id,
        "account_uuid": accountUuid,
        "annual_rate": annualRate,
        "effective_from": DateTime.now().toIso8601String().substring(0, 10),
        "source": "manual",
      }, onConflict: "user_id,account_uuid,effective_from");
    }
    await loadYields();
  }

  /// Makes [accountUuid]'s balance [balance]; the difference is recorded as
  /// interest on accounts with a yield (unless [asInterest] is false), else
  /// as a balance update. Returns what the server did.
  Future<Map<String, dynamic>> setAccountBalance(
    String accountUuid,
    double balance, {
    bool? asInterest,
  }) async {
    final dynamic result = await client.rpc(
      "set_account_balance",
      params: {
        "account_uuid": accountUuid,
        "balance": balance,
        "as_interest": asInterest,
      },
    );
    await refresh();
    return Map<String, dynamic>.from(result as Map);
  }

  /// Loads rows without a server, for previews and tests.
  @visibleForTesting
  void debugLoad(Iterable<CloudRow> rows) {
    for (final CloudRow row in rows) {
      _rows[row.key] = row;
    }
    loading = false;
    notifyListeners();
  }

  Future<void> saveTransaction({
    String? uuid,
    required String title,
    required double signedAmount,
    required String accountUuid,
    String? categoryUuid,
    required DateTime date,
    String? description,
    bool isPending = false,
  }) async {
    final CloudRow? existing = row("transaction", uuid);
    final CloudRow account = row("account", accountUuid)!;
    final String id = uuid ?? const Uuid().v4();

    // Start from the stored JSON so fields the web doesn't edit (tags,
    // attachments, location, extensions) are preserved.
    final Map<String, dynamic> data = {
      "createdDate": DateTime.now().toUtc().toIso8601String(),
      "isDeleted": false,
      "deletedDate": null,
      "location": null,
      "subtype": null,
      "extra": null,
      "extraTags": <String>[],
      "tagsUuids": <String>[],
      "attachmentsUuids": <String>[],
      ...?existing?.data,
      "uuid": id,
      "title": title,
      "amount": signedAmount,
      "currency": account.str("currency"),
      "accountUuid": accountUuid,
      "categoryUuid": categoryUuid,
      "transactionDate": date.toUtc().toIso8601String(),
      "description": description,
      "isPending": isPending,
    };

    await save("transaction", id, data);
  }

  /// Moves a transaction to the trash, with the other side of a transfer.
  Future<void> deleteTransaction(String uuid) async {
    final CloudRow tx = row("transaction", uuid)!;
    final String deletedDate = DateTime.now().toUtc().toIso8601String();
    // Same soft delete as the app's trash bin
    await saveAll("transaction", {
      for (final CloudRow side in [
        tx,
        ?row("transaction", tx.transferPartnerUuid),
      ])
        side.uuid: {
          ...side.data,
          "isDeleted": true,
          "deletedDate": deletedDate,
        },
    });
  }

  /// Moves [amount] from one account to another as the app's transfer: two
  /// linked transactions. Between currencies, [toAmount] is what arrives.
  Future<void> saveTransfer({
    required String fromAccountUuid,
    required String toAccountUuid,
    required double amount,
    double? toAmount,
    required String title,
    required DateTime date,
    String? description,
  }) async {
    final CloudRow from = row("account", fromAccountUuid)!;
    final CloudRow to = row("account", toAccountUuid)!;
    final double received = toAmount ?? amount;
    final String fromUuid = const Uuid().v4();
    final String toUuid = const Uuid().v4();
    final Map<String, dynamic> transfer = {
      "uuid": const Uuid().v4(),
      "key": transferKey,
      "fromAccountUuid": fromAccountUuid,
      "toAccountUuid": toAccountUuid,
      "conversionRate": received / amount,
    };
    Map<String, dynamic> side(
      String uuid,
      String other,
      CloudRow account,
      double signed,
    ) => {
      "createdDate": DateTime.now().toUtc().toIso8601String(),
      "isDeleted": false,
      "deletedDate": null,
      "location": null,
      "subtype": null,
      "extraTags": <String>[],
      "tagsUuids": <String>[],
      "attachmentsUuids": <String>[],
      "uuid": uuid,
      "title": title.trim().isEmpty
          ? "${from.str("name")} → ${to.str("name")}"
          : title.trim(),
      "amount": signed,
      "currency": account.str("currency"),
      "accountUuid": account.uuid,
      "categoryUuid": null,
      "transactionDate": date.toUtc().toIso8601String(),
      "description": description,
      "isPending": false,
      "extra": jsonEncode([
        {...transfer, "relatedTransactionUuid": other},
      ]),
    };
    await saveAll("transaction", {
      fromUuid: side(fromUuid, toUuid, from, -amount.abs()),
      toUuid: side(toUuid, fromUuid, to, received.abs()),
    });
  }

  Future<void> confirmTransaction(String uuid) async {
    final CloudRow tx = row("transaction", uuid)!;
    await save("transaction", uuid, {...tx.data, "isPending": false});
  }

  // ---- Payment ingestion -------------------------------------------------

  Future<IngestSettings> loadIngestSettings() async {
    final Map<String, dynamic>? json = await client
        .from("ingest_settings")
        .select()
        .maybeSingle();
    return json == null ? IngestSettings() : IngestSettings.fromJson(json);
  }

  Future<void> saveIngestSettings(IngestSettings settings) => client
      .from("ingest_settings")
      .upsert({"user_id": client.auth.currentUser!.id, ...settings.toJson()});

  Future<List<Map<String, dynamic>>> ingestTokens() async {
    const String columns =
        "id, name, token_hint, created_at, last_used_at, revoked";
    try {
      return await client
          .from("ingest_tokens")
          .select("$columns, scopes")
          .order("created_at", ascending: false);
    } on PostgrestException {
      // Database not migrated yet (no scopes column): every token is "ingest"
      return await client
          .from("ingest_tokens")
          .select(columns)
          .order("created_at", ascending: false);
    }
  }

  Future<String> createIngestToken(String name) async =>
      await client.rpc("create_ingest_token", params: {"token_name": name})
          as String;

  /// A personal `flw_` token for [kind]; the plain token is only returned
  /// here, the database keeps its hash.
  Future<String> createAccessToken(String name, TokenKind kind) async {
    if (kind == TokenKind.ingest) return createIngestToken(name);
    return await client.rpc(
          "create_access_token",
          params: {"token_name": name, "token_scopes": kind.scopes},
        )
        as String;
  }

  Future<void> revokeIngestToken(String id) =>
      client.from("ingest_tokens").update({"revoked": true}).eq("id", id);

  Future<List<Map<String, dynamic>>> ingestEvents() => client
      .from("ingest_events")
      .select("received_at, source, status, summary, transaction_uuid")
      .order("received_at", ascending: false)
      .limit(50);
}

/// What a personal token is for (the `scopes` the database stores).
enum TokenKind {
  ingest(["ingest"]),
  claudeRead(["mcp:read"]),
  claudeWrite(["mcp:read", "mcp:write"]);

  final List<String> scopes;

  const TokenKind(this.scopes);

  bool get isClaude => this != ingest;

  /// The kind of a row from [CloudStore.ingestTokens].
  static TokenKind of(Map<String, dynamic> token) {
    final List<dynamic> scopes = token["scopes"] as List<dynamic>? ?? const [];
    if (scopes.contains("mcp:write")) return claudeWrite;
    if (scopes.contains("mcp:read")) return claudeRead;
    return ingest;
  }
}

/// The Claude Code command that adds Flow as an MCP server.
String claudeMcpCommand(String cloudUrl, String token) =>
    "claude mcp add --transport http flow $cloudUrl/functions/v1/mcp "
    '--header "Authorization: Bearer $token"';

/// An account that earns interest: Flow adds it daily (see the
/// account_yields migration).
class AccountYield {
  final String accountUuid;
  final bool enabled;

  /// All must appear in an e-mail for it to update this account's rate.
  final List<String> emailKeywords;

  /// Percent, effective annual; null before the first rate.
  final double? annualRate;
  final DateTime? rateSince;

  /// manual, email or mcp
  final String? rateSource;

  const AccountYield({
    required this.accountUuid,
    this.enabled = true,
    this.emailKeywords = const [],
    this.annualRate,
    this.rateSince,
    this.rateSource,
  });

  /// [rates] newest first.
  factory AccountYield.fromRows(
    Map<String, dynamic> settings,
    Iterable<Map<String, dynamic>> rates,
  ) {
    final Map<String, dynamic>? current = rates.firstOrNull;
    return AccountYield(
      accountUuid: settings["account_uuid"] as String,
      enabled: settings["enabled"] != false,
      emailKeywords: [
        ...?(settings["email_keywords"] as List?)?.cast<String>(),
      ],
      annualRate: (current?["annual_rate"] as num?)?.toDouble(),
      rateSince: DateTime.tryParse(current?["effective_from"] as String? ?? ""),
      rateSource: current?["source"] as String?,
    );
  }
}
