import "dart:ui";

import "package:intl/date_symbol_data_local.dart";
import "package:intl/intl.dart";

final Map<String, NumberFormat> _formats = {};

String formatMoney(double amount, String currency) {
  final NumberFormat format = _formats.putIfAbsent(
    currency,
    () => NumberFormat.simpleCurrency(name: currency.isEmpty ? null : currency),
  );
  return format.format(amount);
}

String formatDay(DateTime date) => DateFormat.yMMMMEEEEd().format(date);

String formatDateTime(DateTime date) =>
    DateFormat.yMMMd().add_Hm().format(date);

/// "15 dic" this year, "15 dic 2025" otherwise.
String formatShortDate(DateTime date) => date.year == DateTime.now().year
    ? DateFormat.MMMd().format(date)
    : DateFormat.yMMMd().format(date);

/// Spanish or English formats for dates and money, following the browser
/// like [S] does.
Future<void> initWebLocale() async {
  final String locale = PlatformDispatcher.instance.locale.languageCode == "es"
      ? "es"
      : "en";
  Intl.defaultLocale = locale;
  await initializeDateFormatting(locale);
}
