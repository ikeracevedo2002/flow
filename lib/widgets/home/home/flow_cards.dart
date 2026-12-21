import "package:auto_size_text/auto_size_text.dart";
import "package:flow/data/money.dart";
import "package:flow/entity/transaction.dart";
import "package:flow/l10n/named_enum.dart";
import "package:flow/prefs/local_preferences.dart";
import "package:flow/services/user_preferences.dart";
import "package:flow/theme/theme.dart";
import "package:flow/widgets/general/money_text.dart";
import "package:flow/l10n/extensions.dart";
import "package:flow/widgets/general/surface.dart";
import "package:flutter/material.dart";
import "package:flutter/services.dart";

/// Hero summary card for the home tab.
///
/// Shows the period's net [totalFlow] as a large figure, a proportional bar
/// splitting income from expense, and the two totals beneath it. Tapping any
/// amount toggles between abbreviated and full amounts.
class FlowCards extends StatefulWidget {
  final Money? totalIncome;
  final Money? totalExpense;

  /// Net flow for the period. Hidden when `null`.
  final Money? totalFlow;

  /// Optional caption shown next to the label, such as a transaction count.
  final String? caption;

  const FlowCards({
    super.key,
    required this.totalExpense,
    required this.totalIncome,
    this.totalFlow,
    this.caption,
  });

  @override
  State<FlowCards> createState() => _FlowCardsState();
}

class _FlowCardsState extends State<FlowCards> {
  final AutoSizeGroup autoSizeGroup = AutoSizeGroup();

  late bool abbreviate;
  late bool excludeTransferFromFlow;

  @override
  void initState() {
    super.initState();

    abbreviate = !LocalPreferences().preferFullAmounts.get();
    LocalPreferences().preferFullAmounts.addListener(_updateAbbreviation);

    excludeTransferFromFlow = UserPreferencesService().excludeTransfersFromFlow;
    UserPreferencesService().valueNotifier.addListener(
      _updateExcludeTransferFromFlow,
    );
  }

  @override
  void dispose() {
    LocalPreferences().preferFullAmounts.removeListener(_updateAbbreviation);
    UserPreferencesService().valueNotifier.removeListener(
      _updateExcludeTransferFromFlow,
    );

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Surface(
      key: ValueKey(abbreviate),
      builder: (context) => Padding(
        padding: const EdgeInsets.fromLTRB(20.0, 18.0, 20.0, 20.0),
        child: Column(
          crossAxisAlignment: .start,
          mainAxisSize: MainAxisSize.min,
          children: [
            _HeroLabel(caption: widget.caption),
            if (widget.totalFlow case Money totalFlow) ...[
              const SizedBox(height: 4.0),
              MoneyText(
                totalFlow,
                style: context.textTheme.displayMedium,
                autoSize: true,
                maxLines: 1,
                initiallyAbbreviated: abbreviate,
                onTap: handleTap,
              ),
            ],
            const SizedBox(height: 16.0),
            _FlowRatioBar(
              income: widget.totalIncome?.amount.abs() ?? 0.0,
              expense: widget.totalExpense?.amount.abs() ?? 0.0,
            ),
            const SizedBox(height: 16.0),
            Row(
              children: [
                Expanded(child: _buildTotal(context, TransactionType.income)),
                const SizedBox(width: 16.0),
                Expanded(child: _buildTotal(context, TransactionType.expense)),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTotal(BuildContext context, TransactionType type) {
    final Money? amount = type == TransactionType.income
        ? widget.totalIncome
        : widget.totalExpense;

    return Column(
      crossAxisAlignment: .start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          spacing: 6.0,
          children: [
            Icon(type.icon, size: 16.0, color: type.color(context)),
            Flexible(
              child: Text(
                type.localizedNameContext(context),
                style: context.textTheme.labelMedium?.semi(context),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        const SizedBox(height: 2.0),
        styledMoney(amount, context),
      ],
    );
  }

  Widget styledMoney(Money? amount, BuildContext context) {
    final TextStyle style = context.textTheme.titleLarge!;

    return Container(
      height: MediaQuery.of(
        context,
      ).textScaler.scale(style.fontSize! * (style.height ?? 1.2)),
      alignment: AlignmentDirectional.centerStart,
      child: MoneyText(
        amount,
        style: style,
        autoSizeGroup: autoSizeGroup,
        autoSize: true,
        initiallyAbbreviated: abbreviate,
        onTap: handleTap,
      ),
    );
  }

  void handleTap() {
    if (LocalPreferences().enableHapticFeedback.get()) {
      HapticFeedback.lightImpact();
    }

    setState(() => abbreviate = !abbreviate);
  }

  void _updateAbbreviation() {
    abbreviate = !LocalPreferences().preferFullAmounts.get();

    if (mounted) setState(() {});
  }

  void _updateExcludeTransferFromFlow() {
    excludeTransferFromFlow = UserPreferencesService().excludeTransfersFromFlow;

    if (mounted) setState(() {});
  }
}

/// Small uppercase eyebrow above the hero figure.
class _HeroLabel extends StatelessWidget {
  final String? caption;

  const _HeroLabel({this.caption});

  @override
  Widget build(BuildContext context) {
    final TextStyle? style = context.textTheme.labelMedium?.semi(context);

    return Row(
      children: [
        Expanded(
          child: Text(
            "tabs.stats.analytics.cashFlow".t(context).toUpperCase(),
            style: style?.copyWith(letterSpacing: 1.2),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (caption case String caption)
          Text(caption, style: style, maxLines: 1),
      ],
    );
  }
}

/// A two-tone bar showing how income compares with expense.
class _FlowRatioBar extends StatelessWidget {
  final double income;
  final double expense;

  const _FlowRatioBar({required this.income, required this.expense});

  @override
  Widget build(BuildContext context) {
    final double total = income + expense;
    final int incomeFlex = total == 0 ? 1 : (income / total * 1000).round();
    final int expenseFlex = total == 0 ? 1 : (expense / total * 1000).round();
    final Color incomeColor = context.flowColors.income;
    final Color expenseColor = context.flowColors.expense;
    final Color empty = context.colorScheme.onSurface.withAlpha(0x14);

    return SizedBox(
      height: 8.0,
      child: Row(
        spacing: incomeFlex > 0 && expenseFlex > 0 ? 4.0 : 0.0,
        children: [
          if (incomeFlex > 0)
            _segment(incomeFlex, total == 0 ? empty : incomeColor),
          if (expenseFlex > 0)
            _segment(expenseFlex, total == 0 ? empty : expenseColor),
        ],
      ),
    );
  }

  Widget _segment(int flex, Color color) => Expanded(
    flex: flex,
    child: AnimatedContainer(
      duration: const Duration(milliseconds: 400),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(color: color, borderRadius: .circular(999.0)),
    ),
  );
}
