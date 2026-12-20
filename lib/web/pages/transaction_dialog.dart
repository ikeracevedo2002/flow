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
        : formatAmountInput(
            widget.existing!.amount.abs(),
            widget.existing!.currency,
          ),
  );
  final TextEditingController _toAmount = TextEditingController();
  late final TextEditingController _notes = TextEditingController(
    text: widget.existing?.str("description"),
  );

  late _Kind _kind = (widget.existing?.amount ?? -1) < 0
      ? _Kind.expense
      : _Kind.income;
  late String _accountUuid =
      widget.existing?.accountUuid ?? widget.store.activeAccounts.first.uuid;
  late String? _toAccountUuid = _defaultDestination();
  late bool _showNotes = (widget.existing?.str("description") ?? "")
      .trim()
      .isNotEmpty;
  late String? _categoryUuid = widget.existing?.categoryUuid;
  late DateTime _date = widget.existing?.transactionDate ?? DateTime.now();
  late bool _pending = widget.existing?.isPending ?? false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _amount.dispose();
    _toAmount.dispose();
    _notes.dispose();
    super.dispose();
  }

  double? get _parsedAmount => parseUserNumber(_amount.text);

  /// Another active account to transfer to, preferring savings.
  String? _defaultDestination() {
    final List<CloudRow> others = widget.store.activeAccounts
        .where((a) => a.uuid != _accountUuid)
        .toList();
    if (others.isEmpty) return null;
    return others
        .firstWhere(
          (a) => a.str("type") == "savings",
          orElse: () => others.first,
        )
        .uuid;
  }

  String? _currencyOf(String? accountUuid) =>
      widget.store.row("account", accountUuid)?.str("currency");

  bool get _crossCurrency =>
      _kind == _Kind.transfer &&
      _currencyOf(_accountUuid) != _currencyOf(_toAccountUuid);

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

  void _save({bool confirm = false}) {
    if (_busy) return;
    final double? amount = _parsedAmount;
    if (amount == null || amount == 0) {
      setState(() => _error = S.get("invalidAmount"));
      return;
    }
    if (_kind == _Kind.transfer) {
      _saveTransfer(amount.abs());
      return;
    }
    _run(
      () => widget.store.saveTransaction(
        uuid: widget.existing?.uuid,
        title: _title.text.trim(),
        signedAmount: _kind == _Kind.expense ? -amount.abs() : amount.abs(),
        accountUuid: _accountUuid,
        categoryUuid: _categoryUuid,
        date: _date,
        description: _notes.text.trim().isEmpty ? null : _notes.text,
        isPending: confirm ? false : _pending,
      ),
    );
  }

  void _saveTransfer(double amount) {
    final String? to = _toAccountUuid;
    final double? toAmount = _crossCurrency
        ? parseUserNumber(_toAmount.text)?.abs()
        : null;
    final String? problem = to == null || to == _accountUuid
        ? S.get("transfer.sameAccount")
        : _crossCurrency && (toAmount == null || toAmount == 0)
        ? S.get("transfer.toAmountRequired")
        : null;
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    _run(
      () => widget.store.saveTransfer(
        fromAccountUuid: _accountUuid,
        toAccountUuid: to!,
        amount: amount,
        toAmount: toAmount,
        title: _title.text,
        date: _date,
        description: _notes.text.trim().isEmpty ? null : _notes.text,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final CloudStore store = widget.store;
    final TextStyle? fieldStyle = theme.textTheme.bodyLarge;
    final List<CloudRow> accounts = store.accounts
        .where((a) => !a.flag("archived") || a.uuid == _accountUuid)
        .toList();
    final bool isNew = widget.existing == null;
    final bool transfer = _kind == _Kind.transfer;
    final bool canConfirm = !isNew && (widget.existing?.isPending ?? false);

    DropdownMenuItem<String> accountItem(CloudRow account) => DropdownMenuItem(
      value: account.uuid,
      child: _EntityLabel(
        row: account,
        label: "${account.str("name")} (${account.str("currency")})",
      ),
    );

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, control: true): () =>
            _save(confirm: canConfirm),
        const SingleActivator(LogicalKeyboardKey.enter, meta: true): () =>
            _save(confirm: canConfirm),
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14.0,
        children: [
          Text(
            S.get(isNew ? "newTransaction" : "editTransaction"),
            style: theme.textTheme.titleLarge,
          ),
          SegmentedButton<_Kind>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(
                value: _Kind.expense,
                label: Text(S.get("expense")),
              ),
              ButtonSegment(value: _Kind.income, label: Text(S.get("income"))),
              if (isNew && store.activeAccounts.length > 1)
                ButtonSegment(
                  value: _Kind.transfer,
                  label: Text(S.get("transfer")),
                ),
            ],
            selected: {_kind},
            onSelectionChanged: (value) => setState(() {
              _kind = value.first;
              _error = null;
            }),
          ),
          TextField(
            controller: _amount,
            autofocus: isNew,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            style: theme.textTheme.headlineSmall,
            onSubmitted: (_) => _save(confirm: canConfirm),
            decoration: InputDecoration(
              labelText: S.get(transfer ? "transfer.amount" : "amount"),
              suffixText: _currencyOf(_accountUuid),
            ),
          ),
          TextField(
            controller: _title,
            maxLength: 256,
            style: fieldStyle,
            onSubmitted: (_) => _save(confirm: canConfirm),
            decoration: InputDecoration(
              labelText: S.get("title"),
              hintText: transfer ? S.get("transfer.titleHint") : null,
              counterText: "",
            ),
          ),
          DropdownButtonFormField<String>(
            initialValue: _accountUuid,
            isExpanded: true,
            style: fieldStyle,
            decoration: InputDecoration(
              labelText: S.get(transfer ? "transfer.from" : "account"),
              // Like the app, the currency can't change on an existing one
              helperText: isNew ? null : S.get("accountLocked"),
            ),
            items: [
              for (final CloudRow account in accounts) accountItem(account),
            ],
            onChanged: !isNew
                ? null
                : (value) => setState(() {
                    _accountUuid = value!;
                    if (_toAccountUuid == value) {
                      _toAccountUuid = _defaultDestination();
                    }
                  }),
          ),
          if (transfer) ...[
            DropdownButtonFormField<String>(
              initialValue: _toAccountUuid,
              isExpanded: true,
              style: fieldStyle,
              decoration: InputDecoration(labelText: S.get("transfer.to")),
              items: [
                for (final CloudRow account in store.activeAccounts)
                  if (account.uuid != _accountUuid) accountItem(account),
              ],
              onChanged: (value) => setState(() => _toAccountUuid = value),
            ),
            if (_crossCurrency)
              TextField(
                controller: _toAmount,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                style: fieldStyle,
                decoration: InputDecoration(
                  labelText: S.get("transfer.toAmount"),
                  suffixText: _currencyOf(_toAccountUuid),
                ),
              ),
          ] else
            DropdownButtonFormField<String?>(
              initialValue: _categoryUuid,
              isExpanded: true,
              style: fieldStyle,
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
              child: Text(formatDateTime(_date), style: fieldStyle),
            ),
          ),
          if (_showNotes)
            TextField(
              controller: _notes,
              minLines: 2,
              maxLines: 6,
              style: fieldStyle,
              decoration: InputDecoration(labelText: S.get("notes")),
            )
          else
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => setState(() => _showNotes = true),
                icon: const Icon(Icons.add_rounded),
                label: Text(S.get("addNote")),
              ),
            ),
          if (!transfer && !canConfirm)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: _pending,
              title: Text(S.get("pending")),
              subtitle: Text(S.get("pendingHint")),
              onChanged: (value) => setState(() => _pending = value!),
            ),
          if (canConfirm)
            Container(
              padding: const EdgeInsets.all(12.0),
              decoration: BoxDecoration(
                color: theme.colorScheme.tertiaryContainer.withValues(
                  alpha: 0.5,
                ),
                borderRadius: BorderRadius.circular(10.0),
              ),
              child: Row(
                spacing: 10.0,
                children: [
                  Icon(
                    Icons.schedule_rounded,
                    size: 18.0,
                    color: theme.colorScheme.onTertiaryContainer,
                  ),
                  Expanded(child: Text(S.get("pendingBanner"))),
                ],
              ),
            ),
          if (_error != null)
            Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
          if (canConfirm)
            Tooltip(
              message: "Enter",
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(44.0),
                ),
                onPressed: _busy ? null : () => _save(confirm: true),
                icon: const Icon(Icons.check_rounded),
                label: Text(S.get("confirm")),
              ),
            ),
          Row(
            spacing: 8.0,
            children: [
              if (!isNew)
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
              Expanded(
                child: OverflowBar(
                  alignment: MainAxisAlignment.end,
                  overflowAlignment: OverflowBarAlignment.end,
                  spacing: 8.0,
                  overflowSpacing: 8.0,
                  children: [
                    TextButton(
                      onPressed: widget.onDone,
                      child: Text(S.get("cancel")),
                    ),
                    if (canConfirm)
                      TextButton(
                        onPressed: _busy ? null : _save,
                        child: Text(S.get("saveWithoutConfirming")),
                      )
                    else
                      Tooltip(
                        message: "Ctrl + Enter",
                        child: FilledButton(
                          onPressed: _busy ? null : _save,
                          child: Text(S.get("save")),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

enum _Kind { expense, income, transfer }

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
