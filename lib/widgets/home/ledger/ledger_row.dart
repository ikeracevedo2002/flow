import "package:flow/entity/transaction.dart";
import "package:flow/entity/transaction/extensions/default/transfer.dart";
import "package:flow/l10n/extensions.dart";
import "package:flow/objectbox/actions.dart";
import "package:flow/prefs/local_preferences.dart";
import "package:flow/providers/accounts_provider.dart";
import "package:flow/services/user_preferences.dart";
import "package:flow/theme/theme.dart";
import "package:flow/utils/utils.dart";
import "package:flow/widgets/general/money_text_builder.dart";
import "package:flow/widgets/transaction_list_tile_theme.dart";
import "package:flow/widgets/transactions_selection_controller.dart";
import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:go_router/go_router.dart";
import "package:material_symbols_icons_flow/symbols.dart";
import "package:moment_dart/moment_dart.dart";

enum _RowAction { select, duplicate, confirm, hold, delete }

/// One transaction as a line in the ledger: title, account, dotted leader and
/// amount.
///
/// Click to open it, Ctrl/⌘-click or long press to select it, and right click
/// for the remaining actions.
class LedgerRow extends StatelessWidget {
  final Transaction transaction;
  final bool combineTransfers;

  /// Shows the date, for groups that span more than a day.
  final bool showDate;

  final TransactionsSelectionController selection;

  const LedgerRow({
    super.key,
    required this.transaction,
    required this.combineTransfers,
    required this.showDate,
    required this.selection,
  });

  bool get _pending =>
      transaction.isPending == true && transaction.isDeleted != true;

  @override
  Widget build(BuildContext context) {
    final bool selected = selection.contains(transaction.uuid);

    return Semantics(
      selected: selected,
      child: Material(
        color: selected
            ? context.colorScheme.primary.withAlpha(0x20)
            : kTransparent,
        borderRadius: .circular(4.0),
        child: InkWell(
          borderRadius: .circular(4.0),
          onTap: () => _handleTap(context),
          onLongPress: () => selection.toggle(transaction),
          onSecondaryTapUp: (details) =>
              _showMenu(context, details.globalPosition),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6.0),
            child: Row(
              children: [
                if (selection.active) ...[
                  Icon(
                    selected
                        ? Symbols.check_box_rounded
                        : Symbols.check_box_outline_blank_rounded,
                    size: 18.0,
                    color: selected ? context.colorScheme.primary : null,
                  ),
                  const SizedBox(width: 8.0),
                ],
                Expanded(child: _Description(row: this)),
                const SizedBox(width: 8.0),
                _buildAmount(context),
                if (_pending)
                  IconButton(
                    onPressed: _confirm,
                    tooltip: "general.confirm".t(context),
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Symbols.check_rounded, size: 20.0),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAmount(BuildContext context) {
    final bool primaryCurrency =
        transaction.currency == UserPreferencesService().primaryCurrency;

    return MoneyTextBuilder(
      money: transaction.money,
      displayAbsoluteAmount: transaction.isTransfer && combineTransfers,
      omitCurrency: primaryCurrency,
      // Some locales leave a space where the currency was, which would push
      // the amount off the column's edge.
      builder: (context, amount, _) => Text(
        amount.trim(),
        style: context.textTheme.bodyMedium?.copyWith(
          fontWeight: FontWeight.w700,
          color: transaction.type == TransactionType.income
              ? context.flowColors.income
              : null,
        ),
      ),
    );
  }

  void _handleTap(BuildContext context) {
    final HardwareKeyboard keyboard = HardwareKeyboard.instance;

    if (selection.active ||
        keyboard.isControlPressed ||
        keyboard.isMetaPressed) {
      selection.toggle(transaction);
      return;
    }

    context.push("/transaction/${transaction.id}");
  }

  Future<void> _showMenu(BuildContext context, Offset position) async {
    final RenderBox overlay =
        Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;

    final _RowAction? action = await showMenu<_RowAction>(
      context: context,
      position: RelativeRect.fromRect(
        overlay.globalToLocal(position) & Size.zero,
        Offset.zero & overlay.size,
      ),
      items: [
        _menuItem(
          .select,
          Symbols.check_box_rounded,
          "general.select",
          context,
        ),
        _menuItem(
          .duplicate,
          Symbols.content_copy_rounded,
          "transaction.duplicate",
          context,
        ),
        if (_pending)
          _menuItem(.confirm, Symbols.check_rounded, "general.confirm", context)
        else if (transaction.holdable())
          _menuItem(
            .hold,
            Symbols.search_activity_rounded,
            "transaction.pending",
            context,
          ),
        _menuItem(
          .delete,
          Symbols.delete_forever_rounded,
          "transaction.moveToTrashBin",
          context,
        ),
      ],
    );

    if (!context.mounted) return;

    switch (action) {
      case .select:
        selection.toggle(transaction);
      case .duplicate:
        transaction.duplicate();
      case .confirm:
        _confirm();
      case .hold:
        _confirm(false);
      case .delete:
        await transaction.moveToTrashBin(context);
      case null:
        return;
    }
  }

  PopupMenuItem<_RowAction> _menuItem(
    _RowAction action,
    IconData icon,
    String translationKey,
    BuildContext context,
  ) => PopupMenuItem(
    value: action,
    child: Row(
      spacing: 12.0,
      children: [
        Icon(icon, size: 20.0),
        Flexible(child: Text(translationKey.t(context))),
      ],
    ),
  );

  void _confirm([bool confirm = true]) {
    transaction.confirm(
      confirm,
      LocalPreferences().pendingTransactions.updateDateUponConfirmation.get(),
    );
  }
}

/// Title and details, followed by the dotted leader that fills the line.
class _Description extends StatelessWidget {
  final LedgerRow row;

  const _Description({required this.row});

  @override
  Widget build(BuildContext context) {
    final Transaction transaction = row.transaction;
    final TransactionListTileThemeData theme =
        TransactionListTileTheme.maybeOf(context)?.data ??
        TransactionListTileThemeData.fallback;

    final String? category = transaction.category.target?.name;
    final String title = switch (transaction.title) {
      String title when title.isNotEmpty => title,
      _ =>
        (theme.useCategoryNameForUntitledTransactionsOrDefault
                ? category
                : null) ??
            "transaction.fallbackTitle".t(context),
    };

    final List<String> details = [
      ?_accountLabel(context),
      if (theme.showCategoryOrDefault && category != title) ?category,
      if (theme.showExternalSourceOrDefault) ?transaction.externalProviderName,
      if (row.showDate || row._pending)
        transaction.transactionDate.toMoment().format("ll"),
    ];

    return LayoutBuilder(
      builder: (context, constraints) => Row(
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: (constraints.maxWidth - 24.0).clamp(0, double.infinity),
            ),
            child: Text.rich(
              TextSpan(
                text: title,
                children: [
                  if (transaction.isRecurring)
                    const WidgetSpan(
                      alignment: PlaceholderAlignment.middle,
                      child: Padding(
                        padding: EdgeInsetsDirectional.only(start: 4.0),
                        child: Icon(Symbols.repeat_rounded, size: 14.0),
                      ),
                    ),
                  TextSpan(
                    text: "  ${details.join(" · ")}",
                    style: context.textTheme.labelSmall
                        ?.semi(context)
                        .copyWith(fontWeight: FontWeight.w500),
                  ),
                ],
              ),
              style: context.textTheme.bodyMedium,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 8.0),
          Expanded(
            child: CustomPaint(
              size: const Size(0.0, 12.0),
              painter: _LeaderPainter(
                context.colorScheme.onSurface.withAlpha(0x59),
              ),
            ),
          ),
        ],
      ),
    );
  }

  String? _accountLabel(BuildContext context) {
    final AccountsProvider accounts = AccountsProvider.of(context);
    final Transaction transaction = row.transaction;

    if (transaction.isTransfer && row.combineTransfers) {
      final Transfer? transfer = transaction.extensions.transfer;
      if (transfer != null) {
        final String? from = accounts.getName(transfer.fromAccountUuid);
        final String? to = accounts.getName(transfer.toAccountUuid);
        return "${from ?? "?"} → ${to ?? "?"}";
      }
    }

    return accounts.getName(transaction.accountUuid) ??
        transaction.account.target?.name;
  }
}

/// Row of dots leading the eye from the description to the amount.
class _LeaderPainter extends CustomPainter {
  final Color color;

  const _LeaderPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final Paint paint = Paint()..color = color;

    for (double x = 0.5; x < size.width; x += 4.0) {
      canvas.drawCircle(Offset(x, size.height - 2.0), 0.7, paint);
    }
  }

  @override
  bool shouldRepaint(_LeaderPainter oldDelegate) => color != oldDelegate.color;
}
