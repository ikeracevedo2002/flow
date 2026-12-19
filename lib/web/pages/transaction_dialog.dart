import "package:flow/web/cloud_store.dart";
import "package:flow/web/format.dart";
import "package:flow/web/web_strings.dart";
import "package:flow/web/widgets/entity_avatar.dart";
import "package:flutter/material.dart";
import "package:flutter/services.dart";

/// Whether [existing] can be edited on the web; explains why not otherwise.
bool canEditTransaction(
  BuildContext context,
  CloudStore store,
  CloudRow? existing,
) {
  final String? problem = existing?.isTransfer == true
      ? S.get("transferReadOnly")
      : store.activeAccounts.isEmpty
      ? S.get("noAccounts")
      : null;
  if (problem == null) return true;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(problem)));
  return false;
}

Future<void> showTransactionDialog(
  BuildContext context,
  CloudStore store, {
  CloudRow? existing,
}) async {
  if (!canEditTransaction(context, store, existing)) return;
  await showDialog<void>(
    context: context,
    builder: (context) => Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480.0),
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: TransactionEditor(
            store: store,
            existing: existing,
            onDone: () => Navigator.pop(context),
          ),
        ),
      ),
    ),
  );
}

/// The form to create or edit a transaction, with its title and buttons.
///
/// Used in a dialog (phone layout, new transactions) and in the side panel
/// of the desktop transactions table. Ctrl/⌘ + Enter saves.
class TransactionEditor extends StatefulWidget {
  final CloudStore store;
  final CloudRow? existing;

  /// Called after saving or deleting, and on cancel.
  final VoidCallback onDone;

  const TransactionEditor({
    super.key,
    required this.store,
    required this.onDone,
    this.existing,
  });

  @override
  State<TransactionEditor> createState() => _TransactionEditorState();
}

class _TransactionEditorState extends State<TransactionEditor> {
  late final TextEditingController _title = TextEditingController(
    text: widget.existing?.title,
  );
  late final TextEditingController _amount = TextEditingController(
    text: widget.existing == null
        ? ""
        : widget.existing!.amount.abs().toStringAsFixed(2),
  );
  late final TextEditingController _notes = TextEditingController(
    text: widget.existing?.str("description"),
  );

  late bool _isExpense = (widget.existing?.amount ?? -1) < 0;
  late String _accountUuid =
      widget.existing?.accountUuid ?? widget.store.activeAccounts.first.uuid;
  late String? _categoryUuid = widget.existing?.categoryUuid;
  late DateTime _date = widget.existing?.transactionDate ?? DateTime.now();
  late bool _pending = widget.existing?.isPending ?? false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _amount.dispose();
    _notes.dispose();
    super.dispose();
  }

  double? get _parsedAmount {
    final String raw = _amount.text.trim().replaceAll(" ", "");
    // Accept both "1.234,56" and "1,234.56"
    final String normalized =
        raw.contains(",") && raw.lastIndexOf(",") > raw.lastIndexOf(".")
        ? raw.replaceAll(".", "").replaceAll(",", ".")
        : raw.replaceAll(",", "");
    return double.tryParse(normalized);
  }

  Future<void> _pickDate() async {
    final DateTime? day = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (day == null || !mounted) return;
    final TimeOfDay? time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_date),
    );
    setState(() {
      _date = DateTime(
        day.year,
        day.month,
        day.day,
        time?.hour ?? _date.hour,
        time?.minute ?? _date.minute,
      );
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      if (mounted) widget.onDone();
    } on ConflictException {
      if (mounted) setState(() => _error = S.get("conflict"));
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _save() {
    if (_busy) return;
    final double? amount = _parsedAmount;
    if (amount == null || amount == 0) {
      setState(() => _error = S.get("invalidAmount"));
      return;
    }
    _run(
      () => widget.store.saveTransaction(
        uuid: widget.existing?.uuid,
        title: _title.text.trim(),
        signedAmount: _isExpense ? -amount.abs() : amount.abs(),
        accountUuid: _accountUuid,
        categoryUuid: _categoryUuid,
        date: _date,
        description: _notes.text.trim().isEmpty ? null : _notes.text,
        isPending: _pending,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final CloudStore store = widget.store;
    final List<CloudRow> accounts = store.accounts
        .where((a) => !a.flag("archived") || a.uuid == _accountUuid)
        .toList();

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, control: true): _save,
        const SingleActivator(LogicalKeyboardKey.enter, meta: true): _save,
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14.0,
        children: [
          Text(
            S.get(
              widget.existing == null ? "newTransaction" : "editTransaction",
            ),
            style: theme.textTheme.titleLarge,
          ),
          SegmentedButton<bool>(
            segments: [
              ButtonSegment(
                value: true,
                icon: const Icon(Icons.south_east_rounded),
                label: Text(S.get("expense")),
              ),
              ButtonSegment(
                value: false,
                icon: const Icon(Icons.north_east_rounded),
                label: Text(S.get("income")),
              ),
            ],
            selected: {_isExpense},
            onSelectionChanged: (value) =>
                setState(() => _isExpense = value.first),
          ),
          TextField(
            controller: _amount,
            autofocus: widget.existing == null,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            style: theme.textTheme.headlineSmall,
            onSubmitted: (_) => _save(),
            decoration: InputDecoration(
              labelText: S.get("amount"),
              suffixText: store.row("account", _accountUuid)?.str("currency"),
            ),
          ),
          TextField(
            controller: _title,
            maxLength: 256,
            onSubmitted: (_) => _save(),
            decoration: InputDecoration(
              labelText: S.get("title"),
              counterText: "",
            ),
          ),
          DropdownButtonFormField<String>(
            initialValue: _accountUuid,
            isExpanded: true,
            decoration: InputDecoration(labelText: S.get("account")),
            items: [
              for (final CloudRow account in accounts)
                DropdownMenuItem(
                  value: account.uuid,
                  child: _EntityLabel(
                    row: account,
                    label:
                        "${account.str("name")} (${account.str("currency")})",
                  ),
                ),
            ],
            // Like the app, the currency can't change on an existing one
            onChanged: widget.existing != null
                ? null
                : (value) => setState(() => _accountUuid = value!),
          ),
          DropdownButtonFormField<String?>(
            initialValue: _categoryUuid,
            isExpanded: true,
            decoration: InputDecoration(labelText: S.get("category")),
            items: [
              DropdownMenuItem(
                value: null,
                child: _EntityLabel(row: null, label: S.get("noCategory")),
              ),
              for (final CloudRow category in store.categories)
                DropdownMenuItem(
                  value: category.uuid,
                  child: _EntityLabel(
                    row: category,
                    label: category.str("name") ?? "",
                  ),
                ),
            ],
            onChanged: (value) => setState(() => _categoryUuid = value),
          ),
          InkWell(
            borderRadius: BorderRadius.circular(4.0),
            onTap: _pickDate,
            child: InputDecorator(
              decoration: InputDecoration(
                labelText: S.get("date"),
                suffixIcon: const Icon(Icons.event_rounded),
              ),
              child: Text(formatDateTime(_date)),
            ),
          ),
          TextField(
            controller: _notes,
            minLines: 2,
            maxLines: 6,
            decoration: InputDecoration(labelText: S.get("notes")),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: _pending,
            title: Text(S.get("pending")),
            subtitle: Text(S.get("pendingHint")),
            onChanged: (value) => setState(() => _pending = value!),
          ),
          if (_error != null)
            Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
          Row(
            spacing: 8.0,
            children: [
              if (widget.existing != null)
                IconButton(
                  tooltip: S.get("delete"),
                  onPressed: _busy
                      ? null
                      : () => _run(
                          () => store.deleteTransaction(widget.existing!.uuid),
                        ),
                  icon: const Icon(Icons.delete_outline_rounded),
                  color: theme.colorScheme.error,
                ),
              const Spacer(),
              TextButton(
                onPressed: widget.onDone,
                child: Text(S.get("cancel")),
              ),
              Tooltip(
                message: "Ctrl + Enter",
                child: FilledButton(
                  onPressed: _busy ? null : _save,
                  child: Text(S.get("save")),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _EntityLabel extends StatelessWidget {
  final CloudRow? row;
  final String label;

  const _EntityLabel({required this.row, required this.label});

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 10.0,
    children: [
      EntityAvatar(row: row, size: 24.0),
      Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
    ],
  );
}
