import "dart:ui";

import "package:intl/date_symbol_data_local.dart";
import "package:intl/intl.dart";

final Map<String, NumberFormat> _formats = {};

/// Currencies that are written without cents in everyday use.
const Set<String> _wholeCurrencies = {
  "CLP",
  "COP",
  "IDR",
  "ISK",
  "JPY",
  "KRW",
  "PYG",
  "UGX",
  "VND",
  "XAF",
  "XOF",
};

/// Digits after the decimal separator for [currency].
int currencyDecimals(String currency) =>
    _wholeCurrencies.contains(currency.toUpperCase()) ? 0 : 2;

/// Whether [currency] goes before the number. Peso-like currencies ("$") do
/// in Latin American Spanish ("$ 48.900"), unlike the euro ("48,90 €").
bool _symbolFirst(String symbol) =>
    Intl.defaultLocale?.startsWith("es") != true || symbol.endsWith(r"$");

String _symbol(String currency) => currency.isEmpty
    ? ""
    : NumberFormat.simpleCurrency(name: currency).currencySymbol;

/// "$ 60.535.522" for pesos, "1.234,56 €" for euros, "$1,234.56" in English.
String formatMoney(double amount, String currency) {
  final NumberFormat format = _formats.putIfAbsent(currency, () {
    final String symbol = _symbol(currency);
    final int decimals = currencyDecimals(currency);
    final String digits = decimals == 0 ? "#,##0" : "#,##0.00";
    final bool spanish = Intl.defaultLocale?.startsWith("es") == true;
    final String pattern = _symbolFirst(symbol)
        ? (spanish ? "¤\u00A0$digits" : "¤$digits")
        : "$digits\u00A0¤";
    return NumberFormat.currency(
      name: currency.isEmpty ? null : currency,
      symbol: symbol,
      decimalDigits: decimals,
      customPattern: pattern,
    );
  });
  return format.format(amount);
}

/// Short amounts for charts and tight spaces: "$ 2,5 M", "$ 250 mil".
String formatMoneyCompact(double amount, String currency) {
  final String number = NumberFormat.compact().format(amount.abs());
  final String symbol = _symbol(currency);
  final String sign = amount < 0 ? "-" : "";
  if (symbol.isEmpty) return "$sign$number";
  final bool spanish = Intl.defaultLocale?.startsWith("es") == true;
  return _symbolFirst(symbol)
      ? "$sign$symbol${spanish ? "\u00A0" : ""}$number"
      : "$sign$number\u00A0$symbol";
}

/// An amount as people type it back into a field: "48.900" or "48,9".
String formatAmountInput(double amount, String currency) {
  final int decimals = currencyDecimals(currency);
  final bool whole = amount == amount.roundToDouble();
  return NumberFormat.decimalPatternDigits(
    decimalDigits: whole ? 0 : decimals,
  ).format(amount);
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

/// Reads a number as people type it: "1.234,56", "1,234.56", "5.230.400",
/// "9,25" or "9.25". A single separator followed by exactly three digits is
/// taken as thousands ("5.230" is five thousand).
double? parseUserNumber(String input) {
  String raw = input.trim().replaceAll(RegExp(r"[\s'%]"), "");
  final bool negative = raw.startsWith("-");
  raw = raw.replaceFirst(RegExp(r"^[-+]"), "");
  if (!RegExp(r"^[\d.,]+$").hasMatch(raw)) return null;

  final int lastDot = raw.lastIndexOf(".");
  final int lastComma = raw.lastIndexOf(",");
  String normalized;
  if (lastDot != -1 && lastComma != -1) {
    final String decimal = lastDot > lastComma ? "." : ",";
    final String thousands = decimal == "." ? "," : ".";
    normalized = raw.replaceAll(thousands, "").replaceAll(decimal, ".");
  } else {
    final String separator = lastDot != -1 ? "." : ",";
    final int count = separator.allMatches(raw).length;
    final bool thousands =
        count > 1 ||
        (count == 1 && raw.length - raw.indexOf(separator) - 1 == 3);
    normalized = thousands
        ? raw.replaceAll(separator, "")
        : raw.replaceAll(separator, ".");
  }
  final double? value = double.tryParse(normalized);
  return value == null ? null : (negative ? -value : value);
}

/// 9.25 → "9,25" (Spanish) or "9.25".
String formatRate(double rate) =>
    NumberFormat("#,##0.###", Intl.defaultLocale).format(rate);
