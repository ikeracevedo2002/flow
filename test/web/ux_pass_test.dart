import "package:flow/web/accounts_view.dart";
import "package:flow/web/analytics.dart";
import "package:flow/web/cloud_store.dart";
import "package:flow/web/format.dart";
import "package:flutter_test/flutter_test.dart";
import "package:intl/intl.dart";
import "package:supabase_flutter/supabase_flutter.dart";

const String _nbsp = "\u00A0";

CloudRow _row(String type, String uuid, Map<String, dynamic> data) =>
    CloudRow(type: type, uuid: uuid, rev: 1, deleted: false, data: data);

CloudRow _tx(
  String uuid,
  double amount, {
  String account = "nu",
  List<String> tags = const [],
  String? subtype,
  String? extra,
}) => _row("transaction", uuid, {
  "uuid": uuid,
  "title": uuid,
  "amount": amount,
  "currency": "COP",
  "accountUuid": account,
  "transactionDate": DateTime.now().toUtc().toIso8601String(),
  "isPending": false,
  "extraTags": tags,
  "subtype": subtype,
  "extra": extra,
});

CloudRow _account(String uuid, String type, {double? creditLimit}) => _row(
  "account",
  uuid,
  {"name": uuid, "currency": "COP", "type": type, "creditLimit": creditLimit},
);

void main() {
  setUpAll(() => Intl.defaultLocale = "es");

  test("pesos are written the Colombian way, without cents", () {
    expect(formatMoney(60535522, "COP"), "\$${_nbsp}60.535.522");
    expect(formatMoney(-48900, "COP"), "-\$${_nbsp}48.900");
    expect(formatMoney(1234.5, "EUR"), "1.234,50$_nbsp€");
    expect(formatMoneyCompact(2483500, "COP"), startsWith("\$$_nbsp"));
    expect(formatAmountInput(48900, "COP"), "48.900");
    expect(parseUserNumber(formatAmountInput(48900, "COP")), 48900);
  });

  test("transfers, interest and balance fixes aren't income or spending", () {
    expect(countsAsFlow(_tx("a", -5000)), isTrue);
    expect(countsAsFlow(_tx("b", 6000, tags: ["flow:yield"])), isFalse);
    expect(countsAsFlow(_tx("c", 900000, subtype: "updateBalance")), isFalse);
    expect(
      countsAsFlow(
        _tx("d", -800000, extra: '[{"key":"@flow/default-transfer"}]'),
      ),
      isFalse,
    );
  });

  test("a transfer knows its other side", () {
    final CloudRow side = _tx(
      "from",
      -800000,
      extra: '[{"key":"@flow/default-transfer","relatedTransactionUuid":"to"}]',
    );
    expect(side.transferPartnerUuid, "to");
    expect(_tx("plain", -1).transferPartnerUuid, isNull);
  });

  test("accounts are grouped, and debt reads as a positive amount", () {
    final CloudStore store = CloudStore(
      SupabaseClient(
        "http://localhost",
        "anon",
        authOptions: const AuthClientOptions(autoRefreshToken: false),
      ),
    );
    // ignore: invalid_use_of_visible_for_testing_member
    store.debugLoad([
      _account("nu", "debit"),
      _account("casa", "savings"),
      _account("rappi", "creditLine", creditLimit: 1000000),
      _tx("salary", 2000000),
      _tx("card", -300000, account: "rappi"),
      _tx("interest", 6000, account: "casa", tags: ["flow:yield"]),
    ]);

    final List<AccountGroup> groups = groupAccounts(store);
    expect(groups.map((g) => g.accounts.single.uuid), ["nu", "casa", "rappi"]);

    final CloudRow rappi = store.row("account", "rappi")!;
    expect(accountDisplayBalance(store, rappi), 300000);
    expect(accountDetail(store, rappi, null), contains("700.000"));

    expect(
      yieldsByAccount(
        store.transactions,
        "COP",
        Period.thisMonth.rangeAt(DateTime.now())!,
      ),
      {"casa": 6000},
    );
  });
}
