import "package:flow/data/money.dart";
import "package:flow/entity/category.dart";
import "package:flow/l10n/extensions.dart";
import "package:flow/theme/theme.dart";
import "package:flow/widgets/general/money_text.dart";
import "package:flow/widgets/home/ledger/ledger_text.dart";
import "package:flutter/material.dart";
import "package:go_router/go_router.dart";
import "package:moment_dart/moment_dart.dart";

/// Spending of one category; [category] is `null` for uncategorized spending.
typedef CategorySpending = ({Category? category, double amount});

/// Table of what each category took out of a period's spending.
class LedgerCategories extends StatelessWidget {
  final TimeRange range;

  /// Ordered from largest to smallest.
  final List<CategorySpending> categories;
  final String currency;

  const LedgerCategories({
    super.key,
    required this.range,
    required this.categories,
    required this.currency,
  });

  String get _rangeQuery =>
      "range=${Uri.encodeQueryComponent(range.encodeShort())}";

  @override
  Widget build(BuildContext context) {
    final double total = categories.fold(0.0, (sum, c) => sum + c.amount);

    return Column(
      crossAxisAlignment: .stretch,
      children: [
        Container(
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: context.colorScheme.onSurface),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  "tabs.stats.categories".t(context),
                  style: ledgerHeading(context),
                ),
              ),
              TextButton(
                onPressed: () => context.push("/stats/category?$_rangeQuery"),
                child: Text("tabs.stats.categories.seeAll".t(context)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 4.0),
        if (categories.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12.0),
            child: Text(
              "tabs.stats.analytics.noSpendingRange".t(context),
              style: ledgerItalic(context, fontSize: 20.0),
            ),
          ),
        for (final CategorySpending entry in categories)
          _CategoryRow(
            name:
                entry.category?.name ??
                "tabs.stats.analytics.uncategorized".t(context),
            money: Money(entry.amount, currency),
            share: entry.amount / total,
            barFactor: entry.amount / categories.first.amount,
            onTap: () => context.push(
              entry.category == null
                  ? "/stats/category?$_rangeQuery"
                  : "/category/${entry.category!.id}?$_rangeQuery",
            ),
          ),
      ],
    );
  }
}

class _CategoryRow extends StatelessWidget {
  final String name;
  final Money money;
  final double share;

  /// Bar length relative to the largest category.
  final double barFactor;
  final VoidCallback onTap;

  const _CategoryRow({
    required this.name,
    required this.money,
    required this.share,
    required this.barFactor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final TextStyle? body = context.textTheme.bodyMedium;

    return InkWell(
      onTap: onTap,
      borderRadius: .circular(4.0),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7.0),
        child: Row(
          children: [
            Expanded(
              flex: 3,
              child: Text(
                name,
                style: body,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 16.0),
            Expanded(
              flex: 5,
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: FractionallySizedBox(
                  widthFactor: barFactor.clamp(0.004, 1.0),
                  child: Container(
                    height: 8.0,
                    color: context.flowColors.expense.withAlpha(0xb3),
                  ),
                ),
              ),
            ),
            SizedBox(
              width: 64.0,
              child: Text(
                share < 0.01 ? "<1%" : "${(share * 100).round()}%",
                textAlign: TextAlign.end,
                style: body?.semi(context),
              ),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 120.0),
              child: MoneyText(
                money,
                textAlign: TextAlign.end,
                style: body?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
