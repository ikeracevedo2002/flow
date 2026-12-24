import "package:flow/data/money.dart";
import "package:flow/l10n/extensions.dart";
import "package:flow/objectbox.dart";
import "package:flow/objectbox/actions.dart";
import "package:flow/prefs/local_preferences.dart";
import "package:flow/services/exchange_rates.dart";
import "package:flow/services/transactions.dart";
import "package:flow/services/user_preferences.dart";
import "package:flow/theme/theme.dart";
import "package:flow/widgets/general/money_text.dart";
import "package:flutter/material.dart";

class TotalBalance extends StatefulWidget {
  final EdgeInsetsGeometry padding;

  /// Defaults to [TextTheme.displayLarge].
  final TextStyle? amountStyle;

  const TotalBalance({
    super.key,
    this.padding = const EdgeInsetsDirectional.only(start: 4.0, top: 8.0),
    this.amountStyle,
  });

  @override
  State<TotalBalance> createState() => _TotalBalanceState();
}

class _TotalBalanceState extends State<TotalBalance> {
  bool initiallyAbbreviated = true;

  late Future<Money?> _getGrandTotalFuture;

  @override
  void initState() {
    super.initState();
    LocalPreferences().primaryCurrency.addListener(_refresh);
    UserPreferencesService().valueNotifier.addListener(_refresh);
    ExchangeRatesService().exchangeRatesCache.addListener(_refresh);

    TransactionsService().addListener(_refresh);

    _getGrandTotalFuture = ObjectBox().getGrandTotal();

    initiallyAbbreviated = !LocalPreferences().preferFullAmounts.get();
  }

  @override
  void dispose() {
    LocalPreferences().primaryCurrency.removeListener(_refresh);
    UserPreferencesService().valueNotifier.removeListener(_refresh);
    ExchangeRatesService().exchangeRatesCache.removeListener(_refresh);

    TransactionsService().removeListener(_refresh);

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Money primaryCurrencyTotalBalance = ObjectBox()
        .getPrimaryCurrencyGrandTotal();

    return FutureBuilder<Money?>(
      future: _getGrandTotalFuture,
      builder: (context, snapshot) {
        final Money value = snapshot.hasData
            ? snapshot.data!
            : primaryCurrencyTotalBalance;

        return Padding(
          padding: widget.padding,
          child: Column(
            crossAxisAlignment: .start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                "tabs.home.totalBalance".t(context).toUpperCase(),
                style: context.textTheme.labelMedium
                    ?.semi(context)
                    .copyWith(letterSpacing: 1.2),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              Flexible(
                child: MoneyText(
                  value,
                  style: widget.amountStyle ?? context.textTheme.displayLarge,
                  initiallyAbbreviated: initiallyAbbreviated,
                  tapToToggleAbbreviation: true,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _refresh() {
    setState(() {
      _getGrandTotalFuture = ObjectBox().getGrandTotal();
    });
  }
}
