import "package:flow/entity/account.dart";
import "package:flow/providers/accounts_provider.dart";
import "package:flow/theme/theme.dart";
import "package:flow/widgets/general/money_text.dart";
import "package:flow/widgets/home/home/account/total_balance.dart";
import "package:flutter/material.dart";
import "package:go_router/go_router.dart";

/// Margin column of the ledger: total balance and what each account holds.
class LedgerSideColumn extends StatelessWidget {
  const LedgerSideColumn({super.key});

  @override
  Widget build(BuildContext context) {
    final AccountsProvider provider = AccountsProvider.of(context);

    return Column(
      crossAxisAlignment: .stretch,
      children: [
        TotalBalance(
          padding: EdgeInsets.zero,
          amountStyle: context.textTheme.displayMedium,
        ),
        const SizedBox(height: 12.0),
        if (provider.ready)
          for (final Account account in provider.activeAccounts)
            _AccountLine(account: account),
      ],
    );
  }
}

class _AccountLine extends StatelessWidget {
  final Account account;

  const _AccountLine({required this.account});

  @override
  Widget build(BuildContext context) {
    final FlowSurfaces surfaces = Theme.of(context).extension<FlowSurfaces>()!;

    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: surfaces.border)),
      ),
      child: InkWell(
        onTap: () => context.push("/account/${account.id}"),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8.0),
          child: Row(
            spacing: 12.0,
            children: [
              Expanded(
                child: Text(
                  account.name,
                  style: context.textTheme.bodyMedium,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              MoneyText(
                account.balance,
                style: context.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: account.balance.amount < 0
                      ? context.flowColors.expense
                      : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
