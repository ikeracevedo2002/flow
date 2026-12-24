import "package:flow/l10n/extensions.dart";
import "package:flow/theme/theme.dart";
import "package:flow/utils/time_and_range.dart";
import "package:flutter/material.dart";
import "package:material_symbols_icons_flow/symbols.dart";
import "package:moment_dart/moment_dart.dart";

/// Name of [range] as a heading, e.g. "December" or "2025".
String ledgerPeriodName(BuildContext context, TimeRange range) {
  final String name = switch (range) {
    MonthTimeRange() => range.from.toMoment().format(
      range.from.isAtSameYearAs(DateTime.now()) ? "MMMM" : "MMMM YYYY",
    ),
    YearTimeRange() => range.year.toString(),
    _ when range.from <= Moment.minValue && range.to >= Moment.maxValue =>
      "select.timeRange.allTime".t(context),
    _ => "${range.from.toMoment().ll} – ${range.to.toMoment().ll}",
  };

  return name.isEmpty ? name : name[0].toUpperCase() + name.substring(1);
}

/// Heading that names the selected period and steps through its neighbours.
class LedgerPeriodBar extends StatelessWidget {
  final TimeRange range;
  final ValueChanged<TimeRange> onChanged;

  const LedgerPeriodBar({
    super.key,
    required this.range,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final TimeRange range = this.range;

    return Row(
      children: [
        Expanded(
          child: Row(
            children: [
              Flexible(
                child: InkWell(
                  onTap: () => _pick(context),
                  borderRadius: .circular(4.0),
                  child: Text(
                    ledgerPeriodName(context, range),
                    style: context.textTheme.displayMedium?.copyWith(
                      fontStyle: FontStyle.italic,
                      height: 1.2,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              if (range is PageableRange) ...[
                const SizedBox(width: 12.0),
                IconButton(
                  onPressed: () => onChanged(range.last),
                  icon: const Icon(Symbols.arrow_back_rounded, size: 20.0),
                ),
                IconButton(
                  onPressed: () => onChanged(range.next),
                  icon: const Icon(Symbols.arrow_forward_rounded, size: 20.0),
                ),
              ],
            ],
          ),
        ),
        TextButton(
          onPressed: () => _pick(context),
          child: Text("select.timeRange.changeMode".t(context)),
        ),
      ],
    );
  }

  Future<void> _pick(BuildContext context) async {
    final TimeRange? picked = await showTimeRangePickerSheet(
      context,
      initialValue: range,
    );
    if (picked != null) onChanged(picked);
  }
}
