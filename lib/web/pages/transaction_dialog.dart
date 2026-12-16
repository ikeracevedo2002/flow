import "package:flow/web/cloud_store.dart";
import "package:flow/web/format.dart";
import "package:flow/web/web_strings.dart";
import "package:flutter/material.dart";

Future<void> showTransactionDialog(
  BuildContext context,
  CloudStore store, {
  CloudRow? existing,
}) async {
  if (existing?.isTransfer == true) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(S.get("transferReadOnly"))));
    return;
  }
  if (store.activeAccounts.isEmpty) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(S.get("noAccounts"))));
    return;
  }
  await showDialog<void>(
    context: context,
    builder: (context) => _TransactionDialog(store: store, existing: existing),
  );
}

class _TransactionDialog extends StatefulWidget {
  final CloudStore store;
  final CloudRow? existing;

  const _TransactionDialog({required this.store, this.existing});

  @override
  State<_TransactionDialog> createState() => _TransactionDialogState();
}

class _TransactionDialogState extends State<_TransactionDialog> {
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
      if (mounted) Navigator.pop(context);
    } on ConflictException {
      setState(() => _error = S.get("conflict"));
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _save() {
    final double? amount = _parsedAmount;
    if (amount == null || amount == 0) {
      setState(() => _error = S.get("amount"));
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
    final List<CloudRow> accounts = widget.store.accounts
        .where((a) => !a.flag("archived") || a.uuid == _accountUuid)
        .toList();

    return AlertDialog(
      title: Text(
        S.get(widget.existing == null ? "newTransaction" : "editTransaction"),
      ),
      content: SizedBox(
        width: 420.0,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 12.0,
            children: [
              SegmentedButton<bool>(
                segments: [
                  ButtonSegment(value: true, label: Text(S.get("expense"))),
                  ButtonSegment(value: false, label: Text(S.get("income"))),
                ],
                selected: {_isExpense},
                onSelectionChanged: (value) =>
                    setState(() => _isExpense = value.first),
              ),
              TextField(
                controller: _amount,
                autofocus: widget.existing == null,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: S.get("amount"),
                  suffixText: widget.store
                      .row("account", _accountUuid)
                      ?.str("currency"),
                ),
              ),
              TextField(
                controller: _title,
                maxLength: 256,
                decoration: InputDecoration(labelText: S.get("title")),
              ),
              DropdownButtonFormField<String>(
                initialValue: _accountUuid,
                decoration: InputDecoration(labelText: S.get("account")),
                items: [
                  for (final CloudRow account in accounts)
                    DropdownMenuItem(
                      value: account.uuid,
                      child: Text(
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
                decoration: InputDecoration(labelText: S.get("category")),
                items: [
                  DropdownMenuItem(
                    value: null,
                    child: Text(S.get("noCategory")),
                  ),
                  for (final CloudRow category in widget.store.categories)
                    DropdownMenuItem(
                      value: category.uuid,
                      child: Text(category.str("name") ?? ""),
                    ),
                ],
                onChanged: (value) => setState(() => _categoryUuid = value),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.event_rounded),
                title: Text(S.get("date")),
                subtitle: Text(formatDateTime(_date)),
                onTap: _pickDate,
              ),
              TextField(
                controller: _notes,
                minLines: 2,
                maxLines: 6,
                decoration: InputDecoration(labelText: S.get("notes")),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _pending,
                title: Text(S.get("pending")),
                onChanged: (value) => setState(() => _pending = value!),
              ),
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ),
      actions: [
        if (widget.existing != null)
          TextButton(
            onPressed: _busy
                ? null
                : () => _run(
                    () => widget.store.deleteTransaction(widget.existing!.uuid),
                  ),
            child: Text(
              S.get("delete"),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(S.get("cancel")),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: Text(S.get("save")),
        ),
      ],
    );
  }
}
