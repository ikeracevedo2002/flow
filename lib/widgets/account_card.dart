import "package:flow/data/money.dart";
import "package:flow/data/multi_currency_flow.dart";
import "package:flow/entity/account.dart";
import "package:flow/entity/transaction.dart";
import "package:flow/l10n/extensions.dart";
import "package:flow/objectbox/actions.dart";
import "package:flow/theme/theme.dart";
import "package:flow/utils/optional.dart";
import "package:flow/widgets/general/flow_icon.dart";
import "package:flow/widgets/general/money_text.dart";
import "package:flow/widgets/general/surface.dart";
import "package:flutter/cupertino.dart";
import "package:flutter/material.dart";
import "package:flutter/scheduler.dart";
import "package:go_router/go_router.dart";
import "package:material_symbols_icons_flow/symbols.dart";
import "package:moment_dart/moment_dart.dart";

class AccountCard extends StatelessWidget {
  final Account account;

  final Optional<VoidCallback>? onTapOverride;

  final bool useCupertinoContextMenu;

  final bool excludeTransfersInTotal;

  final bool primary;

  final BorderRadius borderRadius;

  const AccountCard({
    super.key,
    required this.account,
    required this.useCupertinoContextMenu,
    this.onTapOverride,
    this.primary = false,
    this.borderRadius = const .all(Radius.circular(24.0)),
    required this.excludeTransfersInTotal,
  });

  @override
  Widget build(BuildContext context) {
    final DateTime now = DateTime.now();

    final Iterable<Transaction> transactions = account
        .transactions
        .nonPending
        .nonDeleted
        .where((x) => x.transactionDate.isAtSameMonthAs(now));

    final MultiCurrencyFlow flow = MultiCurrencyFlow()
      ..addAll(
        (excludeTransfersInTotal ? transactions.nonTransfers : transactions)
            .map((transaction) => transaction.money),
      );

    final child = Surface(
      shape: RoundedRectangleBorder(borderRadius: borderRadius),
      builder: (context) => InkWell(
        onTap: onTapOverride == null
            ? () => context.push("/account/${account.id}")
            : onTapOverride!.value,
        borderRadius: borderRadius,
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            crossAxisAlignment: .start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                spacing: 14.0,
                children: [
                  FlowIcon(
                    account.icon,
                    size: 28.0,
                    plated: true,
                    platePadding: const EdgeInsets.all(12.0),
                    colorScheme: account.colorScheme,
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: .start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _AccountName(
                          name:
                              account.name +
                              (account.archived
                                  ? " (${"account.archived".t(context)})"
                                  : ""),
                          primary: primary,
                        ),
                        MoneyText(
                          account.balance,
                          style: context.textTheme.displaySmall,
                          autoSize: true,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (!account.archived) ...[
                const SizedBox(height: 14.0),
                _MonthSummary(
                  income: flow.getIncomeByCurrency(account.currency),
                  expense: flow.getExpenseByCurrency(account.currency),
                ),
              ],
            ],
          ),
        ),
      ),
    );

    if (!useCupertinoContextMenu) return child;

    return CupertinoContextMenu.builder(
      builder: (context, animation) {
        return Padding(
          padding: const EdgeInsets.all(16.0) * animation.value,
          child: child,
        );
      },
      actions: [
        // TODO Why is it still open? Do I really have to pop, then push?
        CupertinoContextMenuAction(
          onPressed: () {
            context.pop();
            SchedulerBinding.instance.addPostFrameCallback((_) {
              context.push("/account/${account.id}/edit");
            });
          },
          isDefaultAction: true,
          trailingIcon: Symbols.edit_rounded,
          child: Text("account.edit".t(context)),
        ),
        CupertinoContextMenuAction(
          onPressed: () {
            context.pop();
            SchedulerBinding.instance.addPostFrameCallback((_) {
              if (!context.mounted) return;
              context.push(
                "/account/${account.id}/transactions?title=${"account.transactions.title".t(context, account.name)}",
              );
            });
          },
          isDefaultAction: true,
          trailingIcon: Symbols.list_rounded,
          child: Text("account.transactions".t(context)),
        ),
      ],
    );
  }
}

/// Account name, prefixed with a star for the primary account.
class _AccountName extends StatelessWidget {
  final String name;
  final bool primary;

  const _AccountName({required this.name, required this.primary});

  @override
  Widget build(BuildContext context) {
    final TextStyle? style = context.textTheme.labelLarge?.semi(context);

    return RichText(
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      text: TextSpan(
        style: style,
        children: [
          if (primary)
            WidgetSpan(
              alignment: .middle,
              child: Padding(
                padding: const EdgeInsetsDirectional.only(end: 4.0),
                child: Icon(
                  Symbols.star_rounded,
                  size: style?.fontSize,
                  color: context.colorScheme.primary,
                ),
              ),
            ),
          TextSpan(text: name),
        ],
      ),
    );
  }
}

/// Inset strip with this month's income and expense for an account.
class _MonthSummary extends StatelessWidget {
  final Money income;
  final Money expense;

  const _MonthSummary({required this.income, required this.expense});

  @override
  Widget build(BuildContext context) {
    final FlowSurfaces surfaces = Theme.of(context).extension<FlowSurfaces>()!;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14.0, vertical: 10.0),
      decoration: BoxDecoration(
        color: surfaces.cardInset,
        borderRadius: .circular(FlowRadii.medium),
      ),
      child: Column(
        crossAxisAlignment: .start,
        spacing: 6.0,
        children: [
          Text(
            "account.thisMonth".t(context),
            style: context.textTheme.labelSmall?.semi(context),
          ),
          Row(
            spacing: 12.0,
            children: [
              Expanded(child: _entry(context, TransactionType.income, income)),
              Expanded(
                child: _entry(context, TransactionType.expense, expense),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _entry(BuildContext context, TransactionType type, Money amount) {
    return Row(
      spacing: 6.0,
      children: [
        Icon(type.icon, size: 16.0, color: type.color(context)),
        Flexible(
          child: MoneyText(
            amount,
            style: context.textTheme.labelLarge,
            autoSize: true,
          ),
        ),
      ],
    );
  }
}
