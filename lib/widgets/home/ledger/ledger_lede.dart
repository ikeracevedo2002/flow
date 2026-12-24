import "package:flow/data/money.dart";
import "package:flow/data/single_currency_flow.dart";
import "package:flow/l10n/extensions.dart";
import "package:flow/prefs/local_preferences.dart";
import "package:flow/theme/theme.dart";
import "package:flow/widgets/general/money_text.dart";
import "package:flow/widgets/general/money_text_builder.dart";
import "package:flow/widgets/home/ledger/ledger_masthead.dart";
import "package:flutter/material.dart";

/// The category with the largest share of a period's spending.
typedef TopCategory = ({String name, double share});

/// Lead story of the ledger: the period's net flow as a headline and a
/// sentence that explains it.
class LedgerLede extends StatelessWidget {
  final String period;
  final SingleCurrencyFlow flow;

  /// Mentioned in the summary when it takes up a notable share of spending.
  final TopCategory? topCategory;

  const LedgerLede({
    super.key,
    required this.period,
    required this.flow,
    this.topCategory,
  });

  @override
  Widget build(BuildContext context) {
    final String title = "tabs.stats.analytics.cashFlow".t(context);

    return Column(
      crossAxisAlignment: .start,
      children: [
        LedgerCaption("$title · $period"),
        MoneyText(
          flow.totalFlow,
          autoSize: true,
          tapToToggleAbbreviation: true,
          initiallyAbbreviated: !LocalPreferences().preferFullAmounts.get(),
          style: context.textTheme.displayLarge?.copyWith(
            fontSize: 104.0,
            height: 1.1,
            letterSpacing: -2.0,
            color: flow.flow < 0 ? context.flowColors.expense : null,
          ),
        ),
        const SizedBox(height: 4.0),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600.0),
          child: _Summary(flow: flow, topCategory: topCategory),
        ),
      ],
    );
  }
}

/// One or two plain sentences describing the [flow].
class _Summary extends StatelessWidget {
  final SingleCurrencyFlow flow;
  final TopCategory? topCategory;

  const _Summary({required this.flow, required this.topCategory});

  /// Shares below this aren't worth calling out.
  static const double _notableShare = 0.2;

  @override
  Widget build(BuildContext context) {
    final String key = switch ((flow.expenseSum != 0, flow.incomeSum != 0)) {
      (true, true) => "tabs.home.ledger.summary.both",
      (true, false) => "tabs.home.ledger.summary.expenseOnly",
      (false, true) => "tabs.home.ledger.summary.incomeOnly",
      (false, false) => "tabs.stats.analytics.cashFlow.noMovement",
    };

    return _amount(
      flow.totalExpense,
      (expense) => _amount(
        flow.totalIncome,
        (income) => Text.rich(
          TextSpan(
            children: [
              ..._fill(context, key.t(context), {
                "expense": expense,
                "income": income,
              }),
              if (topCategory case (
                :final String name,
                :final double share,
              ) when share >= _notableShare) ...[
                const TextSpan(text: " "),
                ..._fill(
                  context,
                  "tabs.home.ledger.summary.topCategory".t(context),
                  {"category": name, "percent": "${(share * 100).round()}%"},
                ),
              ],
            ],
          ),
          style: ledgerItalic(context, fontSize: 25.0),
        ),
      ),
    );
  }

  /// Formats [money] the way the rest of the app does, privacy mode included.
  Widget _amount(Money money, Widget Function(String) builder) =>
      MoneyTextBuilder(
        money: money,
        abbreviate: true,
        displayAbsoluteAmount: true,
        builder: (_, text, _) => builder(text),
      );

  /// Replaces `{placeholders}` in [template], setting the values upright so
  /// they stand out from the italic sentence.
  List<InlineSpan> _fill(
    BuildContext context,
    String template,
    Map<String, String> values,
  ) {
    final TextStyle upright = TextStyle(
      fontStyle: FontStyle.normal,
      color: context.colorScheme.onSurface,
    );
    final List<InlineSpan> spans = [];

    template.splitMapJoin(
      RegExp(r"{(\w+)}"),
      onMatch: (match) {
        spans.add(TextSpan(text: values[match[1]] ?? "", style: upright));
        return "";
      },
      onNonMatch: (text) {
        if (text.isNotEmpty) spans.add(TextSpan(text: text));
        return "";
      },
    );

    return spans;
  }
}
