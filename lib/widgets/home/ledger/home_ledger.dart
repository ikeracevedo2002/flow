import "package:flow/data/exchange_rates.dart";
import "package:flow/data/flow_timeline.dart";
import "package:flow/data/single_currency_flow.dart";
import "package:flow/data/transaction_filter.dart";
import "package:flow/data/transactions_filter/time_range.dart";
import "package:flow/entity/transaction.dart";
import "package:flow/l10n/extensions.dart";
import "package:flow/objectbox/actions.dart";
import "package:flow/prefs/local_preferences.dart";
import "package:flow/services/currency_registry.dart";
import "package:flow/services/exchange_rates.dart";
import "package:flow/services/user_preferences.dart";
import "package:flow/theme/theme.dart";
import "package:flow/widgets/general/spinner.dart";
import "package:flow/widgets/home/home/no_transactions.dart";
import "package:flow/widgets/home/ledger/flow_river.dart";
import "package:flow/widgets/home/ledger/ledger_lede.dart";
import "package:flow/widgets/home/ledger/ledger_masthead.dart";
import "package:flow/widgets/home/ledger/ledger_row.dart";
import "package:flow/widgets/home/ledger/ledger_side_column.dart";
import "package:flow/widgets/home/ledger/sliver_ledger.dart";
import "package:flow/widgets/rates_missing_error_box.dart";
import "package:flow/widgets/transactions_selection_controller.dart";
import "package:flutter/material.dart";
import "package:go_router/go_router.dart";
import "package:moment_dart/moment_dart.dart";

/// Home tab of the desktop layout, set like a page from a journal.
///
/// The period's result is the headline, followed by a river of money in and
/// out, and the transactions in columns. Balances run down the margin.
class HomeLedger extends StatelessWidget {
  final ScrollController? scrollController;

  /// Row of filter chips; stays visible while scrolling.
  final Widget filterHead;
  final TransactionFilter filter;
  final bool isFilterModified;

  /// Transactions matching [filter], or `null` while they load.
  final List<Transaction>? transactions;

  /// Anything dated after this is listed as pending.
  final DateTime now;
  final TransactionsSelectionController selection;
  final Widget? notification;

  const HomeLedger({
    super.key,
    required this.filterHead,
    required this.filter,
    required this.isFilterModified,
    required this.transactions,
    required this.now,
    required this.selection,
    this.scrollController,
    this.notification,
  });

  static const double _sideWidth = 300.0;

  @override
  Widget build(BuildContext context) {
    final FlowSurfaces surfaces = Theme.of(context).extension<FlowSurfaces>()!;

    return LayoutBuilder(
      builder: (context, constraints) {
        final double inset = ledgerInset(constraints.maxWidth);

        return Column(
          children: [
            _Dateline(inset: inset, count: transactions?.renderableCount),
            Expanded(
              child: Row(
                crossAxisAlignment: .stretch,
                children: [
                  Expanded(child: _buildStory(context, inset)),
                  Container(
                    width: _sideWidth + inset,
                    margin: const EdgeInsets.only(top: 24.0),
                    decoration: BoxDecoration(
                      border: BorderDirectional(
                        start: BorderSide(color: surfaces.border),
                      ),
                    ),
                    child: SingleChildScrollView(
                      primary: false,
                      padding: EdgeInsetsDirectional.fromSTEB(
                        28.0,
                        0.0,
                        inset,
                        24.0,
                      ),
                      child: const LedgerSideColumn(),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildStory(BuildContext context, double inset) {
    final EdgeInsetsGeometry margins = EdgeInsetsDirectional.only(
      start: inset,
      end: 40.0,
    );
    final List<Transaction>? transactions = this.transactions;

    return ValueListenableBuilder(
      valueListenable: ExchangeRatesService().exchangeRatesCache,
      builder: (context, ratesSet, _) => CustomScrollView(
        controller: scrollController,
        slivers: [
          PinnedHeaderSliver(
            child: ColoredBox(
              color: context.colorScheme.surface,
              child: Padding(
                padding: margins.add(const EdgeInsets.only(top: 8.0)),
                child: filterHead,
              ),
            ),
          ),
          if (transactions == null)
            const SliverFillRemaining(child: Spinner())
          else if (transactions.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: NoTransactions(isFilterModified: isFilterModified),
            )
          else
            SliverPadding(
              padding: margins.add(const EdgeInsets.only(bottom: 48.0)),
              sliver: SliverMainAxisGroup(
                slivers: _buildEntries(
                  context,
                  transactions,
                  ratesSet?.get(UserPreferencesService().primaryCurrency),
                ),
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _buildEntries(
    BuildContext context,
    List<Transaction> transactions,
    ExchangeRates? rates,
  ) {
    final bool combineTransfers =
        filter.accounts == null && UserPreferencesService().combineTransfers;

    bool isPending(Transaction t) =>
        t.isPending == true || t.transactionDate.isAfter(now);

    // A combined transfer is shown once, by its outgoing half. A pending one
    // is confirmed as a pair, so it is always combined.
    final List<Transaction> pending = transactions
        .where(isPending)
        .where((t) => !t.isTransfer || t.amount.isNegative)
        .toList();
    final List<Transaction> settled = transactions
        .where((t) => !isPending(t))
        .toList();

    final Map<TimeRange, List<Transaction>> groups = settled
        .where((t) => !combineTransfers || !t.isTransfer || t.amount.isNegative)
        .groupByRange(rangeFn: filter.groupBy.fromTransaction);

    final bool missingRates =
        rates == null &&
        TransitiveLocalPreferences().usesNonPrimaryCurrency.get();

    return [
      SliverToBoxAdapter(
        child: Column(
          crossAxisAlignment: .stretch,
          children: [
            const SizedBox(height: 12.0),
            ?notification,
            if (missingRates) const RatesMissingErrorBox(),
            _LeadStory(
              filter: filter,
              transactions: settled.nonTransfers.toList(),
              rates: rates,
              now: now,
            ),
            if (pending.isNotEmpty)
              _PendingEntries(
                transactions: pending,
                combineTransfers: true,
                selection: selection,
              ),
          ],
        ),
      ),
      SliverLedger(
        transactions: groups,
        groupBy: filter.groupBy,
        combineTransfers: combineTransfers,
        rates: rates,
        selection: selection,
      ),
    ];
  }
}

/// Thin strip under the masthead with today's date, entry count and currency.
class _Dateline extends StatelessWidget {
  final double inset;
  final int? count;

  const _Dateline({required this.inset, required this.count});

  @override
  Widget build(BuildContext context) {
    final FlowSurfaces surfaces = Theme.of(context).extension<FlowSurfaces>()!;
    final String currency = UserPreferencesService().primaryCurrency;

    return Container(
      padding: EdgeInsets.symmetric(horizontal: inset, vertical: 7.0),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: surfaces.border)),
      ),
      child: DefaultTextStyle.merge(
        style: context.textTheme.labelSmall
            ?.semi(context)
            .copyWith(letterSpacing: 1.4),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        child: Row(
          children: [
            Expanded(
              child: Text(Moment.now().format("dddd, LL").toUpperCase()),
            ),
            if (count case int count)
              Text(
                "tabs.home.transactionsCount".t(context, count).toUpperCase(),
              ),
            Expanded(
              child: Text(
                CurrencyRegistryService().groupedCurrencies[currency]?.name
                        .toUpperCase() ??
                    currency,
                textAlign: TextAlign.end,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Headline figure, summary and river for settled, non-transfer transactions.
class _LeadStory extends StatelessWidget {
  final TransactionFilter filter;
  final List<Transaction> transactions;
  final ExchangeRates? rates;
  final DateTime now;

  const _LeadStory({
    required this.filter,
    required this.transactions,
    required this.rates,
    required this.now,
  });

  @override
  Widget build(BuildContext context) {
    final String currency = UserPreferencesService().primaryCurrency;
    final SingleCurrencyFlow flow = SingleCurrencyFlow(currency: currency)
      ..addAll(transactions.map((t) => t.money), rates);

    return Column(
      crossAxisAlignment: .stretch,
      children: [
        LedgerLede(
          period: _periodLabel(context),
          flow: flow,
          topCategory: _topCategory(currency, flow),
        ),
        const SizedBox(height: 20.0),
        FlowRiver(
          timeline: FlowTimeline.build(
            range: filter.range?.range,
            entries: transactions.map(
              (t) => (date: t.transactionDate, money: t.money),
            ),
            now: now,
            currency: currency,
            rates: rates,
          ),
        ),
      ],
    );
  }

  String _periodLabel(BuildContext context) => switch (filter.range?.preset) {
    TransactionFilterTimeRangePreset.last30Days =>
      "select.timeRange.last30Days".t(context),
    TransactionFilterTimeRangePreset.allTime => "select.timeRange.allTime".t(
      context,
    ),
    _ => filter.range?.range?.format() ?? "select.timeRange.allTime".t(context),
  };

  TopCategory? _topCategory(String currency, SingleCurrencyFlow total) {
    if (total.expenseSum == 0) return null;

    final Map<String, SingleCurrencyFlow> byCategory = {};
    for (final Transaction transaction in transactions.expenses) {
      final String? name = transaction.category.target?.name;
      if (name == null) continue;
      byCategory
          .putIfAbsent(name, () => SingleCurrencyFlow(currency: currency))
          .add(transaction.money, rates);
    }
    if (byCategory.isEmpty) return null;

    final top = byCategory.entries.reduce(
      (a, b) => a.value.expenseSum <= b.value.expenseSum ? a : b,
    );

    return (name: top.key, share: top.value.expenseSum / total.expenseSum);
  }
}

/// Transactions waiting for confirmation or dated in the future.
class _PendingEntries extends StatelessWidget {
  final List<Transaction> transactions;
  final bool combineTransfers;
  final TransactionsSelectionController selection;

  const _PendingEntries({
    required this.transactions,
    required this.combineTransfers,
    required this.selection,
  });

  /// The rest is one click away, behind "See all".
  static const int _limit = 5;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 20.0),
      child: Column(
        crossAxisAlignment: .stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: LedgerCaption(
                  "tabs.home.pendingTransactions".t(
                    context,
                    transactions.length,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => context.push("/transactions/pending"),
                child: Text("tabs.home.pendingTransactions.seeAll".t(context)),
              ),
            ],
          ),
          for (final Transaction transaction in transactions.take(_limit))
            LedgerRow(
              key: ValueKey(transaction.uuid),
              transaction: transaction,
              combineTransfers: combineTransfers,
              showDate: true,
              selection: selection,
            ),
        ],
      ),
    );
  }
}
