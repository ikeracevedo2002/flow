import "package:flow/web/cloud_store.dart";
import "package:flow/web/format.dart";
import "package:flow/web/pages/transaction_dialog.dart";
import "package:flow/web/web_strings.dart";
import "package:flow/web/web_theme.dart";
import "package:flutter/material.dart";

enum _Filter { all, pending, automatic }

class TransactionsPage extends StatefulWidget {
  final CloudStore store;
  final bool initiallyOnlyPending;

  const TransactionsPage({
    super.key,
    required this.store,
    this.initiallyOnlyPending = false,
  });

  @override
  State<TransactionsPage> createState() => _TransactionsPageState();
}

class _TransactionsPageState extends State<TransactionsPage> {
  late _Filter _filter = widget.initiallyOnlyPending
      ? _Filter.pending
      : _Filter.all;
  String _query = "";

  @override
  Widget build(BuildContext context) {
    final String query = _query.trim().toLowerCase();
    final List<CloudRow> transactions = widget.store.transactions.where((tx) {
      if (_filter == _Filter.pending && !tx.isPending) return false;
      if (_filter == _Filter.automatic && !tx.isAutoImported) return false;
      if (query.isEmpty) return true;
      final String category =
          widget.store.row("category", tx.categoryUuid)?.str("name") ?? "";
      return "${tx.title} ${tx.str("description") ?? ""} $category"
          .toLowerCase()
          .contains(query);
    }).toList();

    // Group by day
    final List<Widget> children = [];
    DateTime? currentDay;
    for (final CloudRow tx in transactions.take(500)) {
      final DateTime day = DateUtils.dateOnly(tx.transactionDate);
      if (day != currentDay) {
        currentDay = day;
        children.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(16.0, 16.0, 16.0, 4.0),
            child: Text(
              formatDay(day),
              style: Theme.of(context).textTheme.labelLarge,
            ),
          ),
        );
      }
      children.add(TransactionTile(store: widget.store, tx: tx));
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16.0, 16.0, 16.0, 8.0),
          child: TextField(
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search_rounded),
              hintText: S.get("search"),
            ),
            onChanged: (value) => setState(() => _query = value),
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16.0),
          child: Row(
            spacing: 8.0,
            children: [
              for (final (_Filter filter, String label) in [
                (_Filter.all, S.get("all")),
                (_Filter.pending, S.get("pendingReview")),
                (_Filter.automatic, S.get("autoImported")),
              ])
                ChoiceChip(
                  label: Text(label),
                  selected: _filter == filter,
                  onSelected: (_) => setState(() => _filter = filter),
                ),
            ],
          ),
        ),
        Expanded(
          child: children.isEmpty
              ? Center(child: Text(S.get("noTransactions")))
              : ListView(
                  padding: const EdgeInsets.only(bottom: 96.0),
                  children: children,
                ),
        ),
      ],
    );
  }
}

class TransactionTile extends StatelessWidget {
  final CloudStore store;
  final CloudRow tx;

  const TransactionTile({super.key, required this.store, required this.tx});

  @override
  Widget build(BuildContext context) {
    final CloudRow? account = store.row("account", tx.accountUuid);
    final CloudRow? category = store.row("category", tx.categoryUuid);
    final Color color = tx.isTransfer
        ? Theme.of(context).colorScheme.onSurface
        : tx.amount >= 0
        ? context.flowColors.income
        : context.flowColors.expense;

    final IconData icon = tx.isTransfer
        ? Icons.swap_horiz_rounded
        : tx.fromApplePay
        ? Icons.contactless_rounded
        : tx.fromEmail
        ? Icons.mail_rounded
        : Icons.receipt_rounded;

    return ListTile(
      leading: Icon(icon),
      title: Text(
        tx.title.isEmpty ? "—" : tx.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        [
          account?.str("name"),
          category?.str("name"),
          formatDateTime(tx.transactionDate),
        ].whereType<String>().join(" · "),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 8.0,
        children: [
          if (tx.isPending)
            IconButton(
              tooltip: S.get("confirm"),
              icon: const Icon(Icons.check_circle_outline_rounded),
              onPressed: () => store.confirmTransaction(tx.uuid),
            ),
          Text(
            formatMoney(tx.amount, tx.currency),
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: color,
              fontStyle: tx.isPending ? FontStyle.italic : null,
            ),
          ),
        ],
      ),
      onTap: () => showTransactionDialog(context, store, existing: tx),
    );
  }
}
