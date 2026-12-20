import "package:flow/web/cloud_store.dart";
import "package:flow/web/format.dart";
import "package:flow/web/web_strings.dart";

/// Accounts of one kind, shown together with their total.
class AccountGroup {
  final String label;
  final List<CloudRow> accounts;

  /// Sum of the group per currency, e.g. "$ 32.064.072".
  final String totalLabel;

  const AccountGroup(this.label, this.accounts, this.totalLabel);
}

/// Whether the account holds debt (credit card, loan).
bool isDebtAccount(CloudRow account) =>
    const {"creditLine", "loan"}.contains(account.str("type"));

String _groupOf(CloudRow account) {
  if (account.flag("archived")) return "archived";
  return switch (account.str("type")) {
    "savings" || "asset" => "savings",
    "creditLine" || "loan" => "debt",
    _ => "available",
  };
}

/// Accounts grouped as available money, savings and investments, and debt
/// (then archived ones, with [includeArchived]), keeping the user's order.
List<AccountGroup> groupAccounts(
  CloudStore store, {
  bool includeArchived = false,
}) {
  final List<CloudRow> accounts = includeArchived
      ? store.accounts
      : store.activeAccounts;
  return [
    for (final String group in const [
      "available",
      "savings",
      "debt",
      "archived",
    ])
      if (accounts.where((a) => _groupOf(a) == group).toList()
          case final List<CloudRow> members when members.isNotEmpty)
        AccountGroup(
          S.get("accountGroup.$group"),
          members,
          _total(store, members),
        ),
  ];
}

String _total(CloudStore store, List<CloudRow> accounts) {
  final Map<String, double> byCurrency = {};
  for (final CloudRow account in accounts) {
    final String currency = account.str("currency") ?? "";
    byCurrency[currency] =
        (byCurrency[currency] ?? 0) + accountDisplayBalance(store, account);
  }
  return [
    for (final MapEntry(:key, :value) in byCurrency.entries)
      formatMoney(value, key),
  ].join(" · ");
}

/// The balance as people read it: what is owed, as a positive number, on
/// credit cards and loans.
double accountDisplayBalance(CloudStore store, CloudRow account) {
  final double balance = store.balanceOf(account.uuid);
  return isDebtAccount(account) ? -balance : balance;
}

/// One line under an account's name: "Deuda · disponible $ 4.605.500",
/// "9,25 % E.A. · +$ 38.210 este mes" or its type.
String accountDetail(CloudStore store, CloudRow account, double? monthYield) {
  final String currency = account.str("currency") ?? "";
  final AccountYield? accountYield = store.yields[account.uuid];
  final double balance = store.balanceOf(account.uuid);
  if (isDebtAccount(account)) {
    final double? limit = account.data["creditLimit"] == null
        ? null
        : account.num_("creditLimit");
    return [
      S.get(balance < 0 ? "debt" : "accountType.${account.str("type")}"),
      if (limit != null && limit > 0)
        S
            .get("available")
            .replaceAll("{amount}", formatMoney(limit + balance, currency)),
    ].join(" · ");
  }
  if (accountYield != null &&
      accountYield.enabled &&
      accountYield.annualRate != null) {
    return [
      "${formatRate(accountYield.annualRate!)} % E.A.",
      if (monthYield != null && monthYield > 0)
        S
            .get("earnedThisMonth")
            .replaceAll("{amount}", formatMoney(monthYield, currency)),
    ].join(" · ");
  }
  return S.get("accountType.${account.str("type") ?? "debit"}");
}
