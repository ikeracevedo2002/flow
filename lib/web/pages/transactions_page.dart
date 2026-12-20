import "package:flow/web/cloud_store.dart";
import "package:flow/web/format.dart";
import "package:flow/web/pages/transaction_dialog.dart";
import "package:flow/web/web_strings.dart";
import "package:flow/web/web_theme.dart";
import "package:flow/web/widgets/entity_avatar.dart";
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
      children.add(
        TransactionTile(store: widget.store, tx: tx, showDate: false),
      );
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

  /// Off under a day heading, where the date would repeat.
  final bool showDate;

  const TransactionTile({
    super.key,
    required this.store,
    required this.tx,
    this.showDate = true,
  });

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final CloudRow? account = store.row("account", tx.accountUuid);
    final CloudRow? category = store.row("category", tx.categoryUuid);
    final Color color = tx.isTransfer
        ? theme.colorScheme.onSurface
        : tx.amount >= 0
        ? context.flowColors.income
        : context.flowColors.expense;

    final IconData? source = tx.fromApplePay
        ? Icons.contactless_rounded
        : tx.fromEmail
        ? Icons.mail_rounded
        : null;

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16.0),
      leading: Badge(
        isLabelVisible: source != null,
        backgroundColor: theme.colorScheme.surface,
        offset: const Offset(4, 4),
        alignment: Alignment.bottomRight,
        label: Icon(source, size: 11.0, color: theme.colorScheme.primary),
        child: EntityAvatar(
          row: category,
          size: 36.0,
          fallbackIcon: tx.isTransfer
              ? Icons.swap_horiz_rounded
              : Icons.receipt_rounded,
        ),
      ),
      title: Text(
        tx.title.isEmpty ? "—" : tx.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.w500),
      ),
      subtitle: Text(
        [
          if (tx.isPending) S.get("pending"),
          category?.str("name") ??
              (tx.isTransfer ? S.get("transfer") : S.get("noCategory")),
          account?.str("name"),
          if (showDate) formatShortDate(tx.transactionDate),
        ].whereType<String>().join(" · "),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (tx.isPending && !tx.isTransfer)
            IconButton(
              tooltip: S.get("confirm"),
              visualDensity: VisualDensity.compact,
              color: theme.colorScheme.primary,
              icon: const Icon(Icons.check_circle_outline_rounded),
              onPressed: () => store.confirmTransaction(tx.uuid),
            ),
          Text(
            formatMoney(tx.amount, tx.currency),
            style: theme.textTheme.titleSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
      onTap: () => showTransactionDialog(context, store, existing: tx),
    );
  }
}
