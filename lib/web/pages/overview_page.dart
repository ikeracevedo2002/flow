import "package:flow/web/cloud_store.dart";
import "package:flow/web/format.dart";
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
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32.0),
          child: Text(S.get("noAccounts"), textAlign: TextAlign.center),
        ),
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
    final DateTime monthStart = DateTime(now.year, now.month);
    final Map<String, (double, double)> month = {};
    final List<CloudRow> transactions = store.transactions;
    for (final CloudRow tx in transactions) {
      if (tx.transactionDate.isBefore(monthStart) || tx.isTransfer) continue;
      final (double income, double expense) = month[tx.currency] ?? (0, 0);
      month[tx.currency] = tx.amount >= 0
          ? (income + tx.amount, expense)
          : (income, expense + tx.amount);
    }
    final int pending = transactions.where((tx) => tx.isPending).length;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16.0, 16.0, 16.0, 96.0),
      children: [
        Wrap(
          spacing: 12.0,
          runSpacing: 12.0,
          children: [
            for (final MapEntry(key: currency, value: total) in totals.entries)
              _StatCard(
                label: "${S.get("total")} · $currency",
                value: formatMoney(total, currency),
              ),
            for (final MapEntry(key: currency, value: (income, expense))
                in month.entries) ...[
              _StatCard(
                label: "${S.get("income")} · ${S.get("thisMonth")}",
                value: formatMoney(income, currency),
                color: context.flowColors.income,
              ),
              _StatCard(
                label: "${S.get("expense")} · ${S.get("thisMonth")}",
                value: formatMoney(expense.abs(), currency),
                color: context.flowColors.expense,
              ),
            ],
          ],
        ),
        if (pending > 0) ...[
          const SizedBox(height: 16.0),
          Card(
            child: ListTile(
              leading: const Icon(Icons.pending_actions_rounded),
              title: Text("${S.get("pendingReview")}: $pending"),
              subtitle: Text(S.get("pendingReviewHint")),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: onShowPending,
            ),
          ),
        ],
        const SizedBox(height: 24.0),
        Text(S.get("accounts"), style: theme.textTheme.titleLarge),
        const SizedBox(height: 8.0),
        for (final CloudRow account in accounts)
          ListTile(
            leading: const Icon(Icons.account_balance_wallet_rounded),
            title: Text(account.str("name") ?? ""),
            subtitle: Text(account.str("type") ?? ""),
            trailing: Text(
              formatMoney(
                store.balanceOf(account.uuid),
                account.str("currency") ?? "",
              ),
              style: theme.textTheme.titleMedium,
            ),
          ),
        const SizedBox(height: 24.0),
        Text(S.get("transactions"), style: theme.textTheme.titleLarge),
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
      width: 240.0,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4.0,
            children: [
              Text(label, style: theme.textTheme.labelLarge),
              Text(
                value,
                style: theme.textTheme.headlineSmall?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
