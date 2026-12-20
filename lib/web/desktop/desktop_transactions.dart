import "dart:async";
import "dart:convert";
import "dart:typed_data";

import "package:file_saver/file_saver.dart";
import "package:flow/web/analytics.dart";
import "package:flow/web/cloud_store.dart";
import "package:flow/web/format.dart";
import "package:flow/web/pages/transaction_dialog.dart";
import "package:flow/web/web_strings.dart";
import "package:flow/web/web_theme.dart";
import "package:flow/web/widgets/entity_avatar.dart";
import "package:flow/web/widgets/panel.dart";
import "package:flutter/material.dart";
import "package:intl/intl.dart";

/// State of the desktop transactions view, owned by the shell so other pages
/// (and keyboard shortcuts) can drive it: filters, selection and the
/// transaction open in the side panel.
class TransactionsController extends ChangeNotifier {
  TransactionQuery _query = const TransactionQuery();
  Period _period = Period.all;
  DateTimeRange? _customRange;
  final Set<String> selected = {};
  String? _openUuid;

  final FocusNode searchFocus = FocusNode(debugLabel: "transactionsSearch");
  final TextEditingController searchText = TextEditingController();

  TransactionQuery get query => _query;
  Period get period => _period;
  String? get openUuid => _openUuid;

  void setQuery(TransactionQuery query) {
    _query = query;
    selected.clear();
    notifyListeners();
  }

  void setPeriod(Period period, [DateTimeRange? custom]) {
    _period = period;
    if (period == Period.custom) _customRange = custom;
    setQuery(
      _query.copyWith(
        range: () => period == Period.custom
            ? _customRange
            : period.rangeAt(DateTime.now()),
      ),
    );
  }

  DateTimeRange? get customRange => _customRange;

  /// Resets every filter; [onlyPending] and [categoryUuid] start a new
  /// filtered view (from the dashboard).
  void showOnly({
    bool onlyPending = false,
    String? categoryUuid,
    Period period = Period.all,
    DateTimeRange? range,
  }) {
    searchText.clear();
    _period = range == null ? period : Period.custom;
    _query = TransactionQuery(
      onlyPending: onlyPending,
      categoryUuid: categoryUuid,
      range: range ?? period.rangeAt(DateTime.now()),
    );
    selected.clear();
    _openUuid = null;
    notifyListeners();
  }

  void clearFilters() => showOnly();

  void toggleSelected(String uuid) {
    if (!selected.remove(uuid)) selected.add(uuid);
    notifyListeners();
  }

  void setSelected(Iterable<String> uuids) {
    selected
      ..clear()
      ..addAll(uuids);
    notifyListeners();
  }

  void open(String? uuid) {
    _openUuid = uuid;
    notifyListeners();
  }

  @override
  void dispose() {
    searchFocus.dispose();
    searchText.dispose();
    super.dispose();
  }
}

/// The desktop transactions view: a filterable, sortable table with bulk
/// actions, and the selected transaction editable in a side panel.
class DesktopTransactions extends StatelessWidget {
  final CloudStore store;
  final TransactionsController controller;

  const DesktopTransactions({
    super.key,
    required this.store,
    required this.controller,
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([store, controller]),
      builder: (context, _) {
        final List<CloudRow> rows = controller.query.apply(
          store,
          store.transactions,
        );
        final CloudRow? open = store.row("transaction", controller.openUuid);
        if (controller.openUuid != null &&
            (open == null || open.isTransactionDeleted)) {
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => controller.open(null),
          );
        }

        return Padding(
          padding: const EdgeInsets.fromLTRB(32.0, 0.0, 32.0, 24.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16.0,
            children: [
              _Toolbar(store: store, controller: controller, rows: rows),
              if (controller.selected.isEmpty &&
                  controller.query.onlyPending &&
                  rows.isNotEmpty)
                _ReviewBar(store: store, rows: rows)
              else if (controller.selected.isEmpty)
                _SummaryStrip(rows: rows)
              else
                _BulkBar(store: store, controller: controller),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 16.0,
                  children: [
                    Expanded(
                      child: _Table(
                        store: store,
                        controller: controller,
                        rows: rows,
                      ),
                    ),
                    AnimatedSize(
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOutCubic,
                      alignment: Alignment.centerLeft,
                      child: open == null || open.isTransactionDeleted
                          ? const SizedBox(width: 0.0)
                          : SizedBox(
                              width: 400.0,
                              child: _DetailPanel(
                                store: store,
                                controller: controller,
                                tx: open,
                                next: _nextToReview(rows, open),
                              ),
                            ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// While reviewing, the pending transaction to open after [current].
  String? _nextToReview(List<CloudRow> rows, CloudRow current) {
    if (!controller.query.onlyPending) return null;
    final int index = rows.indexWhere((tx) => tx.uuid == current.uuid);
    for (final CloudRow tx in [...rows.skip(index + 1), ...rows.take(index)]) {
      if (tx.isPending && tx.uuid != current.uuid && !tx.isTransfer) {
        return tx.uuid;
      }
    }
    return null;
  }
}

/// Shown while filtering pending transactions: how to review them, and
/// confirming them all at once.
class _ReviewBar extends StatelessWidget {
  final CloudStore store;
  final List<CloudRow> rows;

  const _ReviewBar({required this.store, required this.rows});

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    final List<String> pending = [
      for (final CloudRow tx in rows)
        if (tx.isPending) tx.uuid,
    ];
    return Container(
      padding: const EdgeInsets.fromLTRB(16.0, 8.0, 8.0, 8.0),
      decoration: BoxDecoration(
        color: colors.primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12.0),
      ),
      child: Row(
        spacing: 12.0,
        children: [
          Icon(Icons.fact_check_outlined, color: colors.primary),
          Expanded(
            child: Text(
              S.get("reviewHint").replaceAll("{count}", "${pending.length}"),
            ),
          ),
          FilledButton.icon(
            onPressed: pending.isEmpty
                ? null
                : () => store.updateTransactions(
                    pending,
                    (data) => {...data, "isPending": false},
                  ),
            icon: const Icon(Icons.done_all_rounded),
            label: Text(
              S.get("confirmAll").replaceAll("{count}", "${pending.length}"),
            ),
          ),
        ],
      ),
    );
  }
}

/// Sets a transaction's category from the table. For imported payments it
/// offers to remember the choice for that merchant.
Future<void> setCategoryInline(
  BuildContext context,
  CloudStore store,
  CloudRow tx,
  String? categoryUuid,
) async {
  final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
  await store.updateTransactions([
    tx.uuid,
  ], (data) => {...data, "categoryUuid": categoryUuid});
  final String merchant = tx.title.trim();
  final String? name = store.row("category", categoryUuid)?.str("name");
  if (!tx.isAutoImported || name == null || merchant.isEmpty) return;
  messenger.showSnackBar(
    SnackBar(
      content: Text(
        S
            .get("ruleOffer")
            .replaceAll("{merchant}", merchant)
            .replaceAll("{category}", name),
      ),
      action: SnackBarAction(
        label: S.get("ruleOfferAction"),
        onPressed: () async {
          final IngestSettings settings = await store.loadIngestSettings();
          settings.merchantRules
            ..removeWhere((rule) => rule["match"] == merchant)
            ..add({"match": merchant, "category": categoryUuid!});
          await store.saveIngestSettings(settings);
          messenger.showSnackBar(SnackBar(content: Text(S.get("ruleSaved"))));
        },
      ),
    ),
  );
}

// ---- Toolbar ---------------------------------------------------------------

class _Toolbar extends StatelessWidget {
  final CloudStore store;
  final TransactionsController controller;
  final List<CloudRow> rows;

  const _Toolbar({
    required this.store,
    required this.controller,
    required this.rows,
  });

  Future<void> _pickCustomRange(BuildContext context) async {
    final DateTime now = DateTime.now();
    final DateTimeRange? previous = controller.customRange;
    final DateTimeRange? picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(now.year + 1, 12, 31),
      initialDateRange: previous == null
          ? null
          : DateTimeRange(
              start: previous.start,
              end: previous.end.subtract(const Duration(days: 1)),
            ),
      initialEntryMode: DatePickerEntryMode.calendar,
    );
    if (picked == null) return;
    // The picker's end is inclusive; queries use exclusive ends
    controller.setPeriod(
      Period.custom,
      DateTimeRange(
        start: picked.start,
        end: DateUtils.addDaysToDate(DateUtils.dateOnly(picked.end), 1),
      ),
    );
  }

  String _periodLabel() {
    if (controller.period == Period.custom && controller.customRange != null) {
      final DateTimeRange range = controller.customRange!;
      return "${formatShortDate(range.start)} – "
          "${formatShortDate(range.end.subtract(const Duration(days: 1)))}";
    }
    return S.get("period.${controller.period.name}");
  }

  Future<void> _export(BuildContext context) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final String stamp = DateFormat("yyyy-MM-dd").format(DateTime.now());
    // BOM so spreadsheet apps read the accents correctly
    final List<int> bytes = [
      0xEF,
      0xBB,
      0xBF,
      ...utf8.encode(transactionsCsv(store, rows)),
    ];
    try {
      await FileSaver.instance.saveFile(
        name: "flow-transactions-$stamp",
        bytes: Uint8List.fromList(bytes),
        fileExtension: "csv",
        mimeType: MimeType.csv,
      );
      messenger.showSnackBar(SnackBar(content: Text(S.get("exported"))));
    } catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text("${S.get("error")}: $error")),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final TransactionQuery query = controller.query;
    final ThemeData theme = Theme.of(context);

    return Wrap(
      spacing: 12.0,
      runSpacing: 12.0,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SizedBox(
          width: 340.0,
          child: TextField(
            controller: controller.searchText,
            focusNode: controller.searchFocus,
            onChanged: (value) =>
                controller.setQuery(query.copyWith(text: value)),
            decoration: InputDecoration(
              isDense: true,
              prefixIcon: const Icon(Icons.search_rounded, size: 20.0),
              hintText: S.get("search"),
              suffixIcon: query.text.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.all(10.0),
                      child: KeyCap("/"),
                    )
                  : IconButton(
                      icon: const Icon(Icons.close_rounded, size: 18.0),
                      onPressed: () {
                        controller.searchText.clear();
                        controller.setQuery(query.copyWith(text: ""));
                      },
                    ),
            ),
          ),
        ),
        _FilterMenu<Period>(
          icon: Icons.calendar_month_rounded,
          label: _periodLabel(),
          active: controller.period != Period.all,
          options: [
            for (final Period period in Period.values)
              (period, S.get("period.${period.name}"), null),
          ],
          onSelected: (period) => period == Period.custom
              ? _pickCustomRange(context)
              : controller.setPeriod(period),
        ),
        _FilterMenu<String?>(
          icon: Icons.account_balance_wallet_rounded,
          label: query.accountUuid == null
              ? S.get("allAccounts")
              : store.row("account", query.accountUuid)?.str("name") ?? "—",
          active: query.accountUuid != null,
          options: [
            (null, S.get("allAccounts"), null),
            for (final CloudRow account in store.accounts)
              (
                account.uuid,
                account.str("name") ?? "—",
                EntityAvatar(row: account, size: 22.0),
              ),
          ],
          onSelected: (uuid) =>
              controller.setQuery(query.copyWith(accountUuid: () => uuid)),
        ),
        _FilterMenu<String?>(
          icon: Icons.category_rounded,
          label: switch (query.categoryUuid) {
            null => S.get("allCategories"),
            TransactionQuery.noCategory => S.get("noCategory"),
            final String uuid =>
              store.row("category", uuid)?.str("name") ?? "—",
          },
          active: query.categoryUuid != null,
          options: [
            (null, S.get("allCategories"), null),
            (
              TransactionQuery.noCategory,
              S.get("noCategory"),
              const EntityAvatar(row: null, size: 22.0),
            ),
            for (final CloudRow category in store.categories)
              (
                category.uuid,
                category.str("name") ?? "—",
                EntityAvatar(row: category, size: 22.0),
              ),
          ],
          onSelected: (uuid) =>
              controller.setQuery(query.copyWith(categoryUuid: () => uuid)),
        ),
        SegmentedButton<int>(
          showSelectedIcon: false,
          style: const ButtonStyle(visualDensity: VisualDensity.compact),
          segments: [
            ButtonSegment(value: 0, label: Text(S.get("all"))),
            ButtonSegment(
              value: 1,
              icon: const Icon(Icons.schedule_rounded, size: 18.0),
              label: Text(S.get("pendingReview")),
            ),
            ButtonSegment(
              value: 2,
              icon: const Icon(Icons.bolt_rounded, size: 18.0),
              label: Text(S.get("autoImported")),
            ),
          ],
          selected: {
            query.onlyPending
                ? 1
                : query.onlyAutomatic
                ? 2
                : 0,
          },
          onSelectionChanged: (value) => controller.setQuery(
            query.copyWith(
              onlyPending: value.first == 1,
              onlyAutomatic: value.first == 2,
            ),
          ),
        ),
        if (query.hasFilters || controller.period != Period.all)
          TextButton.icon(
            onPressed: controller.clearFilters,
            icon: const Icon(Icons.filter_alt_off_rounded, size: 18.0),
            label: Text(S.get("clearFilters")),
          ),
        Tooltip(
          message: S.get("exportCsv"),
          child: OutlinedButton.icon(
            onPressed: rows.isEmpty ? null : () => _export(context),
            icon: const Icon(Icons.download_rounded, size: 18.0),
            label: Text(S.get("exportCsv")),
            style: OutlinedButton.styleFrom(
              foregroundColor: theme.colorScheme.onSurface,
            ),
          ),
        ),
      ],
    );
  }
}

/// A compact dropdown button for one filter.
class _FilterMenu<T> extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final List<(T, String, Widget?)> options;
  final ValueChanged<T> onSelected;

  const _FilterMenu({
    required this.icon,
    required this.label,
    required this.active,
    required this.options,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return MenuAnchor(
      style: const MenuStyle(
        maximumSize: WidgetStatePropertyAll(Size(320.0, 420.0)),
      ),
      menuChildren: [
        for (final (T value, String text, Widget? leading) in options)
          MenuItemButton(
            leadingIcon: leading,
            onPressed: () => onSelected(value),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 180.0),
              child: Text(text, overflow: TextOverflow.ellipsis),
            ),
          ),
      ],
      builder: (context, menu, _) => OutlinedButton.icon(
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        style: OutlinedButton.styleFrom(
          foregroundColor: active ? colors.primary : colors.onSurface,
          backgroundColor: active
              ? colors.primary.withValues(alpha: 0.08)
              : null,
          side: BorderSide(
            color: active
                ? colors.primary.withValues(alpha: 0.5)
                : hairlineColor(context).withValues(alpha: 0.2),
          ),
        ),
        icon: Icon(icon, size: 18.0),
        label: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 4.0,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 200.0),
              child: Text(label, overflow: TextOverflow.ellipsis),
            ),
            const Icon(Icons.expand_more_rounded, size: 18.0),
          ],
        ),
      ),
    );
  }
}

// ---- Summary and bulk actions ---------------------------------------------

class _SummaryStrip extends StatelessWidget {
  final List<CloudRow> rows;

  const _SummaryStrip({required this.rows});

  @override
  Widget build(BuildContext context) {
    final Map<String, Totals> totals = totalsByCurrency(rows);
    final ThemeData theme = Theme.of(context);
    final TextStyle? muted = theme.textTheme.bodyMedium?.copyWith(
      color: mutedColor(context),
    );
    final TextStyle? value = theme.textTheme.titleSmall?.copyWith(
      fontWeight: FontWeight.w700,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    return SizedBox(
      height: 40.0,
      child: Row(
        spacing: 24.0,
        children: [
          Text(
            S.get("count").replaceAll("{count}", "${rows.length}"),
            style: muted,
          ),
          for (final MapEntry(key: String currency, value: Totals t)
              in totals.entries.take(3))
            Row(
              spacing: 16.0,
              children: [
                _Figure(
                  label: S.get("income"),
                  value: formatMoney(t.income, currency),
                  style: value?.copyWith(color: context.flowColors.income),
                ),
                _Figure(
                  label: S.get("expense"),
                  value: formatMoney(-t.expense, currency),
                  style: value?.copyWith(color: context.flowColors.expense),
                ),
                _Figure(
                  label: S.get("net"),
                  value: formatMoney(t.net, currency),
                  style: value,
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _Figure extends StatelessWidget {
  final String label;
  final String value;
  final TextStyle? style;

  const _Figure({required this.label, required this.value, this.style});

  @override
  Widget build(BuildContext context) => Row(
    spacing: 6.0,
    children: [
      Text(
        label,
        style: Theme.of(
          context,
        ).textTheme.bodySmall?.copyWith(color: mutedColor(context)),
      ),
      Text(value, style: style),
    ],
  );
}

class _BulkBar extends StatelessWidget {
  final CloudStore store;
  final TransactionsController controller;

  const _BulkBar({required this.store, required this.controller});

  /// Selected transactions the web may edit (transfers are app-only).
  List<String> get _editable => [
    for (final String uuid in controller.selected)
      if (store.row("transaction", uuid) case final CloudRow tx
          when !tx.isTransfer)
        uuid,
  ];

  Future<void> _run(
    BuildContext context,
    Map<String, dynamic> Function(Map<String, dynamic>) update,
  ) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    try {
      await store.updateTransactions(_editable, update);
      controller.setSelected(const []);
    } on ConflictException {
      messenger.showSnackBar(SnackBar(content: Text(S.get("conflict"))));
    } catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text("${S.get("error")}: $error")),
      );
    }
  }

  Future<void> _delete(BuildContext context) async {
    final int count = _editable.length;
    final bool? sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        content: Text(S.get("deleteConfirm").replaceAll("{count}", "$count")),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(S.get("cancel")),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(S.get("delete")),
          ),
        ],
      ),
    );
    if (sure != true || !context.mounted) return;
    final String now = DateTime.now().toUtc().toIso8601String();
    await _run(
      context,
      (data) => {...data, "isDeleted": true, "deletedDate": now},
    );
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    final bool anyPending = controller.selected.any(
      (uuid) => store.row("transaction", uuid)?.isPending == true,
    );

    return Container(
      height: 40.0,
      padding: const EdgeInsets.symmetric(horizontal: 8.0),
      decoration: BoxDecoration(
        color: colors.primaryContainer,
        borderRadius: BorderRadius.circular(12.0),
      ),
      child: Row(
        spacing: 4.0,
        children: [
          IconButton(
            tooltip: S.get("deselect"),
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.close_rounded, size: 18.0),
            onPressed: () => controller.setSelected(const []),
          ),
          Text(
            S
                .get("selected")
                .replaceAll("{count}", "${controller.selected.length}"),
            style: Theme.of(
              context,
            ).textTheme.titleSmall?.copyWith(color: colors.onPrimaryContainer),
          ),
          const Spacer(),
          if (anyPending)
            TextButton.icon(
              onPressed: () =>
                  _run(context, (data) => {...data, "isPending": false}),
              icon: const Icon(Icons.check_circle_rounded, size: 18.0),
              label: Text(S.get("confirmSelected")),
            ),
          MenuAnchor(
            style: const MenuStyle(
              maximumSize: WidgetStatePropertyAll(Size(320.0, 420.0)),
            ),
            menuChildren: [
              MenuItemButton(
                leadingIcon: const EntityAvatar(row: null, size: 22.0),
                onPressed: () =>
                    _run(context, (data) => {...data, "categoryUuid": null}),
                child: Text(S.get("noCategory")),
              ),
              for (final CloudRow category in store.categories)
                MenuItemButton(
                  leadingIcon: EntityAvatar(row: category, size: 22.0),
                  onPressed: () => _run(
                    context,
                    (data) => {...data, "categoryUuid": category.uuid},
                  ),
                  child: Text(category.str("name") ?? "—"),
                ),
            ],
            builder: (context, menu, _) => TextButton.icon(
              onPressed: () => menu.isOpen ? menu.close() : menu.open(),
              icon: const Icon(Icons.category_rounded, size: 18.0),
              label: Text(S.get("changeCategory")),
            ),
          ),
          TextButton.icon(
            style: TextButton.styleFrom(foregroundColor: colors.error),
            onPressed: () => _delete(context),
            icon: const Icon(Icons.delete_outline_rounded, size: 18.0),
            label: Text(S.get("deleteSelected")),
          ),
        ],
      ),
    );
  }
}

// ---- Table -----------------------------------------------------------------

const double _rowHeight = 52.0;

class _Table extends StatelessWidget {
  final CloudStore store;
  final TransactionsController controller;
  final List<CloudRow> rows;

  const _Table({
    required this.store,
    required this.controller,
    required this.rows,
  });

  void _sort(SortColumn column) {
    final TransactionQuery query = controller.query;
    final bool ascending = query.sortBy == column
        ? !query.ascending
        : switch (column) {
            SortColumn.date || SortColumn.amount => false,
            _ => true,
          };
    controller.setQuery(query.copyWith(sortBy: column, ascending: ascending));
  }

  @override
  Widget build(BuildContext context) {
    final Set<String> selected = controller.selected;
    final int selectedVisible = rows
        .where((tx) => selected.contains(tx.uuid))
        .length;
    final bool? all = selectedVisible == 0
        ? false
        : selectedVisible == rows.length
        ? true
        : null;

    return Panel(
      padding: EdgeInsets.zero,
      expand: true,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final _Columns columns = _Columns(constraints.maxWidth);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _HeaderRow(
                columns: columns,
                query: controller.query,
                allSelected: all,
                onSelectAll: rows.isEmpty
                    ? null
                    : () => controller.setSelected(
                        all == true ? const [] : rows.map((tx) => tx.uuid),
                      ),
                onSort: _sort,
              ),
              Divider(height: 1.0, color: hairlineColor(context)),
              Expanded(
                child: rows.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 8.0,
                          children: [
                            Icon(
                              Icons.search_off_rounded,
                              size: 40.0,
                              color: mutedColor(context),
                            ),
                            Text(
                              S.get("noTransactions"),
                              style: TextStyle(color: mutedColor(context)),
                            ),
                          ],
                        ),
                      )
                    : ListView.builder(
                        itemExtent: _rowHeight,
                        itemCount: rows.length,
                        itemBuilder: (context, index) {
                          final CloudRow tx = rows[index];
                          return _TransactionRow(
                            store: store,
                            tx: tx,
                            columns: columns,
                            selected: selected.contains(tx.uuid),
                            open: controller.openUuid == tx.uuid,
                            onSelect: () => controller.toggleSelected(tx.uuid),
                            onOpen: () {
                              if (canEditTransaction(context, store, tx)) {
                                controller.open(
                                  controller.openUuid == tx.uuid
                                      ? null
                                      : tx.uuid,
                                );
                              }
                            },
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Which columns fit in the table's width.
class _Columns {
  final bool account;
  final bool category;

  _Columns(double width) : account = width >= 860.0, category = width >= 620.0;

  static const double check = 52.0;
  static const double date = 116.0;
  static const double amount = 150.0;
}

class _HeaderRow extends StatelessWidget {
  final _Columns columns;
  final TransactionQuery query;
  final bool? allSelected;
  final VoidCallback? onSelectAll;
  final ValueChanged<SortColumn> onSort;

  const _HeaderRow({
    required this.columns,
    required this.query,
    required this.allSelected,
    required this.onSelectAll,
    required this.onSort,
  });

  Widget _cell(
    BuildContext context,
    SortColumn column,
    String label, {
    bool alignEnd = false,
  }) {
    final bool active = query.sortBy == column;
    final TextStyle? style = Theme.of(context).textTheme.labelMedium?.copyWith(
      color: active
          ? Theme.of(context).colorScheme.onSurface
          : mutedColor(context),
      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
      letterSpacing: 0.3,
    );
    return InkWell(
      onTap: () => onSort(column),
      borderRadius: BorderRadius.circular(6.0),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12.0, horizontal: 4.0),
        child: Row(
          mainAxisAlignment: alignEnd
              ? MainAxisAlignment.end
              : MainAxisAlignment.start,
          spacing: 4.0,
          children: [
            Flexible(
              child: Text(
                label.toUpperCase(),
                style: style,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            AnimatedOpacity(
              opacity: active ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 120),
              child: Icon(
                query.ascending
                    ? Icons.arrow_upward_rounded
                    : Icons.arrow_downward_rounded,
                size: 14.0,
                color: style?.color,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 20.0),
      child: Row(
        children: [
          SizedBox(
            width: _Columns.check,
            child: Center(
              child: Checkbox(
                tristate: true,
                value: allSelected,
                onChanged: onSelectAll == null ? null : (_) => onSelectAll!(),
              ),
            ),
          ),
          SizedBox(
            width: _Columns.date,
            child: _cell(context, SortColumn.date, S.get("date")),
          ),
          Expanded(
            flex: 5,
            child: _cell(context, SortColumn.title, S.get("title")),
          ),
          if (columns.category)
            Expanded(
              flex: 3,
              child: _cell(context, SortColumn.category, S.get("category")),
            ),
          if (columns.account)
            Expanded(
              flex: 3,
              child: _cell(context, SortColumn.account, S.get("account")),
            ),
          const SizedBox(width: 40.0),
          SizedBox(
            width: _Columns.amount,
            child: _cell(
              context,
              SortColumn.amount,
              S.get("amount"),
              alignEnd: true,
            ),
          ),
        ],
      ),
    );
  }
}

class _TransactionRow extends StatelessWidget {
  final CloudStore store;
  final CloudRow tx;
  final _Columns columns;
  final bool selected;
  final bool open;
  final VoidCallback onSelect;
  final VoidCallback onOpen;

  const _TransactionRow({
    required this.store,
    required this.tx,
    required this.columns,
    required this.selected,
    required this.open,
    required this.onSelect,
    required this.onOpen,
  });

  static final Color _pendingTint = Colors.amber.withValues(alpha: 0.07);

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final CloudRow? category = store.row("category", tx.categoryUuid);
    final CloudRow? account = store.row("account", tx.accountUuid);
    final Color amountColor = tx.isTransfer
        ? colors.onSurface
        : tx.amount >= 0
        ? context.flowColors.income
        : colors.onSurface;
    final TextStyle? muted = theme.textTheme.bodySmall?.copyWith(
      color: mutedColor(context),
    );

    final (IconData, String)? source = tx.isTransfer
        ? (Icons.swap_horiz_rounded, S.get("transfer"))
        : tx.fromApplePay
        ? (Icons.contactless_rounded, S.get("source.applePay"))
        : tx.fromEmail
        ? (Icons.mail_outline_rounded, S.get("source.email"))
        : tx.isAutoImported
        ? (Icons.bolt_rounded, S.get("source.auto"))
        : null;

    return Material(
      color: open
          ? colors.primary.withValues(alpha: 0.10)
          : selected
          ? colors.primary.withValues(alpha: 0.05)
          : tx.isPending
          ? _pendingTint
          : Colors.transparent,
      child: InkWell(
        onTap: onOpen,
        hoverColor: colors.onSurface.withValues(alpha: 0.04),
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: hairlineColor(context)),
              left: BorderSide(
                width: 3.0,
                color: open ? colors.primary : Colors.transparent,
              ),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.only(right: 20.0),
            child: Row(
              children: [
                SizedBox(
                  width: _Columns.check - 3.0,
                  child: Center(
                    child: Checkbox(
                      value: selected,
                      onChanged: (_) => onSelect(),
                    ),
                  ),
                ),
                SizedBox(
                  width: _Columns.date,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4.0),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          formatShortDate(tx.transactionDate),
                          style: theme.textTheme.bodyMedium,
                        ),
                        Text(
                          DateFormat.Hm().format(tx.transactionDate),
                          style: muted,
                        ),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  flex: 5,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4.0),
                    child: Row(
                      spacing: 8.0,
                      children: [
                        if (!columns.category)
                          EntityAvatar(row: category, size: 28.0),
                        Flexible(
                          child: Text(
                            tx.title.isEmpty ? "—" : tx.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (source != null)
                          Tooltip(
                            message: source.$2,
                            child: Icon(
                              source.$1,
                              size: 16.0,
                              color: mutedColor(context),
                            ),
                          ),
                        if (tx.isPending) const _PendingChip(),
                      ],
                    ),
                  ),
                ),
                if (columns.category)
                  Expanded(
                    flex: 3,
                    child: tx.isTransfer
                        ? _EntityCell(row: null, fallback: S.get("transfer"))
                        : _CategoryMenu(
                            store: store,
                            tx: tx,
                            child: _EntityCell(
                              row: category,
                              fallback: S.get("chooseCategory"),
                              highlight: category == null,
                            ),
                          ),
                  ),
                if (columns.account)
                  Expanded(
                    flex: 3,
                    child: _EntityCell(row: account, fallback: "—"),
                  ),
                SizedBox(
                  width: 40.0,
                  child: tx.isPending && !tx.isTransfer
                      ? IconButton(
                          tooltip: S.get("confirm"),
                          visualDensity: VisualDensity.compact,
                          color: colors.primary,
                          icon: const Icon(Icons.check_circle_outline_rounded),
                          onPressed: () =>
                              unawaited(store.confirmTransaction(tx.uuid)),
                        )
                      : null,
                ),
                SizedBox(
                  width: _Columns.amount,
                  child: Text(
                    formatMoney(tx.amount, tx.currency),
                    textAlign: TextAlign.end,
                    maxLines: 1,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: amountColor,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Opens a menu of categories over [child] and applies the choice.
class _CategoryMenu extends StatelessWidget {
  final CloudStore store;
  final CloudRow tx;
  final Widget child;

  const _CategoryMenu({
    required this.store,
    required this.tx,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => PopupMenuButton<String>(
    tooltip: S.get("changeCategory"),
    position: PopupMenuPosition.under,
    constraints: const BoxConstraints(maxHeight: 420.0, minWidth: 220.0),
    onSelected: (value) => unawaited(
      setCategoryInline(context, store, tx, value.isEmpty ? null : value),
    ),
    itemBuilder: (context) => [
      PopupMenuItem(
        value: "",
        child: _EntityCell(row: null, fallback: S.get("noCategory")),
      ),
      for (final CloudRow category in store.categories)
        PopupMenuItem(
          value: category.uuid,
          child: _EntityCell(row: category, fallback: ""),
        ),
    ],
    child: child,
  );
}

class _EntityCell extends StatelessWidget {
  final CloudRow? row;
  final String fallback;

  /// Draws attention to an empty value that should be filled in.
  final bool highlight;

  const _EntityCell({
    required this.row,
    required this.fallback,
    this.highlight = false,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4.0),
    child: Row(
      spacing: 8.0,
      children: [
        EntityAvatar(row: row, size: 24.0),
        Flexible(
          child: Text(
            row?.str("name") ?? fallback,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: highlight
                  ? Theme.of(context).colorScheme.primary
                  : row == null
                  ? mutedColor(context)
                  : null,
              fontWeight: highlight ? FontWeight.w600 : null,
            ),
          ),
        ),
      ],
    ),
  );
}

class _PendingChip extends StatelessWidget {
  const _PendingChip();

  @override
  Widget build(BuildContext context) {
    final Color color = Colors.amber.shade700;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6.0, vertical: 2.0),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6.0),
      ),
      child: Text(
        S.get("pending"),
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: color,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

// ---- Detail panel ----------------------------------------------------------

class _DetailPanel extends StatelessWidget {
  final CloudStore store;
  final TransactionsController controller;
  final CloudRow tx;

  /// What to open after saving, while reviewing pending ones.
  final String? next;

  const _DetailPanel({
    required this.store,
    required this.controller,
    required this.tx,
    required this.next,
  });

  @override
  Widget build(BuildContext context) {
    return Panel(
      padding: EdgeInsets.zero,
      expand: true,
      child: Stack(
        children: [
          SingleChildScrollView(
            padding: const EdgeInsets.all(24.0),
            child: TransactionEditor(
              key: ValueKey(tx.uuid),
              store: store,
              existing: tx,
              onDone: () => controller.open(next),
            ),
          ),
          Positioned(
            top: 14.0,
            right: 14.0,
            child: IconButton(
              tooltip: "${S.get("close")} (Esc)",
              icon: const Icon(Icons.close_rounded),
              onPressed: () => controller.open(null),
            ),
          ),
        ],
      ),
    );
  }
}

/// A key drawn like a keyboard key, for shortcut hints.
class KeyCap extends StatelessWidget {
  final String label;

  const KeyCap(this.label, {super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minWidth: 22.0),
      padding: const EdgeInsets.symmetric(horizontal: 6.0, vertical: 1.0),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(5.0),
        border: Border.all(color: mutedColor(context).withValues(alpha: 0.4)),
      ),
      child: Text(
        label,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: mutedColor(context),
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
