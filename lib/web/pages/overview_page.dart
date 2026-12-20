import "package:flow/web/accounts_view.dart";
import "package:flow/web/analytics.dart";
import "package:flow/web/cloud_store.dart";
import "package:flow/web/widgets/entity_avatar.dart";
import "package:flow/web/format.dart";
import "package:flow/web/pages/accounts_page.dart";
import "package:flow/web/pages/transactions_page.dart";
import "package:flow/web/web_strings.dart";
import "package:flow/web/web_theme.dart";
import "package:flutter/material.dart";

class OverviewPage extends StatelessWidget {
  final CloudStore store;
  final VoidCallback onShowPending;

  const OverviewPage({
    super.key,
    required this.store,
    required this.onShowPending,
  });

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final List<CloudRow> accounts = store.activeAccounts;

    if (accounts.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(16.0),
        children: [QuickSetupCard(store: store)],
      );
    }

    final Map<String, double> totals = {};
    for (final CloudRow account in accounts) {
      if (account.flag("excludeFromTotalBalance")) continue;
      final String currency = account.str("currency") ?? "";
      totals[currency] =
          (totals[currency] ?? 0) + store.balanceOf(account.uuid);
    }

    final DateTime now = DateTime.now();
    final Map<String, Totals> month = totalsByCurrency(
      store.transactions.where(
        (tx) => isWithin(tx.transactionDate, Period.thisMonth.rangeAt(now)!),
      ),
    );
    final List<CloudRow> transactions = store.transactions;
    final int pending = transactions.where((tx) => tx.isPending).length;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16.0, 16.0, 16.0, 96.0),
      children: [
        for (final MapEntry(key: currency, value: total) in totals.entries)
          _StatCard(
            label: S.get("netWorth"),
            value: formatMoney(total, currency),
          ),
        for (final MapEntry(key: currency, value: totals) in month.entries)
          Row(
            spacing: 12.0,
            children: [
              Expanded(
                child: _StatCard(
                  label: S.get("incomeThisMonth"),
                  value: formatMoney(totals.income, currency),
                  color: context.flowColors.income,
                ),
              ),
              Expanded(
                child: _StatCard(
                  label: S.get("expenseThisMonth"),
                  value: formatMoney(totals.expense, currency),
                  color: context.flowColors.expense,
                ),
              ),
            ],
          ),
        if (pending > 0) ...[
          const SizedBox(height: 8.0),
          Card(
            child: ListTile(
              leading: const Icon(Icons.pending_actions_rounded),
              title: Text(
                S.get("pendingCount").replaceAll("{count}", "$pending"),
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: onShowPending,
            ),
          ),
        ],
        for (final AccountGroup group in groupAccounts(store)) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(4.0, 20.0, 4.0, 4.0),
            child: Row(
              children: [
                Expanded(
                  child: Text(group.label, style: theme.textTheme.titleMedium),
                ),
                Text(group.totalLabel, style: theme.textTheme.labelLarge),
              ],
            ),
          ),
          for (final CloudRow account in group.accounts)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 4.0),
              leading: EntityAvatar(row: account, size: 36.0),
              title: Text(account.str("name") ?? ""),
              subtitle: Text(accountDetail(store, account, null)),
              trailing: Text(
                formatMoney(
                  accountDisplayBalance(store, account),
                  account.str("currency") ?? "",
                ),
                style: theme.textTheme.titleSmall,
              ),
            ),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(4.0, 20.0, 4.0, 4.0),
          child: Text(
            S.get("recentActivity"),
            style: theme.textTheme.titleMedium,
          ),
        ),
        for (final CloudRow tx in transactions.take(10))
          TransactionTile(store: store, tx: tx),
      ],
    );
  }
}

class _StatCard extends StatelessWidget {
  final String label;
  final String value;
  final Color? color;

  const _StatCard({required this.label, required this.value, this.color});

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return SizedBox(
      width: double.infinity,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4.0,
            children: [
              Text(label, style: theme.textTheme.labelLarge),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  value,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
