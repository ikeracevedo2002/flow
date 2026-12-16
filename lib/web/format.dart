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
