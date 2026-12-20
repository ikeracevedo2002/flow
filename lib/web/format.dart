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
