import "package:flow/entity/account.dart";
import "package:flow/l10n/extensions.dart";
import "package:flow/providers/accounts_provider.dart";
import "package:flow/theme/theme.dart";
import "package:flow/widgets/general/flow_icon.dart";
import "package:flow/widgets/general/list_section.dart";
import "package:flow/widgets/general/money_text.dart";
import "package:flutter/material.dart";
import "package:go_router/go_router.dart";

/// Compact list of active accounts and their balances.
///
/// Shown beside the transaction list in the desktop home layout so balances
/// stay visible without switching tabs.
class AccountsSummary extends StatelessWidget {
  const AccountsSummary({super.key});

  @override
  Widget build(BuildContext context) {
    final AccountsProvider provider = AccountsProvider.of(context);
    final List<Account> accounts = provider.activeAccounts;

    if (!provider.ready || accounts.isEmpty) return const SizedBox.shrink();

    return ListSection(
      title: "tabs.accounts".t(context),
      padding: EdgeInsets.zero,
      children: [
        for (final Account account in accounts)
          ListTile(
            onTap: () => context.push("/account/${account.id}"),
            leading: FlowIcon(
              account.icon,
              size: 18.0,
              plated: true,
              platePadding: const EdgeInsets.all(7.0),
              borderRadius: const .all(Radius.circular(10.0)),
              colorScheme: account.colorScheme,
            ),
            title: Text(
              account.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.textTheme.labelLarge,
            ),
            trailing: MoneyText(
              account.balance,
              style: context.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
      ],
    );
  }
}
