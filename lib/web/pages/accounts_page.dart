import "dart:ui" show PlatformDispatcher;

import "package:flow/web/cloud_store.dart";
import "package:flow/web/format.dart";
import "package:flow/web/presets.dart";
import "package:flow/web/web_strings.dart";
import "package:flow/web/widgets/entity_avatar.dart";
import "package:flow/web/widgets/panel.dart";
import "package:flutter/material.dart";
import "package:intl/intl.dart";

const List<String> _accountTypes = [
  "debit",
  "savings",
  "creditLine",
  "loan",
  "asset",
  "other",
];

/// The browser's currency (e.g. MXN for es-MX), EUR if unknown.
String guessCurrency() {
  try {
    final String code = NumberFormat.simpleCurrency(
      locale: PlatformDispatcher.instance.locale.toLanguageTag().replaceAll(
        "-",
        "_",
      ),
    ).currencyName!;
    return code.length == 3 ? code : "EUR";
  } catch (_) {
    return "EUR";
  }
}

Future<void> _guard(
  BuildContext context,
  Future<void> Function() action,
) async {
  final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
  try {
    await action();
  } on ConflictException {
    messenger.showSnackBar(SnackBar(content: Text(S.get("conflict"))));
  } catch (error) {
    messenger.showSnackBar(
      SnackBar(content: Text("${S.get("error")}: $error")),
    );
  }
}

/// Accounts and categories: create, rename, change icon, archive.
class AccountsPage extends StatelessWidget {
  final CloudStore store;

  const AccountsPage({super.key, required this.store});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => LayoutBuilder(
        builder: (context, constraints) {
          final bool wide = constraints.maxWidth >= 900.0;
          final double padding = wide ? 32.0 : 16.0;
          final Widget accounts = _AccountsPanel(store: store);
          final Widget categories = _CategoriesPanel(store: store);

          return ListView(
            padding: EdgeInsets.fromLTRB(padding, wide ? 0 : 16, padding, 32),
            children: [
              if (store.accounts.isEmpty) ...[
                QuickSetupCard(store: store),
                const SizedBox(height: 16.0),
              ],
              if (wide)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 16.0,
                  children: [
                    Expanded(child: accounts),
                    Expanded(child: categories),
                  ],
                )
              else ...[
                accounts,
                const SizedBox(height: 16.0),
                categories,
              ],
            ],
          );
        },
      ),
    );
  }
}

class _AccountsPanel extends StatelessWidget {
  final CloudStore store;

  const _AccountsPanel({required this.store});

  @override
  Widget build(BuildContext context) {
    final List<CloudRow> accounts = store.accounts;
    return Panel(
      title: S.get("accounts"),
      subtitle: S.get("accountsHint"),
      trailing: FilledButton.tonalIcon(
        onPressed: () => showAccountDialog(context, store),
        icon: const Icon(Icons.add_rounded),
        label: Text(S.get("newAccount")),
      ),
      child: accounts.isEmpty
          ? _Empty(text: S.get("noAccountsYet"))
          : Column(
              children: [
                for (final CloudRow account in accounts)
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                    leading: EntityAvatar(row: account, size: 36.0),
                    title: Text(
                      account.str("name") ?? "—",
                      style: TextStyle(
                        decoration: account.flag("archived")
                            ? TextDecoration.lineThrough
                            : null,
                      ),
                    ),
                    subtitle: Text(
                      [
                        S.get("accountType.${account.str("type") ?? "debit"}"),
                        account.str("currency") ?? "",
                        if (account.flag("archived")) S.get("archived"),
                        if (account.flag("excludeFromTotalBalance"))
                          S.get("excludedFromTotal"),
                      ].join(" · "),
                    ),
                    trailing: Text(
                      formatMoney(
                        store.balanceOf(account.uuid),
                        account.str("currency") ?? "",
                      ),
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    onTap: () =>
                        showAccountDialog(context, store, existing: account),
                  ),
              ],
            ),
    );
  }
}

class _CategoriesPanel extends StatelessWidget {
  final CloudStore store;

  const _CategoriesPanel({required this.store});

  Future<void> _addSuggested(BuildContext context) => _guard(context, () {
    return store.saveAll("category", {
      for (final CategoryPreset preset in categoryPresets)
        if (store.row("category", preset.uuid)?.deleted != false &&
            store.withName("category", preset.name) == null)
          preset.uuid: store.categoryJson(
            uuid: preset.uuid,
            name: preset.name,
            iconCode: iconCodeOf(preset.icon),
          ),
    });
  });

  @override
  Widget build(BuildContext context) {
    final List<CloudRow> categories = store.categories;
    return Panel(
      title: S.get("categories"),
      subtitle: S.get("categoriesHint"),
      trailing: FilledButton.tonalIcon(
        onPressed: () => showCategoryDialog(context, store),
        icon: const Icon(Icons.add_rounded),
        label: Text(S.get("newCategory")),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12.0,
        children: [
          if (categories.isEmpty) _Empty(text: S.get("noCategoriesYet")),
          Wrap(
            spacing: 8.0,
            runSpacing: 8.0,
            children: [
              for (final CloudRow category in categories)
                ActionChip(
                  avatar: EntityAvatar(row: category, size: 22.0),
                  label: Text(category.str("name") ?? "—"),
                  onPressed: () =>
                      showCategoryDialog(context, store, existing: category),
                ),
            ],
          ),
          if (categories.length < 5)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => _addSuggested(context),
                icon: const Icon(Icons.auto_awesome_rounded),
                label: Text(
                  S
                      .get("addSuggestedCategories")
                      .replaceAll("{count}", "${categoryPresets.length}"),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  final String text;

  const _Empty({required this.text});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 16.0),
    child: Text(text, style: TextStyle(color: mutedColor(context))),
  );
}

// ---- Quick setup -----------------------------------------------------------

/// First steps when the cloud has no accounts: the app's suggested accounts
/// and categories in one click.
class QuickSetupCard extends StatefulWidget {
  final CloudStore store;

  const QuickSetupCard({super.key, required this.store});

  @override
  State<QuickSetupCard> createState() => _QuickSetupCardState();
}

class _QuickSetupCardState extends State<QuickSetupCard> {
  String _currency = guessCurrency();
  final Set<String> _accounts = {
    for (final AccountPreset preset in accountPresets) preset.uuid,
  };
  bool _categories = true;
  bool _busy = false;

  Future<void> _create() async {
    final CloudStore store = widget.store;
    setState(() => _busy = true);
    await _guard(context, () async {
      int order = 0;
      await store.saveAll("account", {
        for (final AccountPreset preset in accountPresets)
          if (_accounts.contains(preset.uuid) &&
              store.withName("account", preset.name) == null)
            preset.uuid: store.accountJson(
              uuid: preset.uuid,
              name: preset.name,
              currency: _currency,
              iconCode: iconCodeOf(preset.icon),
              excludeFromTotalBalance: preset.excludeFromTotalBalance,
              sortOrder: order++,
            ),
      });
      if (_categories) {
        await store.saveAll("category", {
          for (final CategoryPreset preset in categoryPresets)
            if (store.withName("category", preset.name) == null)
              preset.uuid: store.categoryJson(
                uuid: preset.uuid,
                name: preset.name,
                iconCode: iconCodeOf(preset.icon),
              ),
        });
      }
    });
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Panel(
      title: S.get("setup.title"),
      subtitle: S.get("setup.subtitle"),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12.0,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
              width: 260.0,
              child: CurrencyField(
                initialValue: _currency,
                onChanged: (value) => setState(() => _currency = value),
              ),
            ),
          ),
          Wrap(
            spacing: 8.0,
            runSpacing: 8.0,
            children: [
              for (final AccountPreset preset in accountPresets)
                FilterChip(
                  avatar: Icon(preset.icon, size: 18.0),
                  label: Text(preset.name),
                  selected: _accounts.contains(preset.uuid),
                  onSelected: (selected) => setState(
                    () => selected
                        ? _accounts.add(preset.uuid)
                        : _accounts.remove(preset.uuid),
                  ),
                ),
            ],
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _categories,
            onChanged: (value) => setState(() => _categories = value!),
            title: Text(
              S
                  .get("addSuggestedCategories")
                  .replaceAll("{count}", "${categoryPresets.length}"),
            ),
            subtitle: Text(
              "${categoryPresets.take(6).map((c) => c.name).join(", ")}…",
              style: theme.textTheme.bodySmall,
            ),
          ),
          Row(
            spacing: 12.0,
            children: [
              FilledButton.icon(
                onPressed:
                    _busy ||
                        _currency.length != 3 ||
                        (_accounts.isEmpty && !_categories)
                    ? null
                    : _create,
                icon: _busy
                    ? const SizedBox.square(
                        dimension: 16.0,
                        child: CircularProgressIndicator(strokeWidth: 2.0),
                      )
                    : const Icon(Icons.check_rounded),
                label: Text(S.get("setup.create")),
              ),
              TextButton(
                onPressed: () => showAccountDialog(
                  context,
                  widget.store,
                  currency: _currency,
                ),
                child: Text(S.get("setup.manual")),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ---- Editors ---------------------------------------------------------------

/// Currency picker: common currencies, any 3-letter ISO code typed.
class CurrencyField extends StatelessWidget {
  final String initialValue;
  final ValueChanged<String> onChanged;
  final bool enabled;

  const CurrencyField({
    super.key,
    required this.initialValue,
    required this.onChanged,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    return Autocomplete<String>(
      initialValue: TextEditingValue(text: initialValue),
      optionsBuilder: (value) {
        final String query = value.text.trim().toUpperCase();
        return [
          ...commonCurrencies.where((code) => code.startsWith(query)),
          if (query.length == 3 && !commonCurrencies.contains(query)) query,
        ];
      },
      onSelected: onChanged,
      fieldViewBuilder: (context, controller, focusNode, onSubmit) => TextField(
        controller: controller,
        focusNode: focusNode,
        enabled: enabled,
        maxLength: 3,
        textCapitalization: TextCapitalization.characters,
        decoration: InputDecoration(
          labelText: S.get("currency"),
          helperText: enabled ? null : S.get("currencyLocked"),
          counterText: "",
        ),
        onChanged: (value) => onChanged(value.trim().toUpperCase()),
        onSubmitted: (_) => onSubmit(),
      ),
    );
  }
}

class _IconPicker extends StatelessWidget {
  final List<IconData> icons;
  final String? selected;
  final ValueChanged<String> onSelected;

  const _IconPicker({
    required this.icons,
    required this.selected,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 4.0,
      runSpacing: 4.0,
      children: [
        for (final IconData icon in icons)
          IconButton(
            isSelected: iconCodeOf(icon) == selected,
            style: IconButton.styleFrom(
              backgroundColor: iconCodeOf(icon) == selected
                  ? colors.primary.withValues(alpha: 0.15)
                  : null,
            ),
            color: iconCodeOf(icon) == selected ? colors.primary : null,
            icon: Icon(icon),
            onPressed: () => onSelected(iconCodeOf(icon)),
          ),
      ],
    );
  }
}

Future<void> showAccountDialog(
  BuildContext context,
  CloudStore store, {
  CloudRow? existing,
  String? currency,
}) => showDialog<void>(
  context: context,
  builder: (context) => _AccountDialog(
    store: store,
    existing: existing,
    currency: currency ?? existing?.str("currency") ?? guessCurrency(),
  ),
);

class _AccountDialog extends StatefulWidget {
  final CloudStore store;
  final CloudRow? existing;
  final String currency;

  const _AccountDialog({
    required this.store,
    required this.existing,
    required this.currency,
  });

  @override
  State<_AccountDialog> createState() => _AccountDialogState();
}

class _AccountDialogState extends State<_AccountDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.existing?.str("name"),
  );
  late String _currency = widget.currency;
  late String _type = widget.existing?.str("type") ?? "debit";
  late String _icon =
      widget.existing?.str("iconCode") ?? iconCodeOf(accountIcons.first);
  late bool _excluded =
      widget.existing?.flag("excludeFromTotalBalance") ?? false;
  late bool _archived = widget.existing?.flag("archived") ?? false;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final String name = _name.text.trim();
    final String? problem = name.isEmpty
        ? S.get("nameRequired")
        : widget.store.withName(
                "account",
                name,
                exceptUuid: widget.existing?.uuid,
              ) !=
              null
        ? S.get("nameTaken")
        : !RegExp(r"^[A-Z]{3}$").hasMatch(_currency)
        ? S.get("invalidCurrency")
        : null;
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() => _busy = true);
    final NavigatorState navigator = Navigator.of(context);
    await _guard(context, () async {
      await widget.store.saveAccount(
        uuid: widget.existing?.uuid,
        name: name,
        currency: _currency,
        type: _type,
        iconCode: _icon,
        excludeFromTotalBalance: _excluded,
        archived: _archived,
      );
      navigator.pop();
    });
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final bool currencyLocked =
        widget.existing != null &&
        widget.store.accountHasTransactions(widget.existing!.uuid);

    return AlertDialog(
      title: Text(
        S.get(widget.existing == null ? "newAccount" : "editAccount"),
      ),
      content: SizedBox(
        width: 440.0,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14.0,
            children: [
              TextField(
                controller: _name,
                autofocus: widget.existing == null,
                maxLength: 48,
                decoration: InputDecoration(
                  labelText: S.get("name"),
                  counterText: "",
                ),
                onSubmitted: (_) => _save(),
              ),
              Row(
                spacing: 12.0,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: CurrencyField(
                      initialValue: _currency,
                      enabled: !currencyLocked,
                      onChanged: (value) => _currency = value,
                    ),
                  ),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _accountTypes.contains(_type)
                          ? _type
                          : "debit",
                      isExpanded: true,
                      decoration: InputDecoration(labelText: S.get("type")),
                      items: [
                        for (final String type in _accountTypes)
                          DropdownMenuItem(
                            value: type,
                            child: Text(S.get("accountType.$type")),
                          ),
                      ],
                      onChanged: (value) => setState(() => _type = value!),
                    ),
                  ),
                ],
              ),
              Text(
                S.get("icon"),
                style: Theme.of(context).textTheme.labelLarge,
              ),
              _IconPicker(
                icons: accountIcons,
                selected: _icon,
                onSelected: (value) => setState(() => _icon = value),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _excluded,
                onChanged: (value) => setState(() => _excluded = value),
                title: Text(S.get("excludeFromTotal")),
              ),
              if (widget.existing != null)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _archived,
                  onChanged: (value) => setState(() => _archived = value),
                  title: Text(S.get("archive")),
                  subtitle: Text(S.get("archiveHint")),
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

Future<void> showCategoryDialog(
  BuildContext context,
  CloudStore store, {
  CloudRow? existing,
}) => showDialog<void>(
  context: context,
  builder: (context) => _CategoryDialog(store: store, existing: existing),
);

class _CategoryDialog extends StatefulWidget {
  final CloudStore store;
  final CloudRow? existing;

  const _CategoryDialog({required this.store, required this.existing});

  @override
  State<_CategoryDialog> createState() => _CategoryDialogState();
}

class _CategoryDialogState extends State<_CategoryDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.existing?.str("name"),
  );
  late final TextEditingController _emoji = TextEditingController(
    text:
        (widget.existing?.str("iconCode") ?? "").startsWith(
          "CharacterFlowIcon:",
        )
        ? widget.existing!.str("iconCode")!.substring(18)
        : "",
  );
  late String _icon =
      widget.existing?.str("iconCode") ?? iconCodeOf(categoryIcons.first);
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _emoji.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final String name = _name.text.trim();
    final String? problem = name.isEmpty
        ? S.get("nameRequired")
        : widget.store.withName(
                "category",
                name,
                exceptUuid: widget.existing?.uuid,
              ) !=
              null
        ? S.get("nameTaken")
        : null;
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() => _busy = true);
    final NavigatorState navigator = Navigator.of(context);
    await _guard(context, () async {
      await widget.store.saveCategory(
        uuid: widget.existing?.uuid,
        name: name,
        iconCode: _icon,
      );
      navigator.pop();
    });
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        S.get(widget.existing == null ? "newCategory" : "editCategory"),
      ),
      content: SizedBox(
        width: 440.0,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14.0,
            children: [
              TextField(
                controller: _name,
                autofocus: widget.existing == null,
                maxLength: 48,
                decoration: InputDecoration(
                  labelText: S.get("name"),
                  counterText: "",
                ),
                onSubmitted: (_) => _save(),
              ),
              Text(
                S.get("icon"),
                style: Theme.of(context).textTheme.labelLarge,
              ),
              _IconPicker(
                icons: categoryIcons,
                selected: _icon,
                onSelected: (value) => setState(() {
                  _icon = value;
                  _emoji.clear();
                }),
              ),
              TextField(
                controller: _emoji,
                decoration: InputDecoration(
                  labelText: S.get("emoji"),
                  hintText: "🛒",
                ),
                onChanged: (value) => setState(() {
                  if (value.characters.isNotEmpty) {
                    _icon = emojiIconCode(value);
                  }
                }),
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
