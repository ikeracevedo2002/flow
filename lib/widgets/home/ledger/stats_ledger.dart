import "package:flow/data/money.dart";
import "package:flow/data/single_currency_flow.dart";
import "package:flow/data/spending_pace.dart";
import "package:flow/entity/category.dart";
import "package:flow/entity/transaction.dart";
import "package:flow/l10n/extensions.dart";
import "package:flow/objectbox.dart";
import "package:flow/objectbox/actions.dart";
import "package:flow/prefs/local_preferences.dart";
import "package:flow/theme/theme.dart";
import "package:flow/utils/primary_currency_dependent_state.dart";
import "package:flow/widgets/general/money_text.dart";
import "package:flow/widgets/general/money_text_builder.dart";
import "package:flow/widgets/general/spinner.dart";
import "package:flow/widgets/home/ledger/ledger_categories.dart";
import "package:flow/widgets/home/ledger/ledger_masthead.dart";
import "package:flow/widgets/home/ledger/ledger_page.dart";
import "package:flow/widgets/home/ledger/ledger_period_bar.dart";
import "package:flow/widgets/home/ledger/ledger_text.dart";
import "package:flow/widgets/home/ledger/pace_chart.dart";
import "package:flow/widgets/home/stats/bento/calendar_tile.dart";
import "package:flow/widgets/home/stats/bento/map_tile.dart";
import "package:flow/widgets/home/stats/bento/recurring_tile.dart";
import "package:flow/widgets/home/stats/bento/wrapped_tile.dart";
import "package:flutter/material.dart";
import "package:go_router/go_router.dart";
import "package:moment_dart/moment_dart.dart";

/// Stats tab of the desktop layout.
///
/// The story follows [range]: what was spent, how that compares with the
/// period before, and where it went. The margin holds insights that keep
/// their own time window.
class StatsLedger extends StatefulWidget {
  final TimeRange range;
  final ValueChanged<TimeRange> onRangeChanged;

  const StatsLedger({
    super.key,
    required this.range,
    required this.onRangeChanged,
  });

  @override
  State<StatsLedger> createState() => _StatsLedgerState();
}

/// Everything the story shows about one [range].
typedef _Report = ({
  TimeRange range,
  String currency,
  SpendingPace pace,
  SingleCurrencyFlow flow,
  List<CategorySpending> categories,
});

class _StatsLedgerState extends State<StatsLedger>
    with PrimaryCurrencyDependentState<StatsLedger> {
  _Report? _report;

  @override
  void didUpdateWidget(StatsLedger oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.range != widget.range) fetch();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final EdgeInsetsGeometry padding = LedgerPage.storyPadding(
          ledgerInset(constraints.maxWidth),
        );

        return LedgerPage(
          story: Column(
            children: [
              Padding(
                padding: padding.add(
                  const EdgeInsets.only(top: 20.0, bottom: 8.0),
                ),
                child: LedgerPeriodBar(
                  range: widget.range,
                  onChanged: widget.onRangeChanged,
                ),
              ),
              Expanded(
                child: switch (_report) {
                  null => const Spinner.center(),
                  _Report report => SingleChildScrollView(
                    primary: false,
                    padding: padding.add(const EdgeInsets.only(bottom: 48.0)),
                    child: _Story(report: report),
                  ),
                },
              ),
            ],
          ),
          margin: const _Insights(),
        );
      },
    );
  }

  @override
  Future<void> fetch() async {
    final TimeRange range = widget.range;
    final String currency = primaryCurrency;

    final (List<Transaction> transactions, List<Transaction> previous) = await (
      ObjectBox().transcationsByRange(range, includeTransfers: false),
      range is PageableRange
          ? ObjectBox().transcationsByRange(range.last, includeTransfers: false)
          : Future.value(<Transaction>[]),
    ).wait;

    // The period may have changed while the queries ran.
    if (!mounted || range != widget.range) return;

    setState(() {
      _report = (
        range: range,
        currency: currency,
        pace: SpendingPace.build(
          range: range,
          entries: transactions.map(_entryOf),
          previousEntries: previous.map(_entryOf),
          now: DateTime.now(),
          currency: currency,
          rates: rates,
        ),
        flow: SingleCurrencyFlow(currency: currency)
          ..addAll(transactions.map((t) => t.money), rates),
        categories: _spendingByCategory(transactions, currency),
      );
    });
  }

  static ({DateTime date, Money money}) _entryOf(Transaction transaction) =>
      (date: transaction.transactionDate, money: transaction.money);

  List<CategorySpending> _spendingByCategory(
    List<Transaction> transactions,
    String currency,
  ) {
    final Map<int?, Category?> categories = {};
    final Map<int?, SingleCurrencyFlow> flows = {};

    for (final Transaction transaction in transactions.expenses) {
      final Category? category = transaction.category.target;
      categories[category?.id] = category;
      flows
          .putIfAbsent(
            category?.id,
            () => SingleCurrencyFlow(currency: currency),
          )
          .add(transaction.money, rates);
    }

    return [
      for (final MapEntry(:key, :value) in flows.entries)
        if (value.expenseSum != 0)
          (category: categories[key], amount: value.expenseSum.abs()),
    ]..sort((a, b) => b.amount.compareTo(a.amount));
  }
}

/// What was spent in a period, how it adds up and where it went.
class _Story extends StatelessWidget {
  final _Report report;

  const _Story({required this.report});

  @override
  Widget build(BuildContext context) {
    final SpendingPace pace = report.pace;
    final TimeRange range = report.range;

    return Column(
      crossAxisAlignment: .stretch,
      children: [
        LedgerCaption("tabs.stats.analytics.pace.totalSpent".t(context)),
        MoneyText(
          Money(pace.total, report.currency),
          autoSize: true,
          tapToToggleAbbreviation: true,
          initiallyAbbreviated: !LocalPreferences().preferFullAmounts.get(),
          style: context.textTheme.displayLarge?.copyWith(
            fontSize: 88.0,
            height: 1.1,
            letterSpacing: -1.5,
          ),
        ),
        const SizedBox(height: 4.0),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640.0),
            child: _PaceSummary(pace: pace, currency: report.currency),
          ),
        ),
        const SizedBox(height: 20.0),
        PaceChart(
          pace: pace,
          currency: report.currency,
          label: ledgerPeriodName(context, range),
          previousLabel: range is PageableRange
              ? ledgerPeriodName(context, range.last)
              : null,
        ),
        const SizedBox(height: 16.0),
        _Figures(report: report),
        const SizedBox(height: 28.0),
        LedgerCategories(
          range: range,
          categories: report.categories,
          currency: report.currency,
        ),
      ],
    );
  }
}

/// Compares the period with the one before it and says where it's heading.
class _PaceSummary extends StatelessWidget {
  final SpendingPace pace;
  final String currency;

  const _PaceSummary({required this.pace, required this.currency});

  @override
  Widget build(BuildContext context) {
    final double? difference = pace.difference;
    final double? projected = pace.total > 0 ? pace.projected : null;
    if (difference == null && projected == null) return const SizedBox.shrink();

    return MoneyTextBuilder(
      money: Money(difference ?? 0.0, currency),
      abbreviate: true,
      displayAbsoluteAmount: true,
      builder: (_, differenceText, _) => MoneyTextBuilder(
        money: Money(projected ?? 0.0, currency),
        abbreviate: true,
        builder: (context, projectedText, _) => Text.rich(
          TextSpan(
            children: [
              if (difference != null)
                ...fillLedgerTemplate(
                  context,
                  _comparisonKey(difference).t(context),
                  {"amount": differenceText},
                ),
              if (projected != null) ...[
                if (difference != null) const TextSpan(text: " "),
                ...fillLedgerTemplate(
                  context,
                  "tabs.stats.ledger.projection".t(context),
                  {"amount": projectedText},
                ),
              ],
            ],
          ),
          style: ledgerItalic(context, fontSize: 23.0),
        ),
      ),
    );
  }

  String _comparisonKey(double difference) =>
      switch ((pace.ongoing, difference >= 0)) {
        (true, true) => "tabs.stats.ledger.aheadSoFar",
        (true, false) => "tabs.stats.ledger.behindSoFar",
        (false, true) => "tabs.stats.ledger.more",
        (false, false) => "tabs.stats.ledger.less",
      };
}

/// Strip of supporting figures; opens the cash flow page.
class _Figures extends StatelessWidget {
  final _Report report;

  const _Figures({required this.report});

  @override
  Widget build(BuildContext context) {
    final FlowSurfaces surfaces = Theme.of(context).extension<FlowSurfaces>()!;
    final SpendingPace pace = report.pace;

    final List<(String, Money)> figures = [
      ("tabs.stats.analytics.income", report.flow.totalIncome),
      ("tabs.stats.analytics.cashFlow", report.flow.totalFlow),
      (
        "tabs.stats.analytics.pace.perDay",
        Money(pace.dailyAverage, report.currency),
      ),
      if (pace.projected case double projected)
        (
          "tabs.stats.analytics.pace.projected",
          Money(projected, report.currency),
        ),
    ];

    return InkWell(
      onTap: () => context.push("/stats/cash-flow"),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12.0),
        decoration: BoxDecoration(
          border: Border.symmetric(
            horizontal: BorderSide(color: surfaces.border),
          ),
        ),
        child: Row(
          spacing: 16.0,
          children: [
            for (final (String label, Money money) in figures)
              Expanded(
                child: Column(
                  crossAxisAlignment: .start,
                  spacing: 2.0,
                  children: [
                    Text(
                      label.t(context),
                      style: context.textTheme.labelMedium?.semi(context),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    MoneyText(
                      money,
                      autoSize: true,
                      style: context.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Insights that don't follow the selected period.
///
/// Net worth isn't among them because it leads the accounts tab.
class _Insights extends StatelessWidget {
  const _Insights();

  @override
  Widget build(BuildContext context) => const Column(
    crossAxisAlignment: .stretch,
    children: [WrappedTile(), CalendarTile(), RecurringTile(), MapTile()],
  );
}
