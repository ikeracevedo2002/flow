import "dart:math" as math;

import "package:fl_chart/fl_chart.dart";
import "package:flow/web/accounts_view.dart";
import "package:flow/web/analytics.dart";
import "package:flow/web/cloud_store.dart";
import "package:flow/web/format.dart";
import "package:flow/web/pages/accounts_page.dart";
import "package:flow/web/web_strings.dart";
import "package:flow/web/web_theme.dart";
import "package:flow/web/widgets/entity_avatar.dart";
import "package:flow/web/widgets/panel.dart";
import "package:flutter/material.dart";
import "package:intl/intl.dart";

/// The desktop dashboard: headline numbers for this month, a year of income
/// and spending, where the money went, recent activity and accounts.
class DesktopOverview extends StatefulWidget {
  final CloudStore store;
  final VoidCallback onShowPending;
  final VoidCallback onShowTransactions;
  final ValueChanged<CloudRow> onOpenTransaction;

  /// Opens the transactions of a category in a month.
  final void Function(String? categoryUuid, DateTimeRange month) onShowCategory;

  const DesktopOverview({
    super.key,
    required this.store,
    required this.onShowPending,
    required this.onShowTransactions,
    required this.onOpenTransaction,
    required this.onShowCategory,
  });

  @override
  State<DesktopOverview> createState() => _DesktopOverviewState();
}

class _DesktopOverviewState extends State<DesktopOverview> {
  /// First day of the month the dashboard shows.
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);

  /// How many months the cash flow chart covers.
  int _chartMonths = 12;

  CloudStore get store => widget.store;

  @override
  Widget build(BuildContext context) {
    if (store.activeAccounts.isEmpty) {
      return Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720.0),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(32.0, 0.0, 32.0, 32.0),
            children: [QuickSetupCard(store: store)],
          ),
        ),
      );
    }

    final DateTime now = DateTime.now();
    final DateTime thisMonthStart = DateTime(now.year, now.month);
    final DateTimeRange range = DateTimeRange(
      start: _month,
      end: DateTime(_month.year, _month.month + 1),
    );
    final String currency = primaryCurrency(store);
    final List<CloudRow> transactions = store.transactions;
    final List<MonthTotals> months = monthlyTotals(
      transactions,
      currency,
      months: _chartMonths,
      now: _month,
    );
    final List<MonthTotals> lastTwo = monthlyTotals(
      transactions,
      currency,
      months: 2,
      now: _month,
    );
    final Map<String, double> yields = yieldsByAccount(
      transactions,
      currency,
      range,
    );
    final int pending = transactions.where((tx) => tx.isPending).length;

    return LayoutBuilder(
      builder: (context, constraints) {
        final bool twoColumns = constraints.maxWidth >= 980.0;
        final List<Widget> left = [
          _CashflowPanel(
            months: months,
            currency: currency,
            chartMonths: _chartMonths,
            onChartMonths: (value) => setState(() => _chartMonths = value),
          ),
          _RecentPanel(
            store: store,
            transactions: transactions
                .where((tx) => isWithin(tx.transactionDate, range))
                .take(8)
                .toList(),
            onShowAll: widget.onShowTransactions,
            onOpen: widget.onOpenTransaction,
          ),
        ];
        final List<Widget> right = [
          _CategoriesPanel(
            store: store,
            currency: currency,
            range: range,
            onShowCategory: (uuid) => widget.onShowCategory(uuid, range),
          ),
          _AccountsPanel(store: store, yields: yields),
        ];

        return ListView(
          padding: const EdgeInsets.fromLTRB(32.0, 8.0, 32.0, 40.0),
          children: [
            _MonthPicker(
              month: _month,
              canGoForward: _month.isBefore(thisMonthStart),
              onChanged: (month) => setState(() => _month = month),
            ),
            const SizedBox(height: 12.0),
            _KpiRow(
              store: store,
              currency: currency,
              thisMonth: lastTwo.last.totals,
              lastMonth: lastTwo.first.totals,
              yieldTotal: yields.values.fold(0.0, (a, b) => a + b),
              isCurrentMonth: _month == thisMonthStart,
            ),
            if (pending > 0) ...[
              const SizedBox(height: 16.0),
              _PendingBanner(count: pending, onTap: widget.onShowPending),
            ],
            const SizedBox(height: 20.0),
            if (twoColumns)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 20.0,
                children: [
                  Expanded(
                    flex: 3,
                    child: Column(spacing: 20.0, children: left),
                  ),
                  Expanded(
                    flex: 2,
                    child: Column(spacing: 20.0, children: right),
                  ),
                ],
              )
            else
              Column(spacing: 20.0, children: [...left, ...right]),
          ],
        );
      },
    );
  }
}

/// "‹ diciembre de 2026 ›" to move the whole dashboard between months.
class _MonthPicker extends StatelessWidget {
  final DateTime month;
  final bool canGoForward;
  final ValueChanged<DateTime> onChanged;

  const _MonthPicker({
    required this.month,
    required this.canGoForward,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final DateTime now = DateTime.now();
    final DateTime current = DateTime(now.year, now.month);
    return Row(
      spacing: 4.0,
      children: [
        IconButton(
          tooltip: S.get("previousMonth"),
          onPressed: () => onChanged(DateTime(month.year, month.month - 1)),
          icon: const Icon(Icons.chevron_left_rounded),
        ),
        SizedBox(
          width: 230.0,
          child: Text(
            toBeginningOfSentenceCase(DateFormat.yMMMM().format(month)),
            textAlign: TextAlign.center,
            maxLines: 1,
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
        ),
        IconButton(
          tooltip: S.get("nextMonth"),
          onPressed: canGoForward
              ? () => onChanged(DateTime(month.year, month.month + 1))
              : null,
          icon: const Icon(Icons.chevron_right_rounded),
        ),
        if (month != current)
          TextButton(
            onPressed: () => onChanged(current),
            child: Text(S.get("thisMonth")),
          ),
      ],
    );
  }
}

class _KpiRow extends StatelessWidget {
  final CloudStore store;
  final String currency;
  final Totals thisMonth;
  final Totals lastMonth;
  final double yieldTotal;
  final bool isCurrentMonth;

  const _KpiRow({
    required this.store,
    required this.currency,
    required this.thisMonth,
    required this.lastMonth,
    required this.yieldTotal,
    required this.isCurrentMonth,
  });

  @override
  Widget build(BuildContext context) {
    final Map<String, double> balances = {};
    for (final CloudRow account in store.activeAccounts) {
      if (account.flag("excludeFromTotalBalance")) continue;
      final String accountCurrency = account.str("currency") ?? "";
      balances[accountCurrency] =
          (balances[accountCurrency] ?? 0) + store.balanceOf(account.uuid);
    }
    final List<String> otherBalances = [
      for (final MapEntry(:key, :value) in balances.entries)
        if (key != currency) formatMoney(value, key),
    ];
    final double? savingsRate = thisMonth.savingsRate;

    final List<Widget> cards = [
      _Kpi(
        icon: Icons.account_balance_rounded,
        label: S.get("netWorth"),
        value: formatMoney(balances[currency] ?? 0, currency),
        footer: otherBalances.isEmpty ? null : "+ ${otherBalances.join(" · ")}",
      ),
      _Kpi(
        icon: Icons.north_east_rounded,
        label: S.get(isCurrentMonth ? "incomeThisMonth" : "incomeMonth"),
        value: formatMoney(thisMonth.income, currency),
        valueColor: context.flowColors.income,
        change: change(thisMonth.income, lastMonth.income),
      ),
      _Kpi(
        icon: Icons.south_east_rounded,
        label: S.get(isCurrentMonth ? "expenseThisMonth" : "expenseMonth"),
        value: formatMoney(thisMonth.expense, currency),
        valueColor: context.flowColors.expense,
        change: change(thisMonth.expense, lastMonth.expense),
        lowerIsBetter: true,
      ),
      _Kpi(
        icon: Icons.savings_rounded,
        label: S.get(isCurrentMonth ? "savedThisMonth" : "savedMonth"),
        value: formatMoney(thisMonth.net, currency),
        footer: savingsRate == null
            ? null
            : S
                  .get("savingsRate")
                  .replaceAll(
                    "{rate}",
                    NumberFormat.percentPattern().format(savingsRate),
                  ),
      ),
      if (yieldTotal > 0)
        _Kpi(
          icon: Icons.trending_up_rounded,
          label: S.get(isCurrentMonth ? "yieldThisMonth" : "yieldMonth"),
          value: formatMoney(yieldTotal, currency),
          valueColor: context.flowColors.income,
          footer: S.get("yieldKpiHint"),
        ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final int perRow = constraints.maxWidth >= 1000.0
            ? cards.length
            : constraints.maxWidth >= 560.0
            ? 2
            : 1;
        final double width =
            (constraints.maxWidth - 16.0 * (perRow - 1)) / perRow;
        return Wrap(
          spacing: 16.0,
          runSpacing: 16.0,
          children: [
            for (final Widget card in cards)
              SizedBox(width: width, child: card),
          ],
        );
      },
    );
  }
}

class _Kpi extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final Color? valueColor;
  final String? footer;
  final double? change;
  final bool lowerIsBetter;

  const _Kpi({
    required this.icon,
    required this.label,
    required this.value,
    this.valueColor,
    this.footer,
    this.change,
    this.lowerIsBetter = false,
  });

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final double? change = this.change;
    final bool good = change != null && (change < 0) == lowerIsBetter;

    return Panel(
      padding: const EdgeInsets.all(18.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 10.0,
        children: [
          Row(
            spacing: 8.0,
            children: [
              Icon(icon, size: 18.0, color: mutedColor(context)),
              Expanded(
                child: Text(
                  label,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: mutedColor(context),
                  ),
                ),
              ),
            ],
          ),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: theme.textTheme.headlineMedium?.copyWith(
                fontWeight: FontWeight.w700,
                color: valueColor,
                letterSpacing: -0.5,
              ),
            ),
          ),
          SizedBox(
            height: 20.0,
            child: change != null
                ? Row(
                    spacing: 4.0,
                    children: [
                      Icon(
                        change >= 0
                            ? Icons.trending_up_rounded
                            : Icons.trending_down_rounded,
                        size: 16.0,
                        color: good
                            ? context.flowColors.income
                            : context.flowColors.expense,
                      ),
                      Text(
                        "${change >= 0 ? "+" : ""}${NumberFormat.percentPattern().format(change)} ${S.get("vsLastMonth")}",
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: mutedColor(context),
                        ),
                      ),
                    ],
                  )
                : footer != null
                ? Text(
                    footer!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: mutedColor(context),
                    ),
                  )
                : null,
          ),
        ],
      ),
    );
  }
}

class _PendingBanner extends StatelessWidget {
  final int count;
  final VoidCallback onTap;

  const _PendingBanner({required this.count, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.primary.withValues(alpha: 0.1),
      borderRadius: BorderRadius.circular(14.0),
      child: InkWell(
        borderRadius: BorderRadius.circular(14.0),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18.0, vertical: 14.0),
          child: Row(
            spacing: 14.0,
            children: [
              Icon(Icons.pending_actions_rounded, color: colors.primary),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: S
                            .get("pendingCount")
                            .replaceAll("{count}", "$count"),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      TextSpan(text: "  ${S.get("pendingReviewHint")}"),
                    ],
                  ),
                ),
              ),
              TextButton(onPressed: onTap, child: Text(S.get("review"))),
            ],
          ),
        ),
      ),
    );
  }
}

class _CashflowPanel extends StatelessWidget {
  final List<MonthTotals> months;
  final String currency;
  final int chartMonths;
  final ValueChanged<int> onChartMonths;

  const _CashflowPanel({
    required this.months,
    required this.currency,
    required this.chartMonths,
    required this.onChartMonths,
  });

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color income = context.flowColors.income;
    final Color expense = context.flowColors.expense;
    final double maxY = months.fold(
      0.0,
      (max, m) => math.max(max, math.max(m.totals.income, m.totals.expense)),
    );

    return Panel(
      title: S.get("cashflow"),
      subtitle: S.get("lastMonths").replaceAll("{count}", "$chartMonths"),
      trailing: Row(
        spacing: 16.0,
        children: [
          _Legend(color: income, label: S.get("income")),
          _Legend(color: expense, label: S.get("expense")),
          SegmentedButton<int>(
            showSelectedIcon: false,
            style: const ButtonStyle(visualDensity: VisualDensity.compact),
            segments: [
              for (final int count in const [3, 6, 12])
                ButtonSegment(value: count, label: Text("$count m")),
            ],
            selected: {chartMonths},
            onSelectionChanged: (value) => onChartMonths(value.first),
          ),
        ],
      ),
      child: SizedBox(
        height: 260.0,
        child: maxY == 0
            ? Center(
                child: Text(
                  S.get("noData"),
                  style: TextStyle(color: mutedColor(context)),
                ),
              )
            : BarChart(
                BarChartData(
                  maxY: maxY * 1.15,
                  alignment: BarChartAlignment.spaceAround,
                  borderData: FlBorderData(show: false),
                  gridData: FlGridData(
                    drawVerticalLine: false,
                    horizontalInterval: _niceInterval(maxY * 1.15),
                    getDrawingHorizontalLine: (_) =>
                        FlLine(color: hairlineColor(context), strokeWidth: 1.0),
                  ),
                  titlesData: FlTitlesData(
                    topTitles: const AxisTitles(),
                    rightTitles: const AxisTitles(),
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 56.0,
                        interval: _niceInterval(maxY * 1.15),
                        // The top edge isn't a round number: no label there
                        getTitlesWidget: (value, meta) =>
                            value == meta.max &&
                                value % meta.appliedInterval != 0
                            ? const SizedBox.shrink()
                            : SideTitleWidget(
                                meta: meta,
                                child: Text(
                                  formatMoneyCompact(value, currency),
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: mutedColor(context),
                                  ),
                                ),
                              ),
                      ),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 28.0,
                        getTitlesWidget: (value, meta) => SideTitleWidget(
                          meta: meta,
                          child: Text(
                            DateFormat.MMM().format(
                              months[value.toInt()].month,
                            ),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: mutedColor(context),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  barTouchData: BarTouchData(
                    touchTooltipData: BarTouchTooltipData(
                      getTooltipColor: (_) => theme.colorScheme.inverseSurface,
                      tooltipBorderRadius: BorderRadius.circular(8.0),
                      getTooltipItem: (group, groupIndex, rod, rodIndex) {
                        // One tooltip per month, on the income bar
                        if (rodIndex != 0) return null;
                        final MonthTotals month = months[group.x];
                        final Totals totals = month.totals;
                        return BarTooltipItem(
                          "${toBeginningOfSentenceCase(DateFormat.yMMMM().format(month.month))}\n",
                          TextStyle(
                            color: theme.colorScheme.onInverseSurface,
                            fontWeight: FontWeight.w600,
                          ),
                          textAlign: TextAlign.start,
                          children: [
                            TextSpan(
                              text: [
                                "${S.get("income")}: ${formatMoney(totals.income, currency)}",
                                "${S.get("expense")}: ${formatMoney(totals.expense, currency)}",
                                "${S.get("net")}: ${formatMoney(totals.net, currency)}",
                              ].join("\n"),
                              style: const TextStyle(
                                fontWeight: FontWeight.w400,
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                  barGroups: [
                    for (int i = 0; i < months.length; i++)
                      BarChartGroupData(
                        x: i,
                        barsSpace: 4.0,
                        barRods: [
                          for (final (double value, Color color) in [
                            (months[i].totals.income, income),
                            (months[i].totals.expense, expense),
                          ])
                            BarChartRodData(
                              toY: value,
                              color: color,
                              width: chartMonths > 6 ? 10.0 : 18.0,
                              borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(4.0),
                              ),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
      ),
    );
  }

  /// A round step for the grid lines, about four of them.
  static double _niceInterval(double max) {
    if (max <= 0) return 1.0;
    final double raw = max / 4;
    final double magnitude = math
        .pow(10, (math.log(raw) / math.ln10).floor())
        .toDouble();
    final double normalized = raw / magnitude;
    final double step = normalized <= 1
        ? 1
        : normalized <= 2
        ? 2
        : normalized <= 5
        ? 5
        : 10;
    return step * magnitude;
  }
}

class _Legend extends StatelessWidget {
  final Color color;
  final String label;

  const _Legend({required this.color, required this.label});

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 6.0,
    children: [
      Container(
        width: 10.0,
        height: 10.0,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(3.0),
        ),
      ),
      Text(label, style: Theme.of(context).textTheme.labelMedium),
    ],
  );
}

class _CategoriesPanel extends StatefulWidget {
  final CloudStore store;
  final String currency;
  final DateTimeRange range;
  final ValueChanged<String?> onShowCategory;

  const _CategoriesPanel({
    required this.store,
    required this.currency,
    required this.range,
    required this.onShowCategory,
  });

  @override
  State<_CategoriesPanel> createState() => _CategoriesPanelState();
}

class _CategoriesPanelState extends State<_CategoriesPanel> {
  int? _hovered;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final List<CategorySpend> all = categoryBreakdown(
      widget.store.transactions,
      widget.currency,
      widget.range,
    );
    // The chart shows the top 6 and groups the rest
    final List<CategorySpend> top = all.take(6).toList();
    final double rest = all
        .skip(6)
        .fold(0.0, (sum, spend) => sum + spend.amount);
    final double total = all.fold(0.0, (sum, spend) => sum + spend.amount);
    final List<Color> colors = distinctEntityColors([
      for (final CategorySpend spend in top) spend.categoryUuid,
    ]);
    final List<(String, Color, double, String?)> slices = [
      for (final (int i, CategorySpend spend) in top.indexed)
        (
          widget.store.row("category", spend.categoryUuid)?.str("name") ??
              S.get("noCategory"),
          colors[i],
          spend.amount,
          spend.categoryUuid,
        ),
      if (rest > 0) (S.get("other"), mutedColor(context), rest, null),
    ];

    return Panel(
      title: S.get("spendingByCategory"),
      subtitle: DateFormat.yMMMM().format(widget.range.start),
      child: total == 0
          ? SizedBox(
              height: 120.0,
              child: Center(
                child: Text(
                  S.get("noData"),
                  style: TextStyle(color: mutedColor(context)),
                ),
              ),
            )
          : Column(
              spacing: 16.0,
              children: [
                SizedBox(
                  height: 200.0,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      PieChart(
                        PieChartData(
                          sectionsSpace: 2.0,
                          centerSpaceRadius: 64.0,
                          pieTouchData: PieTouchData(
                            touchCallback: (event, response) => setState(
                              () => _hovered = event.isInterestedForInteractions
                                  ? response
                                        ?.touchedSection
                                        ?.touchedSectionIndex
                                  : null,
                            ),
                          ),
                          sections: [
                            for (int i = 0; i < slices.length; i++)
                              PieChartSectionData(
                                value: slices[i].$3,
                                color: slices[i].$2,
                                radius: _hovered == i ? 34.0 : 28.0,
                                showTitle: false,
                              ),
                          ],
                        ),
                      ),
                      SizedBox(
                        width: 104.0,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _hovered != null && _hovered! < slices.length
                                  ? slices[_hovered!].$1
                                  : S.get("total"),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: mutedColor(context),
                              ),
                            ),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                formatMoneyCompact(
                                  _hovered != null && _hovered! < slices.length
                                      ? slices[_hovered!].$3
                                      : total,
                                  widget.currency,
                                ),
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                for (final (int i, (String, Color, double, String?) slice)
                    in slices.indexed)
                  _CategoryRow(
                    name: slice.$1,
                    color: slice.$2,
                    amount: slice.$3,
                    share: slice.$3 / total,
                    currency: widget.currency,
                    highlighted: _hovered == i,
                    // "Other" groups several categories, so it doesn't link
                    onTap: i >= top.length
                        ? null
                        : () => widget.onShowCategory(slice.$4),
                  ),
              ],
            ),
    );
  }
}

class _CategoryRow extends StatelessWidget {
  final String name;
  final Color color;
  final double amount;
  final double share;
  final String currency;
  final bool highlighted;
  final VoidCallback? onTap;

  const _CategoryRow({
    required this.name,
    required this.color,
    required this.amount,
    required this.share,
    required this.currency,
    required this.highlighted,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(8.0),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2.0),
        child: Column(
          spacing: 6.0,
          children: [
            Row(
              spacing: 10.0,
              children: [
                Container(
                  width: 10.0,
                  height: 10.0,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                ),
                Expanded(
                  child: Text(
                    name,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: highlighted ? FontWeight.w700 : null,
                    ),
                  ),
                ),
                Text(
                  NumberFormat.percentPattern().format(share),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: mutedColor(context),
                  ),
                ),
                SizedBox(
                  width: 110.0,
                  child: Text(
                    formatMoney(amount, currency),
                    textAlign: TextAlign.end,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            ClipRRect(
              borderRadius: BorderRadius.circular(4.0),
              child: LinearProgressIndicator(
                value: share,
                minHeight: 4.0,
                color: color,
                backgroundColor: hairlineColor(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RecentPanel extends StatelessWidget {
  final CloudStore store;
  final List<CloudRow> transactions;
  final VoidCallback onShowAll;
  final ValueChanged<CloudRow> onOpen;

  const _RecentPanel({
    required this.store,
    required this.transactions,
    required this.onShowAll,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Panel(
      title: S.get("recentActivity"),
      trailing: TextButton(onPressed: onShowAll, child: Text(S.get("seeAll"))),
      padding: const EdgeInsets.fromLTRB(20.0, 20.0, 20.0, 8.0),
      child: transactions.isEmpty
          ? Padding(
              padding: const EdgeInsets.all(24.0),
              child: Text(
                S.get("noTransactions"),
                textAlign: TextAlign.center,
                style: TextStyle(color: mutedColor(context)),
              ),
            )
          : Column(
              children: [
                for (final CloudRow tx in transactions)
                  InkWell(
                    borderRadius: BorderRadius.circular(10.0),
                    onTap: () => onOpen(tx),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: 8.0,
                        horizontal: 4.0,
                      ),
                      child: Row(
                        spacing: 12.0,
                        children: [
                          EntityAvatar(
                            row: store.row("category", tx.categoryUuid),
                            size: 36.0,
                            fallbackIcon: tx.isTransfer
                                ? Icons.swap_horiz_rounded
                                : Icons.receipt_rounded,
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  tx.title.isEmpty ? "—" : tx.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                Text(
                                  [
                                    store
                                        .row("category", tx.categoryUuid)
                                        ?.str("name"),
                                    formatShortDate(tx.transactionDate),
                                  ].whereType<String>().join(" · "),
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: mutedColor(context),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (tx.isPending)
                            Tooltip(
                              message: S.get("pending"),
                              child: Icon(
                                Icons.schedule_rounded,
                                size: 16.0,
                                color: mutedColor(context),
                              ),
                            ),
                          Text(
                            formatMoney(tx.amount, tx.currency),
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                              color: tx.isTransfer
                                  ? null
                                  : tx.amount >= 0
                                  ? context.flowColors.income
                                  : context.flowColors.expense,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}

class _AccountsPanel extends StatelessWidget {
  final CloudStore store;

  /// Interest earned this month, by account uuid.
  final Map<String, double> yields;

  const _AccountsPanel({required this.store, required this.yields});

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Panel(
      title: S.get("accounts"),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4.0,
        children: [
          for (final AccountGroup group in groupAccounts(store)) ...[
            Padding(
              padding: const EdgeInsets.only(top: 8.0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      group.label.toUpperCase(),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: mutedColor(context),
                        letterSpacing: 0.8,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Text(
                    group.totalLabel,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: mutedColor(context),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            for (final CloudRow account in group.accounts)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6.0),
                child: Row(
                  spacing: 12.0,
                  children: [
                    EntityAvatar(row: account, size: 36.0),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            account.str("name") ?? "",
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w500),
                          ),
                          Text(
                            accountDetail(store, account, yields[account.uuid]),
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: mutedColor(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      formatMoney(
                        accountDisplayBalance(store, account),
                        account.str("currency") ?? "",
                      ),
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}
