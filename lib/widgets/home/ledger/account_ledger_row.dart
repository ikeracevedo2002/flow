import "package:flow/data/money.dart";
import "package:flow/entity/account.dart";
import "package:flow/l10n/extensions.dart";
import "package:flow/l10n/named_enum.dart";
import "package:flow/theme/text_theme.dart";
import "package:flow/theme/theme.dart";
import "package:flow/widgets/general/flow_icon.dart";
import "package:flow/widgets/general/money_text.dart";
import "package:flow/widgets/home/ledger/ledger_text.dart";
import "package:flow/widgets/home/ledger/sparkline.dart";
import "package:flutter/material.dart";
import "package:go_router/go_router.dart";
import "package:material_symbols_icons_flow/symbols.dart";

/// Balance history of an account and its income and expense this month.
typedef AccountSummary = ({List<double> balances, Money income, Money expense});

const double _trendWidth = 150.0;
const double _monthWidth = 130.0;
const double _balanceWidth = 160.0;

/// Column titles for a list of [AccountLedgerRow]s, on a solid ink rule.
class AccountLedgerHeader extends StatelessWidget {
  const AccountLedgerHeader({super.key});

  @override
  Widget build(BuildContext context) {
    Widget cell(double width, String label) => SizedBox(
      width: width,
      child: Align(
        alignment: AlignmentDirectional.centerEnd,
        child: LedgerCaption(label),
      ),
    );

    return Container(
      padding: const EdgeInsets.only(bottom: 6.0),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: context.colorScheme.onSurface),
        ),
      ),
      child: Row(
        children: [
          const Spacer(),
          cell(_trendWidth, "6M"),
          cell(_monthWidth * 2, "account.thisMonth".t(context)),
          cell(_balanceWidth, "account.balance".t(context)),
        ],
      ),
    );
  }
}

/// One account as a line in the balance sheet.
///
/// Click to open it, right click to edit it or list its transactions.
class AccountLedgerRow extends StatelessWidget {
  final Account account;

  /// `null` until the account's transactions have been read.
  final AccountSummary? summary;
  final bool primary;

  /// Shows a drag handle and turns off clicks.
  final bool reordering;

  const AccountLedgerRow({
    super.key,
    required this.account,
    required this.summary,
    required this.primary,
    this.reordering = false,
  });

  @override
  Widget build(BuildContext context) {
    final FlowSurfaces surfaces = Theme.of(context).extension<FlowSurfaces>()!;
    final Money balance = account.balance;

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: reordering ? null : () => context.push("/account/${account.id}"),
        onSecondaryTapUp: reordering
            ? null
            : (details) => _showMenu(context, details.globalPosition),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12.0),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: surfaces.border)),
          ),
          child: Row(
            children: [
              if (reordering)
                const Padding(
                  padding: EdgeInsetsDirectional.only(end: 12.0),
                  child: Icon(Symbols.drag_indicator_rounded, size: 20.0),
                ),
              Expanded(
                child: _AccountTitle(account: account, primary: primary),
              ),
              SizedBox(
                width: _trendWidth,
                height: 32.0,
                child: Padding(
                  padding: const EdgeInsetsDirectional.only(start: 24.0),
                  child: Sparkline(
                    samples: summary?.balances ?? const [],
                    color: context.colorScheme.onSurface.withAlpha(0xa6),
                  ),
                ),
              ),
              _MonthAmount(
                money: summary?.income,
                icon: Symbols.arrow_downward_rounded,
                color: context.flowColors.income,
              ),
              _MonthAmount(
                money: summary?.expense,
                icon: Symbols.arrow_upward_rounded,
                color: context.flowColors.expense,
              ),
              SizedBox(
                width: _balanceWidth,
                child: MoneyText(
                  balance,
                  autoSize: true,
                  textAlign: TextAlign.end,
                  style: context.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: balance.amount < 0
                        ? context.flowColors.expense
                        : null,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showMenu(BuildContext context, Offset position) async {
    final RenderBox overlay =
        Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;

    final String? location = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        overlay.globalToLocal(position) & Size.zero,
        Offset.zero & overlay.size,
      ),
      items: [
        for (final (IconData icon, String label, String location) in [
          (
            Symbols.edit_rounded,
            "account.edit".t(context),
            "/account/${account.id}/edit",
          ),
          (
            Symbols.list_rounded,
            "account.transactions".t(context),
            Uri(
              path: "/account/${account.id}/transactions",
              queryParameters: {
                "title": "account.transactions.title".t(context, account.name),
              },
            ).toString(),
          ),
        ])
          PopupMenuItem(
            value: location,
            child: Row(
              spacing: 12.0,
              children: [
                Icon(icon, size: 20.0),
                Flexible(child: Text(label)),
              ],
            ),
          ),
      ],
    );

    if (location == null || !context.mounted) return;
    await context.push(location);
  }
}

/// Icon, name and type; the primary account gets a star.
class _AccountTitle extends StatelessWidget {
  final Account account;
  final bool primary;

  const _AccountTitle({required this.account, required this.primary});

  @override
  Widget build(BuildContext context) {
    return Row(
      spacing: 14.0,
      children: [
        FlowIcon(account.icon, size: 24.0, colorScheme: account.colorScheme),
        Expanded(
          child: Column(
            crossAxisAlignment: .start,
            children: [
              Row(
                spacing: 6.0,
                children: [
                  Flexible(
                    child: Text(
                      account.name,
                      style: context.textTheme.titleLarge?.copyWith(
                        fontFamily: flowSerifFamily,
                        fontWeight: FontWeight.w400,
                        height: 1.2,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (primary)
                    Icon(
                      Symbols.star_rounded,
                      size: 16.0,
                      fill: 1.0,
                      color: context.colorScheme.primary,
                      semanticLabel: "account.primaryAccount".t(context),
                    ),
                ],
              ),
              Text(
                account.accountType.localizedNameContext(context),
                style: context.textTheme.labelMedium?.semi(context),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// This month's income or expense, faded when there was none.
class _MonthAmount extends StatelessWidget {
  final Money? money;
  final IconData icon;
  final Color color;

  const _MonthAmount({
    required this.money,
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final Money? money = this.money;
    final TextStyle? style = context.textTheme.bodyMedium;

    return SizedBox(
      width: _monthWidth,
      child: money == null || money.amount == 0
          ? Text("–", textAlign: TextAlign.end, style: style?.semi(context))
          : Row(
              mainAxisAlignment: .end,
              spacing: 4.0,
              children: [
                Icon(icon, size: 14.0, color: color),
                Flexible(
                  child: MoneyText(
                    money,
                    autoSize: true,
                    displayAbsoluteAmount: true,
                    style: style,
                  ),
                ),
              ],
            ),
    );
  }
}
