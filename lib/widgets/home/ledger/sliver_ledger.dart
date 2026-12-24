import "package:flow/data/exchange_rates.dart";
import "package:flow/data/single_currency_flow.dart";
import "package:flow/data/transactions_filter/group_range.dart";
import "package:flow/entity/transaction.dart";
import "package:flow/l10n/extensions.dart";
import "package:flow/services/navigation.dart";
import "package:flow/theme/theme.dart";
import "package:flow/widgets/general/money_text_builder.dart";
import "package:flow/widgets/home/ledger/ledger_layout.dart";
import "package:flow/widgets/home/ledger/ledger_row.dart";
import "package:flow/widgets/transactions_selection_controller.dart";
import "package:flutter/material.dart";
import "package:material_symbols_icons_flow/symbols.dart";
import "package:moment_dart/moment_dart.dart";

/// Transactions grouped by period and set in newspaper columns.
///
/// Uses two columns when there is room for them, and builds them lazily.
class SliverLedger extends StatelessWidget {
  final Map<TimeRange, List<Transaction>> transactions;
  final TransactionGroupRange groupBy;
  final bool combineTransfers;
  final ExchangeRates? rates;
  final TransactionsSelectionController selection;

  const SliverLedger({
    super.key,
    required this.transactions,
    required this.groupBy,
    required this.combineTransfers,
    required this.rates,
    required this.selection,
  });

  static const double _twoColumnWidth = 640.0;
  static const double _gutter = 40.0;

  @override
  Widget build(BuildContext context) {
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final List<LedgerBand<TimeRange, Transaction>> bands = layoutLedger(
          transactions,
          columns: constraints.crossAxisExtent >= _twoColumnWidth ? 2 : 1,
        );

        return SliverList.builder(
          itemCount: bands.length,
          itemBuilder: (context, index) => Row(
            crossAxisAlignment: .start,
            spacing: _gutter,
            children: [
              for (final column in bands[index])
                Expanded(child: _buildColumn(column)),
            ],
          ),
        );
      },
    );
  }

  Widget _buildColumn(List<LedgerSegment<TimeRange, Transaction>> segments) {
    final bool showDate = switch (groupBy) {
      .hour || .day => false,
      _ => true,
    };

    return Column(
      crossAxisAlignment: .stretch,
      children: [
        for (final segment in segments) ...[
          if (segment.startsGroup)
            Padding(
              padding: const EdgeInsets.only(top: 20.0, bottom: 6.0),
              child: _PeriodHeading(
                range: segment.group,
                transactions: transactions[segment.group]!,
                rates: rates,
              ),
            ),
          for (final Transaction transaction in segment.items)
            LedgerRow(
              key: ValueKey(transaction.uuid),
              transaction: transaction,
              combineTransfers: combineTransfers,
              showDate: showDate,
              selection: selection,
            ),
        ],
      ],
    );
  }
}

/// Name of the period and its net flow, above an ink rule.
class _PeriodHeading extends StatefulWidget {
  final TimeRange range;
  final List<Transaction> transactions;
  final ExchangeRates? rates;

  const _PeriodHeading({
    required this.range,
    required this.transactions,
    required this.rates,
  });

  @override
  State<_PeriodHeading> createState() => _PeriodHeadingState();
}

class _PeriodHeadingState extends State<_PeriodHeading> {
  bool _hovered = false;

  String get _title {
    final String title = switch (widget.range) {
      DayTimeRange day => _dayTitle(day.from.toMoment()),
      TimeRange other => other.format(),
    };

    return title.isEmpty
        ? title
        : title.characters.first.toUpperCase() +
              title.characters.skip(1).string;
  }

  /// "Yesterday", then plain weekday names for a week, then the full date.
  String _dayTitle(Moment day) {
    final DateTime today = Moment.startOfToday();
    // Rounded, as days are an hour off around daylight saving changes.
    final int age = (today.difference(day).inHours / 24).round();

    return switch (age) {
      0 || 1 => day.calendar(omitHours: true),
      > 1 && < 7 => day.format("dddd"),
      _ => day.format("LL"),
    };
  }

  @override
  Widget build(BuildContext context) {
    final SingleCurrencyFlow flow = SingleCurrencyFlow()
      ..addAll(
        widget.transactions.where((t) => !t.isTransfer).map((t) => t.money),
        widget.rates,
      );

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(color: context.colorScheme.onSurface),
          ),
        ),
        child: SizedBox(
          height: 34.0,
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _title,
                  style: context.textTheme.displayMedium?.copyWith(
                    fontSize: 24.0,
                    height: 1.2,
                    letterSpacing: 0.0,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              AnimatedOpacity(
                opacity: _hovered ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 120),
                child: IconButton(
                  onPressed: _addTransaction,
                  tooltip: "transaction.new".t(context),
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  icon: const Icon(Symbols.add_rounded, size: 18.0),
                ),
              ),
              MoneyTextBuilder(
                money: flow.totalFlow,
                builder: (context, amount, _) => Text(
                  flow.hasMissingData ? "~$amount" : amount,
                  style: context.textTheme.labelMedium?.semi(context),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _addTransaction() => NavigationService().add(
    "/transaction/new?transactionDate="
    "${widget.range.from.toIso8601String()}",
  );
}
