import "package:flow/data/balance_history.dart";
import "package:flow/data/money.dart";
import "package:flow/data/multi_currency_flow.dart";
import "package:flow/entity/account.dart";
import "package:flow/entity/transaction.dart";
import "package:flow/l10n/extensions.dart";
import "package:flow/objectbox/actions.dart";
import "package:flow/prefs/local_preferences.dart";
import "package:flow/services/user_preferences.dart";
import "package:flow/theme/theme.dart";
import "package:flow/utils/primary_currency_dependent_state.dart";
import "package:flow/utils/utils.dart";
import "package:flow/widgets/general/money_text.dart";
import "package:flow/widgets/home/ledger/account_ledger_row.dart";
import "package:flow/widgets/home/ledger/ledger_masthead.dart";
import "package:flow/widgets/home/ledger/ledger_text.dart";
import "package:flow/widgets/home/ledger/sparkline.dart";
import "package:flow/widgets/stats/money_delta_label.dart";
import "package:flutter/material.dart";
import "package:go_router/go_router.dart";
import "package:material_symbols_icons_flow/symbols.dart";
import "package:moment_dart/moment_dart.dart";

/// Accounts tab of the desktop layout, set like a balance sheet.
///
/// Accounts that count toward the total add up to a double-ruled sum; the
/// ones left out of it are listed below.
class AccountsLedger extends StatefulWidget {
  final List<Account> accounts;
  final String? primaryAccountUuid;

  /// Called with the old and new index in [accounts].
  final ReorderCallback onReorder;

  const AccountsLedger({
    super.key,
    required this.accounts,
    required this.primaryAccountUuid,
    required this.onReorder,
  });

  @override
  State<AccountsLedger> createState() => _AccountsLedgerState();
}

class _AccountsLedgerState extends State<AccountsLedger>
    with PrimaryCurrencyDependentState<AccountsLedger> {
  static const int _weeks = 26;

  /// Longer lists get a search field.
  static const int _searchThreshold = 4;

  final TextEditingController _searchController = TextEditingController();
  Map<String, AccountSummary> _summaries = {};
  List<double> _totals = [];
  bool _reordering = false;

  @override
  void didUpdateWidget(AccountsLedger oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accounts != widget.accounts) _summarize();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Future<void> fetch() async {
    _summarize();
    if (mounted) setState(() {});
  }

  /// Reads every account's transactions once and adds up the total.
  void _summarize() {
    final DateTime now = DateTime.now();
    final List<DateTime> anchors = weeklyAnchors(now, _weeks);
    final bool excludeTransfers =
        UserPreferencesService().excludeTransfersFromFlow;

    _summaries = {
      for (final Account account in widget.accounts)
        account.uuid: _summaryOf(account, anchors, now, excludeTransfers),
    };
    _totals = [
      for (int i = 0; i < anchors.length; i++)
        widget.accounts.where((a) => !a.excludeFromTotalBalance).fold(0.0, (
          sum,
          account,
        ) {
          final Money balance = Money(
            _summaries[account.uuid]!.balances[i],
            account.currency,
          );
          return sum + (balance.tryConvertAmount(primaryCurrency, rates) ?? 0);
        }),
    ];
  }

  static AccountSummary _summaryOf(
    Account account,
    List<DateTime> anchors,
    DateTime now,
    bool excludeTransfers,
  ) {
    final Iterable<Transaction> month = account
        .transactions
        .nonPending
        .nonDeleted
        .where((t) => t.transactionDate.isAtSameMonthAs(now));
    final MultiCurrencyFlow flow = MultiCurrencyFlow()
      ..addAll(
        (excludeTransfers ? month.nonTransfers : month).map((t) => t.money),
      );

    return (
      balances: account.balanceHistory(anchors),
      income: flow.getIncomeByCurrency(account.currency),
      expense: flow.getExpenseByCurrency(account.currency),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final EdgeInsets padding = EdgeInsets.symmetric(
          horizontal: ledgerInset(constraints.maxWidth),
        );

        return CustomScrollView(
          primary: false,
          slivers: [
            SliverPadding(
              padding: padding.copyWith(top: 24.0),
              sliver: SliverToBoxAdapter(child: _buildHeader(context)),
            ),
            SliverPadding(
              padding: padding.copyWith(bottom: 48.0),
              sliver: _reordering
                  ? _buildReorderableList()
                  : SliverList.list(children: _buildSheet(context)),
            ),
          ],
        );
      },
    );
  }

  Widget _buildHeader(BuildContext context) {
    final bool searchable = widget.accounts.length > _searchThreshold;

    return Column(
      crossAxisAlignment: .stretch,
      children: [
        _Headline(totals: _totals, currency: primaryCurrency),
        const SizedBox(height: 24.0),
        Row(
          spacing: 8.0,
          children: [
            Expanded(
              child: Text(
                "tabs.accounts".t(context),
                style: ledgerHeading(context),
              ),
            ),
            if (searchable && !_reordering)
              SizedBox(
                width: 260.0,
                child: TextField(
                  controller: _searchController,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: "general.search".t(context),
                    prefixIcon: const Icon(Symbols.search_rounded),
                  ),
                ),
              ),
            if (widget.accounts.length > 1)
              TextButton.icon(
                onPressed: () => setState(() => _reordering = !_reordering),
                icon: Icon(
                  _reordering ? Symbols.check_rounded : Symbols.reorder_rounded,
                  size: 20.0,
                ),
                label: Text(
                  (_reordering ? "general.done" : "tabs.accounts.reorder").t(
                    context,
                  ),
                ),
              ),
            TextButton.icon(
              onPressed: () => context.push("/account/new"),
              icon: const Icon(Symbols.add_rounded, size: 20.0),
              label: Text("account.new".t(context)),
            ),
          ],
        ),
        const SizedBox(height: 8.0),
        const AccountLedgerHeader(),
      ],
    );
  }

  Widget _buildReorderableList() => SliverReorderableList(
    itemCount: widget.accounts.length,
    onReorderItem: widget.onReorder,
    proxyDecorator: (child, _, _) => Material(
      color: Theme.of(context).extension<FlowSurfaces>()!.card,
      elevation: 4.0,
      child: child,
    ),
    itemBuilder: (context, index) => ReorderableDragStartListener(
      key: ValueKey(widget.accounts[index].uuid),
      index: index,
      child: MouseRegion(
        cursor: SystemMouseCursors.grab,
        child: _row(widget.accounts[index], dragging: true),
      ),
    ),
  );

  List<Widget> _buildSheet(BuildContext context) {
    final String query = _searchController.text.trim();
    if (query.isNotEmpty) {
      return simpleSortByQuery(widget.accounts, query).map(_row).toList();
    }

    final Iterable<Account> included = widget.accounts.where(
      (account) => !account.excludeFromTotalBalance,
    );
    final Iterable<Account> excluded = widget.accounts.where(
      (account) => account.excludeFromTotalBalance,
    );

    return [
      ...included.map(_row),
      if (included.isNotEmpty)
        _Total(money: Money(_totals.lastOrNull ?? 0.0, primaryCurrency)),
      if (excluded.isNotEmpty) ...[
        const SizedBox(height: 28.0),
        LedgerCaption("tabs.accounts.excluded".t(context)),
        const SizedBox(height: 4.0),
        ...excluded.map(_row),
      ],
    ];
  }

  Widget _row(Account account, {bool dragging = false}) => AccountLedgerRow(
    key: ValueKey(account.uuid),
    account: account,
    summary: _summaries[account.uuid],
    primary: account.uuid == widget.primaryAccountUuid,
    reordering: dragging,
  );
}

/// Total balance and how it moved over the last six months.
class _Headline extends StatelessWidget {
  final List<double> totals;
  final String currency;

  const _Headline({required this.totals, required this.currency});

  @override
  Widget build(BuildContext context) {
    final double current = totals.lastOrNull ?? 0.0;

    return Row(
      crossAxisAlignment: .end,
      spacing: 48.0,
      children: [
        Expanded(
          flex: 4,
          child: Column(
            crossAxisAlignment: .start,
            children: [
              LedgerCaption("tabs.home.totalBalance".t(context)),
              MoneyText(
                Money(current, currency),
                autoSize: true,
                tapToToggleAbbreviation: true,
                initiallyAbbreviated: !LocalPreferences().preferFullAmounts
                    .get(),
                style: context.textTheme.displayLarge?.copyWith(
                  fontSize: 88.0,
                  height: 1.1,
                  letterSpacing: -1.5,
                  color: current < 0 ? context.flowColors.expense : null,
                ),
              ),
              if (totals.isNotEmpty)
                MoneyDeltaLabel(
                  delta: Money(current - totals.first, currency),
                  suffixLabel: "tabs.stats.analytics.inRange".t(context, "6M"),
                ),
            ],
          ),
        ),
        Expanded(
          flex: 5,
          child: Tooltip(
            message: "tabs.stats.analytics.netWorth".t(context),
            child: InkWell(
              onTap: () => context.push("/stats/net-worth"),
              child: SizedBox(
                height: 130.0,
                child: Sparkline(
                  samples: totals,
                  color: context.colorScheme.primary,
                  strokeWidth: 2.5,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The sum of the accounts above, closed off with a double rule.
class _Total extends StatelessWidget {
  final Money money;

  const _Total({required this.money});

  @override
  Widget build(BuildContext context) {
    final BorderSide ink = BorderSide(color: context.colorScheme.onSurface);

    return Container(
      padding: const EdgeInsets.only(bottom: 2.0),
      decoration: BoxDecoration(border: Border(bottom: ink)),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12.0),
        decoration: BoxDecoration(
          border: Border(top: ink, bottom: ink),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                "tabs.home.totalBalance".t(context),
                style: ledgerItalic(context, fontSize: 22.0),
              ),
            ),
            MoneyText(
              money,
              style: context.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
                color: money.amount < 0 ? context.flowColors.expense : null,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
